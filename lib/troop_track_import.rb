require "csv"

# Imports the pack's TroopTrack and Scouting America exports (see FILES) into families, people,
# leadership roles, funds and the ledger. Run it with `bin/rails import:trooptrack`. It is safe to
# run again: records are matched on their natural keys, and the ledger is only replayed into an empty ledger.
#
# It runs in two phases, because double_entry requires its locks to be in the outermost transaction:
#   1. roster: families, people, leaderships, and the funds and families the ledger needs (one transaction)
#   2. ledger: every TroopTrack line, replayed oldest first with its original date (one locked transaction)
# With dry_run, phase 1 is rolled back and phase 2 is only planned: pairing and balances are checked in memory.
class TroopTrackImport
  FILES = {
    households: [ "households.csv", "TroopTrack household list (Name, Address, Members)" ],
    roster: [ "roster.csv", "Scouting America Roster Report" ],
    user_accounts: [ "user_accounts.csv", "TroopTrack user accounts export" ],
    ledger: [ "ledger.csv", "TroopTrack financial account activity export" ]
  }.freeze

  PLACEHOLDER_ADDRESS = { street_address: "Unknown street", city: "Unknown", state: "al", zip: "00000" }.freeze

  # A youth member's den follows their school grade.
  GRADES = {
    "kindergarten" => "lion", "first grade" => "tiger", "second grade" => "wolf", "third grade" => "bear",
    "fourth grade" => "webelos", "fifth grade" => "aol"
  }.freeze

  # Roster grade name → Person#grade (0 is Kindergarten).
  GRADE_NUMBERS = GRADES.keys.each_with_index.to_h.freeze

  GENDERS = { "M" => "male", "F" => "female" }.freeze

  # TroopTrack access levels that only adults get.
  ADULT_ACCESS = [ "Household", "Unit", "Patrol/Den" ].freeze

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

  # A single ledger movement: from/to are account names from ledger.csv, or :external.
  Entry = Struct.new(:date, :order, :from, :to, :cents, :code, :metadata, keyword_init: true)

  attr_reader :warnings

  # Where the exports live: data/ unless TROOPTRACK_DATA_DIR says otherwise (db/seeds.rb, the rake task).
  def self.default_dir
    Pathname(ENV["TROOPTRACK_DATA_DIR"].presence || Rails.root.join("data"))
  end

  # True when every export in FILES is in dir.
  def self.files_present?(dir = default_dir)
    FILES.values.all? { |name, _| Pathname(dir).join(name).exist? }
  end

  def initialize(dir:, dry_run: false, io: $stdout)
    @dir = Pathname(dir)
    @dry_run = dry_run
    @io = io
    @warnings = Hash.new { |hash, key| hash[key] = [] }
    @counts = Hash.new(0)
  end

  def run
    load_sources
    plan_ledger

    ActiveRecord::Base.transaction do
      import_families
      import_people
      import_leaderships
      import_ledger_accounts
      @inactive_family_names = Family.inactive.where(id: (@families.values + @ledger_accounts.values.grep(Family)).map(&:id)).order(:name).pluck(:name)
      raise ActiveRecord::Rollback if @dry_run
    end

    @dry_run ? check_planned_balances : import_ledger
    print_report
    self
  end

  private

  # --- Parsing -------------------------------------------------------------------------------------

  def load_sources
    missing = FILES.reject { |_, (name, _)| @dir.join(name).exist? }
    if missing.any?
      list = missing.map { |_, (name, source)| "#{@dir.join(name)} (#{source})" }.join(", ")
      raise ArgumentError, "Missing import file(s): #{list}"
    end

    @households = CSV.read(path(:households), headers: true).map(&:to_h)
    @user_accounts = CSV.read(path(:user_accounts), headers: true).map(&:to_h).index_by { |row| key(row["First name"], row["Last name"]) }
    @roster = parse_roster
    match_roster
    @ledger_rows = CSV.read(path(:ledger), headers: true).each_with_index.map { |row, index| row.to_h.merge("index" => index) }
  end

  def path(file)
    @dir.join(FILES.fetch(file).first)
  end

  # "Breeann  Boyington " and "breeann boyington" are the same person.
  def key(*parts)
    parts.join(" ").squish.downcase
  end

  # The report has a block of header lines, then a table whose header line starts with "..".
  # Members with several positions have one row per position: they are grouped by name.
  def parse_roster
    lines = File.read(path(:roster)).lines
    @roster_date = lines.filter_map { |line| line[%r{\ADate Report Generated: (\d+/\d+/\d+)}, 1] }.first&.then { |text| parse_date(text) }
    start = lines.index { |line| line.start_with?("..memberid") } || raise(ArgumentError, "roster.csv has no ..memberid header")
    rows = CSV.parse(lines[start..].join.delete_prefix(".."), headers: true).map(&:to_h).select { |row| row["memberid"].present? }
    rows.group_by { |row| key(row["firstname"], row["lastname"]) }
  end

  # Household member name → roster key. Exact names first; then, among a surname's still-unmatched
  # household members, a nickname or middle name (Tori = Victoria, Cooper = Philip Cooper), a
  # one-letter typo (Kyrie = Kynie), or failing those the only one with the same first initial.
  def match_roster
    members = @households.flat_map { |household| household_members(household) }
    @roster_for = members.map { |member| key(member) }.select { |k| @roster.key?(k) }.index_with(&:itself)

    (@roster.keys - @roster_for.values).each do |roster_key|
      row = @roster[roster_key].first
      candidates = members.reject { |member| @roster_for.key?(key(member)) }
                          .select { |member| split_name(member).last.casecmp?(row["lastname"].squish) }
      matches = candidates.select { |member| same_person_name?(split_name(member).first, row) }
      matches = candidates.select { |member| split_name(member).first[0]&.casecmp?(row["firstname"][0]) } if matches.empty?
      next unless matches.one?

      @roster_for[key(matches.first)] = roster_key
      @warnings[:fuzzy_match] << "#{matches.first.squish} = roster #{row.values_at("firstname", "middlename", "lastname").join(" ").squish}"
    end
  end

  def same_person_name?(nickname, row)
    nick = nickname.downcase
    first = row["firstname"].to_s.squish.downcase
    names = [ first, row["middlename"].to_s.squish.downcase ].reject(&:blank?)
    names.any? { |name| name == nick || (nick.length >= 3 && name.include?(nick)) || (name.length >= 3 && nick.start_with?(name)) } ||
      DidYouMean::Levenshtein.distance(nick, first) <= 1
  end

  def roster_rows_for(full_name)
    @roster.fetch(@roster_for[key(full_name)], [])
  end

  def household_members(household)
    household["Members"].to_s.split(/\s*,\s*and\s+|\s*,\s*|\s+and\s+/).map(&:squish).reject(&:blank?)
  end

  # First and last name as one of the exports spells it; otherwise everything after the last space is the last name.
  def split_name(full_name)
    k = key(full_name)
    if (account = @user_accounts[k])
      [ account["First name"].squish, account["Last name"].squish ]
    elsif (row = @roster[k]&.first)
      [ row["firstname"].squish, row["lastname"].squish ]
    else
      first, _, last = full_name.squish.rpartition(" ")
      [ first, last ]
    end
  end

  # --- Families ----------------------------------------------------------------------------------------

  def import_families
    @families = {}
    @households.each do |household|
      name = household["Name"].squish
      @warnings[:merged_household] << name if @families.key?(name)
      family = @families[name] || find_family(name) || Family.new(name: name, username: unique_username(name), password: SecureRandom.hex(16))
      @counts[family.new_record? ? :families_created : :families_updated] += 1

      if family.new_record? || family.street_address == PLACEHOLDER_ADDRESS[:street_address]
        address = parse_address(household["Address"]) || roster_address(household)
        if address.nil?
          address = PLACEHOLDER_ADDRESS
          @warnings[:placeholder_address] << name
        end
        family.assign_attributes(address)
      end

      family.admin = true if household_members(household).any? { |member| @user_accounts[key(member)]&.dig("Access level value") == "Unit" }
      family.save!
      @families[name] = family
    end
  end

  def find_family(name)
    Family.find_by(name: name) || Family.find_by("lower(name) = ?", name.downcase)
  end

  def unique_username(name)
    base = name.parameterize(separator: "_").first(24)
    base = "#{base}_family" if base.length < 3
    candidate = base
    suffix = 1
    candidate = "#{base}#{suffix += 1}" while Family.exists?([ "lower(username) = ?", candidate ])
    candidate
  end

  # "9664 Hampshire Ct, Mobile, AL, 36695"
  def parse_address(text)
    parts = text.to_s.split(",").map(&:squish)
    return nil if parts.size < 4

    { street_address: parts[0..-4].join(", "), city: parts[-3], state: parts[-2].downcase, zip: normalize_zip(parts[-1]) }
  end

  def roster_address(household)
    row = household_members(household).flat_map { |member| roster_rows_for(member) }.find { |r| r["streetaddress"].present? }
    return nil unless row

    { street_address: row["streetaddress"].squish, city: row["city"].squish, state: row["statecode"].downcase, zip: normalize_zip(row["zip9"]) }
  end

  def normalize_zip(zip)
    digits = zip.to_s.gsub(/\D/, "")
    digits.length == 9 ? "#{digits[0, 5]}-#{digits[5, 4]}" : zip.to_s.squish
  end

  # --- People ----------------------------------------------------------------------------------------------

  def import_people
    @people = {}
    planned = @households.flat_map do |household|
      family = @families.fetch(household["Name"].squish)
      household_members(household).map { |member| plan_person(member, family) }
    end
    planned.reject! do |plan|
      next false if plan[:first_name].present? && plan[:last_name].present?

      @warnings[:unnamed_member] << "#{plan[:family].name}: #{plan[:full_name].inspect}"
    end

    # Adults who can sign in to TroopTrack claim a shared email first.
    claim_order = planned.sort_by.with_index { |plan, index| [ plan[:account]&.dig("Username").present? ? 0 : 1, index ] }
    taken_emails = {}
    taken_phones = {}
    claim_order.each do |plan|
      if (email = plan[:email]) && (owner = taken_emails[email.downcase])
        @warnings[:duplicate_email] << "#{plan[:full_name]}: #{email} is already #{owner}'s"
        plan[:email] = nil
      elsif email
        taken_emails[email.downcase] = plan[:full_name]
      end

      if (phone = plan[:phone_number]) && (owner = taken_phones[phone])
        @warnings[:duplicate_phone] << "#{plan[:full_name]}: #{phone} is already #{owner}'s"
        plan[:phone_number] = nil
      elsif phone
        taken_phones[phone] = plan[:full_name]
      end
    end

    planned.each do |plan|
      person = find_person(plan)
      @counts[person.new_record? ? :people_created : :people_updated] += 1
      person.assign_attributes(first_name: plan[:first_name], last_name: plan[:last_name], den: plan[:den])
      person.nickname = plan[:nickname] if plan[:nickname] || person.nickname&.casecmp?(plan[:first_name])
      person.assign_attributes(plan[:roster])
      person.active = true # everyone in the TroopTrack export is a current record
      %i[email phone_number scouting_america_id].each { |attr| person[attr] = plan[attr] if plan[attr].present? }
      person.save!
      @people[key(plan[:full_name])] = person
    end

    unmatched = @roster.keys - @roster_for.values
    unmatched.each { |name| @warnings[:roster_not_in_households] << @roster[name].first.values_at("firstname", "lastname").join(" ") }

    import_parent_contacts
  end

  # Youth roster rows carry a parent's email and phone (never a name). They go to the household adult who
  # already has them, or whose first name is in the email (bradley.bryars@ → Bradley). Otherwise a
  # placeholder adult, "Parent of <youth>", holds them until an admin renames them.
  def import_parent_contacts
    @people.each do |name, youth|
      row = roster_rows_for(name).find { |r| r["positionname"] == "Youth Member" } or next
      email = row["pgprimaryemail"].to_s.squish.downcase.presence
      phone = normalize_phone(row["pgprimaryphone"], "#{youth.full_name}'s parent")
      next if email.nil? && phone.nil?

      members = youth.family.people.reload.to_a
      adults = members.select(&:adult?)
      parent = adults.find { |adult| (email && adult.email&.casecmp?(email)) || (phone && adult.phone_number == phone) }
      # Someone off the roster with no TroopTrack access was imported as Other Youth; being named as a parent makes them an adult.
      candidates = adults + members.select { |member| member.other_youth? && member.scouting_america_id.blank? }
      parent ||= parent_named_in(email, candidates)&.tap do |adult|
        note = adult.other_youth? ? ", changed from Other Youth to Adult" : ""
        adult.den = :adult
        @warnings[:assumed_youth].delete(adult.full_name)
        @warnings[:parent_contact_matched] << "#{email} → #{adult.full_name} (#{youth.family.name})#{note}"
      end

      if parent.nil?
        if email && (elsewhere = Person.where.not(family: youth.family).find_by("lower(email) = ?", email))
          @warnings[:duplicate_email] << "#{youth.full_name}'s parent: #{email} is already #{elsewhere.full_name}'s (#{elsewhere.family.name})"
          next
        end

        parent = youth.family.people.build(first_name: "Parent of #{youth.preferred_first_name}", last_name: youth.last_name, den: :adult, active: true)
        @warnings[:placeholder_parent] << "#{parent.full_name} (#{youth.family.name}): #{[ email, phone ].compact.join(", ")}"
        @counts[:people_created] += 1
      end

      parent.email ||= email if email && !Person.where.not(id: parent.id).exists?([ "lower(email) = ?", email ])
      parent.phone_number ||= phone if phone && !Person.where.not(id: parent.id).exists?(phone_number: phone)
      parent.save!
    end
  end

  # The one household adult whose first name (3+ letters) is in the email's local part, if exactly one.
  def parent_named_in(email, adults)
    local = email.to_s.split("@").first.to_s.downcase
    return nil if local.empty?

    named = adults.select { |adult| [ adult.first_name, adult.preferred_first_name ].uniq.any? { |n| n.length >= 3 && local.include?(n.downcase) } }
    named.first if named.one?
  end

  def plan_person(full_name, family)
    k = key(full_name)
    first_name, last_name = split_name(full_name)
    account = @user_accounts[k]
    roster_rows = roster_rows_for(full_name)
    den = den_for(full_name, roster_rows, account)
    adult_roster_row = roster_rows.find { |row| row["positionname"] != "Youth Member" }

    email = account&.dig("Email").presence || adult_roster_row&.dig("primaryemail").presence if den == "adult"
    phone = normalize_phone(adult_roster_row&.dig("primaryphone"), full_name) if den == "adult"

    # A roster member goes by their legal first name, with the household's name for them as a nickname (Tori = Victoria).
    household_first_name = first_name
    roster_first_name = roster_rows.first&.dig("firstname").to_s.squish.presence
    first_name = roster_first_name if roster_first_name
    nickname = household_first_name unless household_first_name.casecmp?(first_name)

    { full_name: full_name.squish, family: family, first_name: first_name, nickname: nickname, household_first_name: household_first_name,
      last_name: last_name, account: account, den: den, email: email&.squish, phone_number: phone,
      scouting_america_id: roster_rows.first&.dig("memberid"), roster: roster_attributes(roster_rows) }
  end

  # Scouting America's own records for a roster member. The roster is their source, so these overwrite.
  def roster_attributes(rows)
    row = rows.first
    return {} unless row

    youth_row = rows.find { |r| r["positionname"] == "Youth Member" }
    {
      prefix: row["prefix"].to_s.squish.presence,
      middle_name: row["middlename"].to_s.squish.presence,
      suffix: row["suffix"].to_s.squish.presence,
      gender: GENDERS[row["gender"].to_s.strip.upcase],
      age: row["age"].to_s[/\A\d+\z/]&.to_i,
      grade: youth_row && GRADE_NUMBERS[youth_row["gradename"].to_s.downcase],
      syt_status: row["yptstatus"].to_s.squish.presence,
      syt_completed_on: parse_date(row["stryptcompletiondate"]),
      syt_expires_on: parse_date(row["stryptexpirationdate"]),
      registration_status: row["registrationstatus"].to_s.squish.presence,
      registration_expires_on: parse_date(row["expirydtstr"]),
      scouting_america_synced_on: @roster_date
    }
  end

  # Roster dates are m/d/Y, e.g. "08/16/2027".
  def parse_date(text)
    Date.strptime(text.to_s.strip, "%m/%d/%Y") if text.to_s.strip.match?(%r{\A\d{1,2}/\d{1,2}/\d{4}\z})
  end

  # An earlier import (or an admin) may know this person by their Scouting America ID or by either first name.
  def find_person(plan)
    if plan[:scouting_america_id] && (person = plan[:family].people.find_by(scouting_america_id: plan[:scouting_america_id]))
      return person
    end

    names = [ plan[:first_name], plan[:household_first_name] ].uniq
    plan[:family].people.where(last_name: plan[:last_name]).where(first_name: names).or(
      plan[:family].people.where(last_name: plan[:last_name], nickname: names)
    ).first || plan[:family].people.build
  end

  # Youth members' dens follow their grade. People not on the roster are adults if TroopTrack gave them
  # household access or an email, and otherwise non-member youth (siblings, former scouts).
  def den_for(full_name, roster_rows, account)
    youth_row = roster_rows.find { |row| row["positionname"] == "Youth Member" }
    if youth_row
      GRADES.fetch(youth_row["gradename"].to_s.downcase) do
        @warnings[:den_unknown] << "#{full_name}: youth with grade #{youth_row["gradename"].inspect}, imported as Other Youth"
        "other_youth"
      end
    elsif roster_rows.any? || account&.dig("Email").present? || ADULT_ACCESS.include?(account&.dig("Access level value"))
      "adult"
    else
      @warnings[:assumed_youth] << full_name.squish
      "other_youth"
    end
  end

  # "001-(251)-259-2473" and "1-256-508-3864" → 10 digits.
  def normalize_phone(value, full_name)
    return nil if value.blank?

    digits = value.gsub(/\D/, "").sub(/\A(001|1)(?=\d{10}\z)/, "")
    return digits if digits.length == 10

    @warnings[:bad_phone] << "#{full_name}: #{value}"
    nil
  end

  # --- Leaderships -------------------------------------------------------------------------------------

  def import_leaderships
    @people.each do |name, person|
      roles = []
      roster_rows_for(name).each do |row|
        position = row["positionname"].to_s.squish
        next if position == "Youth Member" || position.blank?

        if (role = POSITIONS[position.downcase])
          roles << [ role, nil ]
        else
          @warnings[:unknown_position] << "#{person.full_name}: #{position}"
        end
      end

      roles.uniq.each { |role, den| create_leadership(person, role, den) }
    end
  end

  def create_leadership(person, role, den)
    unless person.adult?
      @warnings[:leadership_skipped] << "#{person.full_name}: #{role} (not an adult)"
      return
    end

    if Leadership::DEN_ROLES.include?(role) && den.nil?
      family_dens = person.family.people.map(&:den).uniq & Leadership.dens.keys
      if family_dens.one?
        den = family_dens.first
      else
        @warnings[:leadership_skipped] << "#{person.full_name}: #{role.humanize}, den unknown (family dens: #{family_dens.join(", ").presence || "none"})"
        return
      end
    end

    leadership = Leadership.find_or_create_by!(person: person, role: role, den: den)
    @counts[:leaderships] += 1 if leadership.previously_new_record?
  end

  # --- Ledger --------------------------------------------------------------------------------------------

  # Pairs transfer legs and turns every row into an Entry, before anything is written.
  def plan_ledger
    @entries = []
    transfers, externals = @ledger_rows.partition { |row| row["Details"].to_s.start_with?("Transfer to ", "Transfer from ") }

    externals.each do |row|
      cents = cents(row["Value"])
      next @warnings[:ledger_skipped] << "#{row["Account name"]} #{row["Activity on"]}: zero amount" if cents.zero?

      account = row["Account name"]
      from, to = cents.positive? ? [ :external, account ] : [ account, :external ]
      @entries << Entry.new(date: row["Activity on"], order: row["index"], from: from, to: to, cents: cents.abs,
                            code: cents.positive? ? :deposit : :withdrawal, metadata: metadata_for(row))
    end

    # Legs pair on amount and the two accounts, same day first. TroopTrack's year-end close dates the two
    # legs a day apart (2026-07-31 / 2026-08-01), so leftovers may then pair with a leg one day off.
    leftovers = pair_transfers(transfers, max_days_apart: 0)
    leftovers = pair_transfers(leftovers, max_days_apart: 1)
    leftovers.each do |row|
      @warnings[:unpaired_transfer] << "#{row["Account name"]} #{row["Activity on"]} #{row["Value"]} (#{row["Details"]}), recorded as a deposit/withdrawal"
      cents = cents(row["Value"])
      from, to = cents.positive? ? [ :external, row["Account name"] ] : [ row["Account name"], :external ]
      @entries << Entry.new(date: row["Activity on"], order: row["index"], from: from, to: to, cents: cents.abs,
                            code: cents.positive? ? :deposit : :withdrawal, metadata: metadata_for(row).merge(unpaired_transfer: true))
    end

    # Oldest first: the file is newest first, so a higher index is older within a day.
    @entries.sort_by! { |entry| [ entry.date, -entry.order ] }

    # Each account's balance after its newest line.
    @expected_balances = @ledger_rows.group_by { |row| row["Account name"] }.transform_values { |rows| cents(rows.first["Balance"]) }
  end

  # Adds an Entry for each debit leg with a matching credit leg, and returns the legs left unpaired.
  def pair_transfers(rows, max_days_apart:)
    groups = rows.group_by do |row|
      other = row["Details"].sub(/\ATransfer (to|from) /, "")
      [ cents(row["Value"]).abs, [ row["Account name"], other ].sort ]
    end

    groups.values.flat_map do |group|
      debits, credits = group.partition { |row| cents(row["Value"]).negative? }
      debits.reject do |debit|
        credit = credits.find { |row| (Date.parse(row["Activity on"]) - Date.parse(debit["Activity on"])).abs <= max_days_apart }
        next false unless credit

        credits.delete(credit)
        @entries << Entry.new(date: [ debit["Activity on"], credit["Activity on"] ].min, order: [ debit["index"], credit["index"] ].max,
                              from: debit["Account name"], to: credit["Account name"], cents: cents(credit["Value"]),
                              code: :transfer, metadata: metadata_for(credit, debit))
      end + credits
    end
  end

  def cents(value)
    (BigDecimal(value.to_s.delete("$,").presence || "0") * 100).round.to_i
  end

  def metadata_for(row, other_leg = nil)
    descriptions = [ row["Description"], other_leg&.dig("Description") ].map { |text| text.to_s.squish }.reject(&:blank?).uniq
    stripe = row["Transaction"].presence || row["Details"].to_s[/\ATX ID: (\S+)/, 1]
    {
      memo: descriptions.join(" / ").presence,
      payee: row["Payee"].presence || other_leg&.dig("Payee").presence,
      check_number: row["Check number"].presence || other_leg&.dig("Check number").presence,
      tender_type: row["Tender type"].presence || other_leg&.dig("Tender type").presence,
      stripe_charge: stripe,
      categories: row["Categories"].presence,
      reconciled: row["Reconciled"] == "true",
      source: "trooptrack"
    }.compact
  end

  def import_ledger_accounts
    @ledger_accounts = @expected_balances.keys.index_with { |name| ledger_record_for(name) }
  end

  def ledger_record_for(account_name)
    if (match = account_name.match(/\AScout Account - (.+?)(?: \(inactive\))?\z/))
      name = match[1].squish
      find_family(name) || household_for_account(name, account_name) || begin
        @warnings[:account_only_family] << "#{name} (#{account_name}): no household, created a family with no people and a placeholder address"
        Family.create!(PLACEHOLDER_ADDRESS.merge(name: name, username: unique_username(name), password: SecureRandom.hex(16)))
      end
    elsif account_name.start_with?("Pack | ")
      Fund.find_or_create_by!(name: account_name, program_year: nil).tap { |fund| @counts[:funds] += 1 if fund.previously_new_record? }
    else
      raise ArgumentError, "Don't know how to import ledger account #{account_name.inspect}"
    end
  end

  # Households such as "Young (Mitchell)" and "Young (Kyle, Hutchens)" share a "Scout Account - Young".
  # The account goes to the one whose members' first names appear most in the account's descriptions and payees.
  def household_for_account(surname, account_name)
    candidates = @households.select { |household| household["Name"].squish.start_with?("#{surname} (") }
    return nil if candidates.empty?

    text = @ledger_rows.select { |row| row["Account name"] == account_name }.map { |row| "#{row["Description"]} #{row["Payee"]}" }.join(" ").downcase
    scores = candidates.index_with do |household|
      household_members(household).sum { |member| text.scan(/\b#{Regexp.escape(split_name(member).first.downcase)}\b/).size }
    end
    best, score = scores.max_by { |_, value| value }
    return nil if candidates.many? && (score.zero? || scores.values.count(score) > 1)

    name = best["Name"].squish
    @warnings[:account_by_description] << "#{account_name} → #{name}" if candidates.many?
    @families.fetch(name)
  end

  def check_planned_balances
    totals = Hash.new(0)
    @entries.each do |entry|
      totals[entry.from] -= entry.cents
      totals[entry.to] += entry.cents
    end
    compare_balances { |name| totals[name] }
    zero_balance_funds.each { |name| @warnings[:archived_fund] << "#{name} (would be archived)" }
  end

  def import_ledger
    if DoubleEntry::Line.exists?
      @warnings[:ledger_skipped] << "The ledger already has lines, so ledger.csv was not imported"
      return
    end

    accounts = @ledger_accounts.transform_values(&:ledger_account)
    account = ->(name) { name == :external ? Ledger.external : accounts.fetch(name) }

    DoubleEntry.lock_accounts(Ledger.external, *accounts.values) do
      @entries.each do |entry|
        DoubleEntry.transfer(Money.new(entry.cents), from: account.call(entry.from), to: account.call(entry.to),
                                                     code: entry.code, metadata: entry.metadata)
        at = Time.zone.parse(entry.date)
        DoubleEntry::Line.order(id: :desc).limit(2).update_all(created_at: at, updated_at: at)
        @counts[:ledger_transfers] += 1
      end

      compare_balances { |name| @ledger_accounts.fetch(name).reload.balance.cents }
      archive_zero_balance_funds
    end
  end

  # Pack accounts that end at $0 (e.g. last year's, closed out to Reserve Funds) are archived: read-only,
  # history kept. Only after a successful replay, since an archived fund can't take part in a transfer.
  def archive_zero_balance_funds
    zero_balance_funds.each do |name|
      fund = @ledger_accounts.fetch(name)
      next if fund.archived?

      fund.archive || raise("Couldn't archive #{name}: #{fund.errors.full_messages.to_sentence}")
      @warnings[:archived_fund] << name
    end
  end

  def zero_balance_funds
    @expected_balances.select { |name, cents| cents.zero? && name.start_with?("Pack | ") }.keys.sort
  end

  # Raises (rolling back the ledger) if any account would not match TroopTrack.
  def compare_balances
    mismatches = @expected_balances.filter_map do |name, expected|
      actual = yield(name)
      "#{name}: expected #{Money.new(expected).format}, got #{Money.new(actual).format}" unless actual == expected
    end
    raise "Ledger balances don't match TroopTrack:\n  #{mismatches.join("\n  ")}" if mismatches.any?

    @counts[:balances_checked] = @expected_balances.size
  end

  # --- Report ----------------------------------------------------------------------------------------

  WARNING_TITLES = {
    placeholder_address: "Families given the placeholder address (fix in their profile)",
    account_only_family: "Scout Accounts with no household",
    account_by_description: "Scout Accounts given to a household by the names in their descriptions (check these)",
    archived_fund: "Funds archived because they end at $0.00 (read-only; unarchive from the fund's page)",
    inactive_family: "Inactive families: no active scout in a den or unit leader (tucked away in the app)",
    merged_household: "Households listed more than once in households.csv (merged into one family)",
    placeholder_parent: "Placeholder parents created from youth roster contacts (rename them)",
    parent_contact_matched: "Youth roster parent contacts given to a household adult named in the email (check these)",
    unnamed_member: "Household members without a first and last name (not imported)",
    duplicate_email: "Emails not imported because another person already has them",
    duplicate_phone: "Phone numbers not imported because another person already has them",
    bad_phone: "Phone numbers that aren't 10 digits",
    fuzzy_match: "Household members matched to a roster member with a different name (check these)",
    assumed_youth: "Not on the roster and no TroopTrack email or household access: imported as Other Youth",
    den_unknown: "Youth whose den couldn't be determined",
    leadership_skipped: "Leadership roles not imported",
    unknown_position: "Positions with no matching leadership role",
    roster_not_in_households: "Roster members not found in households.csv (not imported)",
    unpaired_transfer: "Transfer legs with no matching opposite leg",
    ledger_skipped: "Ledger lines not imported"
  }.freeze

  NOT_IMPORTED = [
    "roster.csv: rank, program, Scout Life subscription, membership/renewal flags, and the report header (district, council, organization)",
    "user_accounts.csv: TroopTrack username, login count, last activity, access level (other than Unit → admin)",
    "ledger.csv: the Memo column (empty in the export) and Balance (only used to check the import)"
  ].freeze

  def print_report
    @io.puts(@dry_run ? "DRY RUN: nothing was saved" : "TroopTrack import complete")
    @counts.each { |name, count| @io.puts("  #{name.to_s.humanize}: #{count}") }
    @io.puts("  Ledger entries planned: #{@entries.size}") if @dry_run
    @warnings[:inactive_family].concat(@inactive_family_names)

    @warnings.each do |category, messages|
      next if messages.empty?

      @io.puts("\n#{WARNING_TITLES.fetch(category, category.to_s.humanize)} (#{messages.size}):")
      messages.uniq.each { |message| @io.puts("  - #{message}") }
    end

    @io.puts("\nNot imported (no place for it in the models):")
    NOT_IMPORTED.each { |line| @io.puts("  - #{line}") }
  end
end
