# One person volunteering for a VolunteerRequest, with optional notes for context ("Can stay until 3pm").
class VolunteerSignup < ApplicationRecord
  belongs_to :volunteer_request
  belongs_to :person

  normalizes :notes, with: ->(notes) { notes.strip.presence }

  validates :person_id, uniqueness: { scope: :volunteer_request_id, message: "is already signed up for this" }
  validates :notes, length: { maximum: 1000 }
  validate :request_has_room, on: :create
  validate :person_is_active, on: :create
  validate :adult_for_adults_only_event

  delegate :event, to: :volunteer_request, allow_nil: true

  private

  def request_has_room
    return if volunteer_request.blank? || volunteer_request.unlimited?

    errors.add(:base, "#{volunteer_request.name} is already full") if volunteer_request.volunteer_signups.count >= volunteer_request.slots
  end

  def adult_for_adults_only_event
    errors.add(:base, "#{event.title} is for adult pack members only") if event && person && !event.open_to?(person)
  end

  def person_is_active
    errors.add(:person, "isn't active") if person && !person.active?
  end
end
