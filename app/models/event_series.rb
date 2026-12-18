# A recurring event: ordinary Events, one per date, every `interval_weeks` until `until_on` (at the latest the
# end of their program year). Each date keeps its own RSVPs, options and volunteer requests (but has no Event Account,
# so no costs: see Event#event_account?); the series just ties them together for editing, deleting and copying
# (see Event::Recurring).
class EventSeries < ApplicationRecord
  INTERVALS = (1..4).freeze

  has_many :events, -> { order(:starts_at, :id) }, dependent: :nullify, inverse_of: :event_series

  validates :interval_weeks, inclusion: { in: INTERVALS }
  validates :until_on, presence: true

  # [["Every week", 1], ["Every 2 weeks", 2], ...] for the Repeats <select>.
  def self.interval_options
    INTERVALS.map { |weeks| [ interval_label(weeks), weeks ] }
  end

  def self.interval_label(weeks)
    weeks == 1 ? "Every week" : "Every #{weeks} weeks"
  end

  # Saves `first_event` and a copy of it every `interval_weeks` weeks through `until_on`, all in one series.
  # Week arithmetic on Central Time keeps the wall-clock time across daylight saving changes.
  def self.generate!(first_event, interval_weeks:, until_on:)
    transaction do
      series = create!(interval_weeks: interval_weeks, until_on: until_on)
      first_event.event_series = series
      first_event.save!

      (1..).each do |n|
        offset = (n * interval_weeks).weeks
        break if (first_event.starts_at + offset).to_date > until_on

        first_event.copy_for_series(offset).save!
      end
      series
    end
  end

  # "Every 2 weeks until May 25, 2027"
  def summary
    "#{self.class.interval_label(interval_weeks)} until #{until_on.strftime('%b %-d, %Y')}"
  end

  # The events in this series after `event`, soonest first.
  def events_after(event)
    return events.none unless event.starts_at

    events.where(starts_at: event.starts_at..).where.not(id: event.id)
  end

  # Gives every later event in the series copies of `event`'s RSVP options and volunteer requests (without any
  # sign-ups or costs, since recurring events take no payments), skipping names it already has. Returns how many events gained something.
  def copy_extras_from!(event)
    transaction do
      events_after(event).count do |target|
        copied = event.rsvp_options.count do |option|
          next false if target.rsvp_options.where("LOWER(name) = ?", option.name.downcase).exists?

          target.rsvp_options.create!(option.attributes.slice("name", "description"))
        end
        copied += event.volunteer_requests.count do |request|
          next false if target.volunteer_requests.where("LOWER(name) = ?", request.name.downcase).exists?

          target.volunteer_requests.create!(request.attributes.slice("name", "description", "slots"))
        end
        copied.positive?
      end
    end
  end
end
