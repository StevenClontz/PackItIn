class Event < ApplicationRecord
  include HasLedgerAccount

  # The adult families can ask about the event.
  belongs_to :contact, class_name: "Person", optional: true
  has_many :rsvps, dependent: :destroy
  has_many :rsvp_options, -> { order(:id) }, dependent: :destroy
  has_many :volunteer_requests, -> { order(:id) }, dependent: :destroy
  # Files uploaded through the description editor, which links to them by blob URL.
  has_many_attached :description_files

  # The signed blob id in an ActiveStorage blob URL, e.g. /rails/active_storage/blobs/redirect/<id>/flyer.pdf
  BLOB_URL_PATTERN = %r{/rails/active_storage/blobs/(?:redirect/|proxy/)?([^/\s)]+)/}

  validates :title, :starts_at, :ends_at, presence: true
  validate :ends_after_start
  validate :contact_is_an_adult
  validates :packing_list_url, format: { with: %r{\Ahttps?://\S+\z}i, message: "must be a web address starting with http:// or https://" }, allow_nil: true

  normalizes :packing_list_url, with: ->(url) { url.strip.presence }

  before_save :attach_description_files, if: :description_changed?
  after_save :remove_youth_responses, if: -> { saved_change_to_adults_only? && adults_only? }

  scope :upcoming, -> { where(ends_at: Time.current..).order(:starts_at) }
  scope :past, -> { where(ends_at: ...Time.current).order(starts_at: :desc) }

  # The pack's program year runs July through June. The latest July 1 at or before `time`.
  def self.program_year_start(time = Time.current)
    time = time.in_time_zone
    Time.zone.local(time.month >= 7 ? time.year : time.year - 1, 7, 1)
  end

  # "2025-2026": the program year this event starts in.
  def program_year
    first = self.class.program_year_start(starts_at).year
    "#{first}-#{first + 1}"
  end

  # After this moment only admins can change RSVPs. Defaults to the end of the event.
  def rsvp_closes_at
    rsvp_deadline_at || ends_at
  end

  # Families can RSVP once an admin marks the event ready, until the deadline. Admins always can.
  def rsvp_open?
    rsvp_ready? && Time.current <= rsvp_closes_at
  end

  # Families can sign up for (or withdraw from) volunteer requests until the event ends. Admins always can.
  def volunteering_open?
    Time.current <= ends_at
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
    rsvp_ready? && !rsvp_open?
  end

  # What the UI calls an event's money account, and how messages name the event.
  def ledger_account_label
    "Event Account"
  end

  def ledger_account_name
    title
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

  def ends_after_start
    return if starts_at.blank? || ends_at.blank?

    errors.add(:ends_at, "must be after the start time") unless ends_at > starts_at
  end

  def contact_is_an_adult
    errors.add(:contact, "must be an adult") if contact && !contact.adult?
  end
end
