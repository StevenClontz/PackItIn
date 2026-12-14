# A task an admin asks for help with on an event ("Bring snacks", "Set up tables"). It takes any number of
# volunteers when `slots` is blank, or at most `slots` of them. Families sign their own people up.
class VolunteerRequest < ApplicationRecord
  belongs_to :event
  has_many :volunteer_signups, -> { order(:id) }, dependent: :destroy, inverse_of: :volunteer_request
  has_many :people, through: :volunteer_signups

  validates :name, presence: true, uniqueness: { scope: :event_id, case_sensitive: false }
  validates :slots, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validate :slots_cover_existing_signups

  def unlimited?
    slots.nil?
  end

  def filled_count
    volunteer_signups.size
  end

  # nil when unlimited.
  def remaining_slots
    [ slots - filled_count, 0 ].max unless unlimited?
  end

  def full?
    !unlimited? && remaining_slots.zero?
  end

  # "2 of 4 spots filled", or "3 volunteers so far" when unlimited.
  def slots_summary
    if unlimited?
      "#{filled_count} #{'volunteer'.pluralize(filled_count)} so far"
    else
      "#{filled_count} of #{slots} #{slots == 1 ? 'spot' : 'spots'} filled"
    end
  end

  private

  def slots_cover_existing_signups
    return if unlimited? || new_record? || !slots_changed?

    taken = volunteer_signups.count
    errors.add(:slots, "can't be fewer than the #{taken} people already signed up") if slots < taken
  end
end
