require "csv"

# Imports a Scouting America Roster Report (the CSV the my.scouting.org roster exports, like data/roster.csv)
# into families and people. Admins upload it at /roster_import/new (RosterImportsController).
#
# Each roster member is matched to the people already here by Scouting America ID, by name, or (for the
# "Parent of ..." placeholders this import creates) by email or phone. Several matches are duplicates and
# are merged into one person. Members not found join the family their contacts point to: a youth's parent
# email or phone, or an adult's own. The rest are grouped by shared contacts into new families.
#
# Scouting America's fields (middle name, gender, age, grade and den, SYT, registration) overwrite what's
# here, since the roster is their source, though a blank roster cell never erases anything; email and phone
# only fill blanks. People missing from the roster are listed (missing_people), and only those in
# deactivate_ids are marked inactive.
#
# Every change has a key built from the roster's member IDs (see Change), the same in a preview and in the
# import that follows it. With `selected`, only the changes with those keys are made; a change that needs
# one left out (a new person's roles, say) is left out too.
#
# Everything runs in one transaction, so a dry run (the preview) is rolled back and leaves nothing behind.
class RosterImport
  class Error < ArgumentError; end

  MAX_BYTES = 1.megabyte

  PLACEHOLDER_ADDRESS = { street_address: "Unknown street", city: "Unknown", state: "al", zip: "00000" }.freeze

  # Placeholder adults holding a youth's parent contacts until an admin renames them.
  PLACEHOLDER_PREFIX = "Parent of ".freeze

  YOUTH_POSITION = "Youth Member".freeze

  # A youth member's den follows their school grade.
  GRADES = {
    "kindergarten" => "lion", "first grade" => "tiger", "second grade" => "wolf", "third grade" => "bear",
    "fourth grade" => "webelos", "fifth grade" => "aol"
  }.freeze

  # Roster grade name → Person#grade (0 is Kindergarten).
  GRADE_NUMBERS = GRADES.keys.each_with_index.to_h.freeze

  GENDERS = { "M" => "male", "F" => "female" }.freeze

  # Roster position names → Leadership roles.
  POSITIONS = {
    "cubmaster" => "cubmaster", "assistant cubmaster" => "assistant_cubmaster",
    "committee chair" => "committee_chair", "committee member" => "committee_member",
    "unit treasurer" => "treasurer", "treasurer" => "treasurer",
    "unit secretary" => "secretary", "secretary" => "secretary",
    "chartered organization rep." => "chartered_org_rep", "chartered organization representative" => "chartered_org_rep",
    "pack trainer" => "pack_trainer", "unit advancement chair" => "advancement_chair", "advancement chair" => "advancement_chair",
    "key 3 delegate" => "key_3_delegate", "executive officer" => "executive_officer",
    "unit scouter reserve" => "unit_scouter_reserve",
    "den leader" => "den_leader", "assistant den leader" => "assistant_den_leader"
  }.freeze

  # Blank attributes a merged person's survivor takes from the duplicates.
  MERGE_FILL = %w[nickname prefix middle_name suffix gender age grade scouting_america_id syt_status syt_completed_on
                  syt_expires_on registration_status registration_expires_on scouting_america_synced_on].freeze

  # Attributes that change on every import, so they aren't reported as changes.
  QUIET_ATTRIBUTES = %w[scouting_america_synced_on updated_at].freeze

  WARNING_TITLES = {
    cross_family_merge: "Duplicates merged across families (check these)",
    empty_family: "Families left with no people after a merge (delete them if they're unused)",
    placeholder_address: "New families given the placeholder address (fix in their profile)",
    placeholder_parent: "Placeholder parents created from youth parent contacts (rename them)",
    parent_contact_matched: "Youth parent contacts given to a family adult named in the email (check these)",
    duplicate_email: "Emails not imported because another person already has them",
    duplicate_phone: "Phone numbers not imported because another person already has them",
    bad_phone: "Phone numbers that aren't 10 digits",
    den_unknown: "Youth whose den couldn't be determined from their grade",
    leadership_skipped: "Leadership roles not imported",
    unknown_position: "Positions with no matching leadership role"
  }.freeze

  # One roster member: their rows (one per position) share a memberid.
  class Member
    attr_reader :id, :rows
    attr_accessor :person, :family

    def initialize(id, rows)
      @id = id
      @rows = rows
    end

    def row = rows.first
    def first_name = row["firstname"].to_s.squish
    def middle_name = row["middlename"].to_s.squish
    def last_name = row["lastname"].to_s.squish
    def full_name = "#{first_name} #{last_name}"
    def youth_row = rows.find { |r| r["positionname"].to_s.squish == YOUTH_POSITION }
    def youth? = youth_row.present?
    def positions = rows.map { |r| r["positionname"].to_s.squish }.reject { |p| p.blank? || p == YOUTH_POSITION }.uniq
    def adult_row = rows.find { |r| r["positionname"].to_s.squish != YOUTH_POSITION }
    def email = adult_row&.dig("primaryemail").to_s.squish.downcase.presence
    def parent_email = youth_row&.dig("pgprimaryemail").to_s.squish.downcase.presence
  end

  # A person the roster doesn't list, captured as plain values so a preview can show them after the rollback.
  MissingPerson = Struct.new(:id, :name, :family_name, :den_label, :scouting_america_id, keyword_init: true)

  # One change to a person, picked or left out by its key:
  #   person:<memberid>            adding the member, or updating them (action :created / :updated / :unchanged)
  #   leadership:<memberid>:<role> giving them a leadership role (:leadership)
  #   parent:<memberid>            giving a youth's parent contacts to a family adult or a placeholder parent (:parent)
  # Merges have their own key, merge:<memberid> (see Merge).
  Change = Struct.new(:key, :action, :name, :family_name, :description, keyword_init: true)

  # "Kept #3 Sam Smith (The Example Family) ← merged #9 Sam Smith (The Joneses)".
  Merge = Struct.new(:key, :survivor, :others, :cross_family, keyword_init: true)

  attr_reader :counts, :warnings, :changes, :merges, :missing_people, :deactivated, :roster_date

  # Reads an uploaded file's bytes as UTF-8 text (the export may start with a byte order mark).
  def self.read_text(bytes)
    bytes.to_s.dup.force_encoding(Encoding::UTF_8).scrub.delete_prefix("\uFEFF")
  end

  # selected: the keys of the changes to make (see Change and Merge); nil makes them all.
  def initialize(text, dry_run: false, selected: nil, deactivate_ids: [])
    @text = text.to_s
    @dry_run = dry_run
    @selected = selected&.map(&:to_s)&.to_set
    @deactivate_ids = Array(deactivate_ids).map(&:to_i)
    @counts = Hash.new(0)
    @warnings = Hash.new { |hash, key| hash[key] = [] }
    @changes = []
    @merges = []
    @missing_people = []
    @deactivated = []
    @new_family_ids = Set.new
  end

  def dry_run?
    @dry_run
  end

  # The changes listed in the report, merges aside: everything but people already up to date.
  def listed_changes
    @changes.reject { |change| change.action == :unchanged }
  end

  def run
    parse

    ActiveRecord::Base.transaction do
      match_people
      place_new_members
      apply_people
      apply_parent_contacts
      apply_leaderships
      @missing_people = find_missing_people
      deactivate_missing_people
      raise ActiveRecord::Rollback if @dry_run
    end

    @warnings.each_value(&:uniq!)
    self
  end

  # Scouting America IDs on the roster.
  def roster_ids
    @members.map(&:id)
  end

  private

  def selected?(key)
    @selected.nil? || @selected.include?(key)
  end

  # --- Parsing -------------------------------------------------------------------------------------

  # The report has a block of header lines, then a table whose header line starts with "..".
  # Members with several positions have one row per position: they are grouped by memberid.
  def parse
    raise Error, "The roster is larger than #{MAX_BYTES / 1.megabyte} MB." if @text.bytesize > MAX_BYTES

    lines = @text.lines
    @roster_date = lines.filter_map { |line| line[%r{\ADate Report Generated: (\d+/\d+/\d+)}, 1] }.first&.then { |text| parse_date(text) }
    start = lines.index { |line| line.start_with?("..memberid") }
    raise Error, "That doesn't look like a Scouting America Roster Report: there's no table starting with \"..memberid\"." unless start

    rows = CSV.parse(lines[start..].join.delete_prefix(".."), headers: true).map(&:to_h)
    rows.select! { |row| row["memberid"].to_s.strip.present? && row["firstname"].to_s.strip.present? && row["lastname"].to_s.strip.present? }
    raise Error, "The roster has no members." if rows.empty?

    @members = rows.group_by { |row| row["memberid"].to_s.strip }.map { |id, member_rows| Member.new(id, member_rows) }
  rescue CSV::MalformedCSVError => e
    raise Error, "The roster couldn't be read as CSV: #{e.message}"
  end

  # Roster dates are m/d/Y, e.g. "08/16/2027".
  def parse_date(text)
    Date.strptime(text.to_s.strip, "%m/%d/%Y") if text.to_s.strip.match?(%r{\A\d{1,2}/\d{1,2}/\d{4}\z})
  end

  # "001-(251)-259-2473" and "1-256-508-3864" → 10 digits.
  def normalize_phone(value, label)
    return nil if value.blank?

    digits = value.gsub(/\D/, "").sub(/\A(001|1)(?=\d{10}\z)/, "")
    return digits if digits.length == 10

    @warnings[:bad_phone] << "#{label}: #{value}"
    nil
  end

  def normalize_zip(zip)
    digits = zip.to_s.gsub(/\D/, "")
    digits.length == 9 ? "#{digits[0, 5]}-#{digits[5, 4]}" : zip.to_s.squish
  end

  def phone(member)
    normalize_phone(member.adult_row&.dig("primaryphone"), member.full_name)
  end

  def parent_phone(member)
    normalize_phone(member.youth_row&.dig("pgprimaryphone"), "#{member.full_name}'s parent")
  end

  # --- Matching and merging ------------------------------------------------------------------------

  def match_people
    claimed = Set.new
    candidates = @members.index_with { |member| candidates_for(member) }

    # Roster-linked families win ties when choosing which duplicate to keep.
    roster_family_ids = Person.where(scouting_america_id: roster_ids).group(:family_id).count

    @members.each do |member|
      people = candidates.fetch(member).reject { |person| claimed.include?(person.id) }
      next if people.empty?

      survivor = people.min_by do |person|
        [ person.scouting_america_id == member.id ? 0 : 1, placeholder?(person) ? 1 : 0, -roster_family_ids.fetch(person.family_id, 0), person.id ]
      end
      others = people - [ survivor ]
      merge_people(survivor, others, key: "merge:#{member.id}") if others.any? && selected?("merge:#{member.id}")

      claimed.merge(people.map(&:id))
      member.person = survivor
      member.family = survivor.family
    end
  end

  # Everyone here who could be this member: the same Scouting America ID; the same name (first name,
  # nickname or middle name, and last name) unless another ID or the other kind (youth/adult) rules them
  # out; and, for an adult, a placeholder parent holding their email or phone.
  def candidates_for(member)
    by_id = Person.where(scouting_america_id: member.id).to_a

    first_names = [ member.first_name, member.middle_name ].compact_blank.map(&:downcase)
    by_name = Person.where("lower(last_name) = ?", member.last_name.downcase)
                    .where("lower(first_name) IN (:names) OR lower(nickname) IN (:names)", names: first_names)
                    .select { |person| compatible?(person, member) }

    by_contact = []
    unless member.youth?
      contacts = Person.where("first_name LIKE ?", "#{PLACEHOLDER_PREFIX}%")
      by_contact += contacts.where("lower(email) = ?", member.email).to_a if member.email
      by_contact += contacts.where(phone_number: phone(member)).to_a if phone(member)
      by_contact.select! { |person| compatible?(person, member) }
    end

    (by_id + by_name + by_contact).uniq
  end

  def compatible?(person, member)
    (person.scouting_america_id.blank? || person.scouting_america_id == member.id) && person.adult? != member.youth?
  end

  def placeholder?(person)
    person.first_name.to_s.start_with?(PLACEHOLDER_PREFIX)
  end

  # Folds the duplicates into the survivor: their RSVPs, volunteer sign-ups, leadership roles and events
  # they're the contact for move over (where the survivor already has one for the same thing, the survivor's
  # is kept), and blank details are filled from them. Then the duplicates are deleted.
  def merge_people(survivor, others, key:)
    record = Merge.new(key: key, survivor: describe(survivor), others: others.map { |other| describe(other) },
                       cross_family: others.any? { |other| other.family_id != survivor.family_id })

    others.each do |other|
      other.rsvps.each do |rsvp|
        Rsvp.exists?(event_id: rsvp.event_id, person_id: survivor.id) ? rsvp.destroy! : rsvp.update_columns(person_id: survivor.id)
      end
      other.volunteer_signups.each do |signup|
        taken = VolunteerSignup.exists?(volunteer_request_id: signup.volunteer_request_id, person_id: survivor.id)
        taken ? signup.destroy! : signup.update_columns(person_id: survivor.id)
      end
      other.leaderships.each do |leadership|
        taken = survivor.leaderships.exists?(role: leadership.role, den: leadership.den)
        taken ? leadership.destroy! : leadership.update_columns(person_id: survivor.id)
      end
      Event.where(contact_id: other.id).update_all(contact_id: survivor.id)

      # Freed first, so the survivor can take them without tripping the unique indexes.
      email, phone_number = other.email, other.phone_number
      other.update_columns(email: nil, phone_number: nil)
      survivor.email ||= email
      survivor.phone_number ||= phone_number
      MERGE_FILL.each { |attribute| survivor[attribute] = other[attribute] if survivor[attribute].blank? && other[attribute].present? }
      survivor.email_opt_out ||= other.email_opt_out
      survivor.active ||= other.active

      family = other.family
      other.reload.destroy!
      @counts[:people_merged] += 1
      @warnings[:empty_family] << family.name if family.id != survivor.family_id && family.people.reload.none?
    end

    survivor.save!
    @warnings[:cross_family_merge] << "#{record.survivor} ← #{record.others.join(", ")}" if record.cross_family
    @merges << record
  end

  def describe(person)
    "##{person.id} #{person.full_name} (#{person.family.name})"
  end

  # --- Families for new members --------------------------------------------------------------------

  # Youth first, so an adult can join the family of a youth whose parent contact is theirs.
  def place_new_members
    unplaced = @members.reject(&:person)
    youth, adults = unplaced.partition(&:youth?)

    youth.each { |member| member.family = family_with_contact(member.parent_email, parent_phone(member)) }
    adults.each do |member|
      member.family = family_with_contact(member.email, phone(member)) ||
                      @members.find { |other| other.family && other.youth? && contact_match?(other, member) }&.family
    end

    # A new family only for members who'll be added.
    group_unplaced(unplaced.reject(&:family)).each do |group|
      picked = group.select { |member| selected?(person_key(member)) }
      create_family(picked) if picked.any?
    end
  end

  def person_key(member)
    "person:#{member.id}"
  end

  def family_with_contact(email, phone_number)
    person = (Person.find_by("lower(email) = ?", email) if email) || (Person.find_by(phone_number: phone_number) if phone_number)
    person&.family
  end

  # Whether a youth's parent contact is this adult's own.
  def contact_match?(youth, adult)
    (youth.parent_email && youth.parent_email == adult.email) || (parent_phone(youth) && parent_phone(youth) == phone(adult))
  end

  def contact_keys(member)
    member.youth? ? [ member.parent_email, parent_phone(member) ].compact : [ member.email, phone(member) ].compact
  end

  # Members who share a contact (siblings with the same parent, a parent and their child) are one family.
  def group_unplaced(members)
    groups = []
    members.each do |member|
      keys = contact_keys(member)
      joined = groups.select { |group| keys.any? { |key| group[:keys].include?(key) } }
      merged = { members: joined.flat_map { |group| group[:members] } + [ member ], keys: joined.flat_map { |group| group[:keys] }.to_set.merge(keys) }
      groups -= joined
      groups << merged
    end
    groups.map { |group| group[:members] }
  end

  def create_family(members)
    name = members.map(&:last_name).tally.max_by { |_, count| count }.first
    address = members.filter_map { |member| roster_address(member) }.first
    if address.nil?
      address = PLACEHOLDER_ADDRESS
      @warnings[:placeholder_address] << name
    end

    family = Family.create!(address.merge(name: name, username: unique_username(name), password: SecureRandom.hex(16)))
    @counts[:families_created] += 1
    @new_family_ids << family.id
    members.each { |member| member.family = family }
  end

  def roster_address(member)
    row = member.rows.find { |r| r["streetaddress"].present? && r["city"].present? && r["statecode"].present? }
    return nil unless row

    state = row["statecode"].squish.downcase
    zip = normalize_zip(row["zip9"])
    return nil unless Family.states.key?(state) && zip.match?(/\A\d{5}(-\d{4})?\z/)

    { street_address: row["streetaddress"].squish, city: row["city"].squish, state: state, zip: zip }
  end

  def unique_username(name)
    base = name.parameterize(separator: "_").first(24)
    base = "#{base}_family" if base.length < 3
    candidate = base
    suffix = 1
    candidate = "#{base}#{suffix += 1}" while Family.exists?([ "lower(username) = ?", candidate ])
    candidate
  end

  # --- People ------------------------------------------------------------------------------------------

  # Each member's change is made only if picked. People already up to date still record the roster's date.
  def apply_people
    @members.each do |member|
      key = person_key(member)
      next if member.person.nil? && (!selected?(key) || member.family.nil?)

      person = member.person || member.family.people.build
      action = person.new_record? ? :created : :updated

      if person.new_record? || placeholder?(person)
        person.assign_attributes(first_name: member.first_name, last_name: member.last_name)
      end
      person.scouting_america_id = member.id
      person.active = true
      person.assign_attributes(roster_attributes(member).compact) # a blank roster cell never erases what's here
      person.den = den_for(member, person)

      unless member.youth?
        fill_contact(person, :email, member.email)
        fill_contact(person, :phone_number, phone(member))
      end

      changes = person.changes.except(*QUIET_ATTRIBUTES)
      action = :unchanged if action == :updated && changes.empty?
      next person.restore_attributes if action == :updated && !selected?(key)

      person.save!
      member.person = person
      @counts[:"people_#{action}"] += 1
      @changes << Change.new(key: key, action: action, name: person.full_name, family_name: person.family.name,
                             description: describe_person_change(action, person, changes))
    end
  end

  def describe_person_change(action, person, changes)
    case action
    when :created then @new_family_ids.include?(person.family_id) ? "New, in a new family" : "New"
    when :updated then changes.map { |attribute, (before, after)| "#{Person.human_attribute_name(attribute)}: #{format_value(attribute, before)} → #{format_value(attribute, after)}" }.join("; ")
    end
  end

  def format_value(attribute, value)
    return "blank" if value.blank?

    case attribute
    when "den" then I18n.t("people.dens.#{value}")
    when "gender" then I18n.t("people.genders.#{value}")
    when "grade" then Person.grade_label(value)
    when "phone_number" then "(#{value[0..2]}) #{value[3..5]}-#{value[6..9]}"
    else value.to_s
    end
  end

  # Scouting America's own records for a roster member. The roster is their source, so these overwrite (nil: blank on the roster).
  def roster_attributes(member)
    row = member.row
    {
      prefix: row["prefix"].to_s.squish.presence,
      middle_name: row["middlename"].to_s.squish.presence,
      suffix: row["suffix"].to_s.squish.presence,
      gender: GENDERS[row["gender"].to_s.strip.upcase],
      age: row["age"].to_s[/\A\d+\z/]&.to_i,
      grade: member.youth_row && GRADE_NUMBERS[member.youth_row["gradename"].to_s.squish.downcase],
      syt_status: row["yptstatus"].to_s.squish.presence,
      syt_completed_on: parse_date(row["stryptcompletiondate"]),
      syt_expires_on: parse_date(row["stryptexpirationdate"]),
      registration_status: row["registrationstatus"].to_s.squish.presence,
      registration_expires_on: parse_date(row["expirydtstr"]),
      scouting_america_synced_on: @roster_date
    }
  end

  # Youth dens follow their grade; anyone with a position is an adult.
  def den_for(member, person)
    return "adult" unless member.youth?

    gradename = member.youth_row["gradename"].to_s.squish
    GRADES.fetch(gradename.downcase) do
      @warnings[:den_unknown] << "#{member.full_name}: grade #{gradename.presence&.inspect || "blank"}"
      person.adult? || person.den.blank? ? "other_youth" : person.den
    end
  end

  # Contacts fill blanks only, and never take one someone else already has.
  def fill_contact(person, attribute, value)
    return if value.blank? || person[attribute].present?

    if (owner = contact_owner(attribute, value, except: person))
      key = attribute == :email ? :duplicate_email : :duplicate_phone
      @warnings[key] << "#{person.first_name} #{person.last_name}: #{value} is already #{owner.full_name}'s (#{owner.family.name})"
    else
      person[attribute] = value
    end
  end

  def contact_owner(attribute, value, except:)
    others = Person.where.not(id: except.id)
    attribute == :email ? others.find_by("lower(email) = ?", value.downcase) : others.find_by(phone_number: value)
  end

  # Youth rows carry a parent's email and phone (never a name). They go to the family adult who already
  # has them, or whose first name is in the email (bradley.bryars@ → Bradley). Otherwise a placeholder
  # adult, "Parent of <youth>", holds them until an admin renames them.
  def apply_parent_contacts
    @members.select(&:youth?).each do |member|
      email = member.parent_email
      phone_number = parent_phone(member)
      youth = member.person
      next if youth.nil? || (email.nil? && phone_number.nil?)

      adults = youth.family.people.reload.select(&:adult?)
      parent = adults.find { |adult| (email && adult.email&.casecmp?(email)) || (phone_number && adult.phone_number == phone_number) }
      named = parent.nil? && (parent = parent_named_in(email, adults))

      if parent.nil?
        if email && (owner = contact_owner(:email, email, except: youth))
          @warnings[:duplicate_email] << "#{youth.full_name}'s parent: #{email} is already #{owner.full_name}'s (#{owner.family.name})"
          next
        end
        next if email.nil? && contact_owner(:phone_number, phone_number, except: youth) # nothing a placeholder could hold

        parent = Person.new(family: youth.family, first_name: "#{PLACEHOLDER_PREFIX}#{youth.preferred_first_name}", last_name: youth.last_name, den: :adult, active: true)
      end

      fill_contact(parent, :email, email)
      fill_contact(parent, :phone_number, phone_number)
      next unless parent.new_record? || parent.changed?

      key = "parent:#{member.id}"
      next parent.restore_attributes unless selected?(key)

      added = { "email" => parent.email_change&.last, "phone_number" => parent.phone_number_change&.last }.compact
      added = added.map { |attribute, value| "#{Person.human_attribute_name(attribute).downcase} #{format_value(attribute, value)}" }
      if parent.new_record?
        @warnings[:placeholder_parent] << "#{parent.full_name} (#{youth.family.name}): #{[ email, phone_number ].compact.join(", ")}"
        @counts[:placeholder_parents] += 1
        description = "New placeholder parent of #{youth.full_name}, with #{added.to_sentence}"
      else
        @warnings[:parent_contact_matched] << "#{email} → #{parent.full_name} (#{youth.family.name})" if named
        description = "Add #{youth.full_name}'s parent #{added.to_sentence}"
      end
      parent.save!
      @changes << Change.new(key: key, action: :parent, name: parent.full_name, family_name: youth.family.name, description: description)
    end
  end

  # The one adult whose first name (3+ letters) is in the email's local part, if exactly one.
  def parent_named_in(email, adults)
    local = email.to_s.split("@").first.to_s.downcase
    return nil if local.empty?

    named = adults.select { |adult| [ adult.first_name, adult.preferred_first_name ].uniq.any? { |n| n.length >= 3 && local.include?(n.downcase) } }
    named.first if named.one?
  end

  # --- Leaderships -------------------------------------------------------------------------------------

  def apply_leaderships
    @members.each do |member|
      next if member.person.nil? # left out of the import

      member.positions.each do |position|
        role = POSITIONS[position.downcase]
        next @warnings[:unknown_position] << "#{member.full_name}: #{position}" unless role

        create_leadership(member.person, role, key: "leadership:#{member.id}:#{role}")
      end
    end
  end

  # Den roles need a den: the one regular den among the leader's family, if there's exactly one.
  def create_leadership(person, role, key:)
    unless person.adult?
      @warnings[:leadership_skipped] << "#{person.full_name}: #{Leadership.role_label(role)} (not an adult)"
      return
    end

    den = nil
    if Leadership::DEN_ROLES.include?(role)
      return if person.leaderships.reload.exists?(role: role) # already placed in a den, here or by an admin

      family_dens = person.family.people.reload.map(&:den).uniq & Leadership.dens.keys
      unless family_dens.one?
        @warnings[:leadership_skipped] << "#{person.full_name}: #{Leadership.role_label(role)}, den unknown (family dens: #{family_dens.join(", ").presence || "none"})"
        return
      end
      den = family_dens.first
    end

    return if Leadership.exists?(person: person, role: role, den: den) || !selected?(key)

    Leadership.create!(person: person, role: role, den: den)
    @counts[:leaderships_created] += 1
    label = [ Leadership.role_label(role), (I18n.t("people.dens.#{den}") if den) ].compact.join(", ")
    @changes << Change.new(key: key, action: :leadership, name: person.full_name, family_name: person.family.name, description: "Add role: #{label}")
  end

  # --- People missing from the roster ------------------------------------------------------------------

  # Active people who should be on the roster (active scouts in a den, unit leaders, anyone with a
  # Scouting America ID) but aren't. Siblings and parents who aren't registered never are, so they aren't listed.
  def find_missing_people
    ids = roster_ids.to_set
    candidates = Person.active.where(id: Person.active_members.select(:id)).or(Person.active.where.not(scouting_america_id: nil))
    candidates.includes(:family).reject { |person| ids.include?(person.scouting_america_id) }
              .sort_by { |person| [ person.family.name.downcase, person.last_name.downcase, person.first_name.downcase ] }
              .map do |person|
                MissingPerson.new(id: person.id, name: person.full_name, family_name: person.family.name,
                                  den_label: person.den_label, scouting_america_id: person.scouting_america_id)
              end
  end

  # Only people actually missing: an id for someone on the roster is ignored.
  def deactivate_missing_people
    @deactivated = @missing_people.select { |person| @deactivate_ids.include?(person.id) }
    return if @deactivated.empty?

    Person.where(id: @deactivated.map(&:id)).update_all(active: false, updated_at: Time.current)
    @counts[:people_deactivated] = @deactivated.size
  end
end
