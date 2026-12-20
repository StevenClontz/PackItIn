class Event < ApplicationRecord
  include HasLedgerAccount
  include Event::Recurring
  include HasProgramYear

  # Admins choose it; a scheduled event's start must fall within it.
  belongs_to :program_year
  # The adult families can ask about the event.
  belongs_to :contact, class_name: "Person", optional: true
  has_many :rsvps, dependent: :destroy
  has_many :rsvp_options, -> { order(:id) }, dependent: :destroy
  has_many :volunteer_requests, -> { order(:id) }, dependent: :destroy
  # Files uploaded through the description editor, which links to them by blob URL.
  has_many_attached :description_files

  # The signed blob id in an ActiveStorage blob URL, e.g. /rails/active_storage/blobs/redirect/<id>/flyer.pdf
  BLOB_URL_PATTERN = %r{/rails/active_storage/blobs/(?:redirect/|proxy/)?([^/\s)]+)/}

  validates :title, presence: true
  validate :times_both_or_neither
  validate :ends_after_start
  validate :starts_within_program_year
  validate :scheduled_before_rsvps
  validate :contact_is_an_adult
  validates :packing_list_url, format: { with: %r{\Ahttps?://\S+\z}i, message: "must be a web address starting with http:// or https://" }, allow_nil: true

  normalizes :packing_list_url, with: ->(url) { url.strip.presence }

  # Where it happens, and an optional Google Maps link for directions.
  GOOGLE_MAPS_HOSTS = %w[maps.google.com maps.app.goo.gl].freeze
  GOOGLE_MAPS_PATH_HOSTS = %w[google.com www.google.com goo.gl].freeze # only under /maps
  validates :location, length: { maximum: 200 }
  validate :maps_link_is_google_maps
  normalizes :location, :maps_link, with: ->(value) { value.strip.presence }

  before_save :attach_description_files, if: :description_changed?
  after_save :remove_youth_responses, if: -> { saved_change_to_adults_only? && adults_only? }

  scope :upcoming, -> { where(ends_at: Time.current..).order(:starts_at) }
  scope :past, -> { where(ends_at: ...Time.current).order(starts_at: :desc) }
  # Events with no date yet (both times blank), oldest first. `upcoming` and `past` never include them.
  scope :unscheduled, -> { where(starts_at: nil).order(:created_at, :id) }
  # Featured events get a full card in listings (home page, upcoming events); the rest a single line.
  scope :featured, -> { where(featured: true) }
  scope :not_featured, -> { where(featured: false) }
  # Events that families can still volunteer for (upcoming or unscheduled; see #volunteering_open?)...
  scope :open_for_volunteering, -> { where(ends_at: Time.current..).or(where(starts_at: nil)) }
  # ...and those with at least one volunteer request with an open spot.
  scope :needing_volunteers, -> { where(id: VolunteerRequest.needing_volunteers.select(:event_id)) }

  # Upcoming events starting within `window` that still need volunteers, soonest first.
  scope :needing_volunteers_soon, ->(window = 1.month) { upcoming.needing_volunteers.where(starts_at: ..window.from_now) }

  # The menu badge: how many events are needing_volunteers_soon.
  def self.needing_volunteers_soon_count(window = 1.month)
    needing_volunteers_soon(window).count
  end

  # An event without times is listed but can't take RSVPs, from families or admins, until it has them.
  def scheduled?
    starts_at.present?
  end

  # After this moment only admins can change RSVPs. Defaults to the end of the event; nil while unscheduled.
  def rsvp_closes_at
    rsvp_deadline_at || ends_at if scheduled?
  end

  # Families can RSVP once the event is scheduled and an admin marks it ready, until the deadline.
  # Admins can RSVP any time the event is scheduled.
  def rsvp_open?
    scheduled? && rsvp_ready? && Time.current <= rsvp_closes_at
  end

  # Families can sign up for (or withdraw from) volunteer requests until the event ends, including while it
  # is unscheduled. Admins always can.
  def volunteering_open?
    !scheduled? || Time.current <= ends_at
  end

  # Who can RSVP or volunteer: everyone, or only adults for an adults-only event (a committee meeting).
  def eligible_people(people)
    adults_only? ? people.where(den: :adult) : people
  end

  def open_to?(person)
    !adults_only? || person.adult?
  end

  # Ready, but past the deadline (as opposed to not open yet).
  def rsvp_closed?
    scheduled? && rsvp_ready? && !rsvp_open?
  end

  # What the UI calls an event's money account, and how messages name the event.
  def ledger_account_label
    "Event Account"
  end

  def ledger_account_name
    title
  end

  # Whether the event has an Event Account. Recurring events (dates in an EventSeries) don't, so they can't take
  # payments or appear among ledger accounts; a date that moved money before that rule keeps its account and history.
  def event_account?
    !in_series? || ledger_activity?
  end


  # The event's only RSVP option, when it has exactly one: attending or maybe means that option, so nobody is
  # asked to choose it (see Rsvp).
  def sole_rsvp_option
    options = rsvp_options.limit(2).to_a
    options.first if options.size == 1
  end

  # Gives the sole option to every attending or maybe RSVP still without one, once the event's options change.
  def assign_sole_rsvp_option
    option = sole_rsvp_option or return

    rsvps.where(rsvp_option_id: nil, status: %i[attending maybe]).update_all(rsvp_option_id: option.id, updated_at: Time.current)
  end

  private

  # Keep files linked from the description owned by this event, so they aren't left as unattached blobs
  # and are purged with it. Files whose links are later removed stay attached.
  def attach_description_files
    attached_ids = description_files.blobs.ids
    blobs = description.to_s.scan(BLOB_URL_PATTERN).flatten.uniq.filter_map { |id| ActiveStorage::Blob.find_signed(id) }
    new_blobs = blobs.reject { |blob| attached_ids.include?(blob.id) }
    description_files.attach(new_blobs) if new_blobs.any?
  end

  # Turning an event adults-only drops any youth RSVPs and volunteer sign-ups it already had.
  def remove_youth_responses
    youth = Person.where.not(den: :adult)
    rsvps.where(person: youth).destroy_all
    VolunteerSignup.where(volunteer_request: volunteer_requests, person: youth).destroy_all
  end

  def maps_link_is_google_maps
    return if maps_link.nil?

    uri = URI.parse(maps_link)
    host = uri.host.to_s.downcase
    ok = uri.is_a?(URI::HTTP) && !maps_link.match?(/\s/) &&
         (GOOGLE_MAPS_HOSTS.include?(host) || (GOOGLE_MAPS_PATH_HOSTS.include?(host) && uri.path.start_with?("/maps")))
    errors.add(:maps_link, "must be a Google Maps link") unless ok
  rescue URI::InvalidURIError
    errors.add(:maps_link, "must be a Google Maps link")
  end

  def times_both_or_neither
    return if starts_at.present? == ends_at.present?

    errors.add(:base, "Start time and end time must both be set, or both left blank to leave the event unscheduled")
  end

  # Being scheduled is what lets an event take RSVPs, so it can't open them (or lose its date once it has some).
  def scheduled_before_rsvps
    return if scheduled?

    errors.add(:rsvp_ready, "can't be checked until the event is scheduled") if rsvp_ready?
    errors.add(:base, "Start and end times can't be cleared once people have RSVPed") if persisted? && rsvps.exists?
  end

  def starts_within_program_year
    return if starts_at.blank? || program_year.blank? || program_year.covers?(starts_at)

    errors.add(:starts_at, "must fall within the #{program_year.name} program year (#{program_year.date_range})")
  end

  def ends_after_start
    return if starts_at.blank? || ends_at.blank?

    errors.add(:ends_at, "must be after the start time") unless ends_at > starts_at
  end

  def contact_is_an_adult
    errors.add(:contact, "must be an adult") if contact && !contact.adult?
  end
end
