# Recurring events (see EventSeries): creating an event that repeats every N weeks, and editing or deleting
# one date or that date and the later ones in its series.
module Event::Recurring
  extend ActiveSupport::Concern

  # What carries forward from one date to the rest of its series (times are handled separately).
  SERIES_ATTRIBUTES = %w[title description contact_id packing_list_url location maps_link adults_only featured rsvp_ready program_year_id].freeze

  included do
    belongs_to :event_series, optional: true

    # Set on the new-event form. Blank weeks: doesn't repeat. Blank until: through the end of the program year.
    attribute :repeat_every_weeks, :integer
    attribute :repeat_until, :date

    validate :repeat_settings, on: :create, if: :repeating?
    after_destroy :remove_empty_series
  end

  def in_series?
    event_series_id.present?
  end

  def repeating?
    repeat_every_weeks.present?
  end

  # The last date a new repeating event would repeat on.
  def repeat_through
    repeat_until || program_year&.last_day
  end

  # Saves the event, and when it repeats, its copies through `repeat_through`. Returns true or false like `save`.
  def save_with_repeats
    return save unless repeating?
    return false unless valid?

    EventSeries.generate!(self, interval_weeks: repeat_every_weeks, until_on: repeat_through)
    true
  rescue ActiveRecord::RecordInvalid => e
    errors.add(:base, "#{e.record.starts_at&.strftime('%b %-d')} event: #{e.record.errors.full_messages.to_sentence}") unless e.record == self
    false
  end

  # This event as a later date in its series, `offset` after it (unsaved).
  def copy_for_series(offset)
    self.class.new(attributes.slice(*SERIES_ATTRIBUTES)).tap do |copy|
      copy.event_series = event_series
      copy.starts_at = starts_at + offset
      copy.ends_at = ends_at + offset
      copy.rsvp_deadline_at = rsvp_deadline_at && rsvp_deadline_at + offset
    end
  end

  # Updates this event, then makes the same changes to the later events in its series: the attributes that
  # changed here, a move of the start (by the same days and time of day), the length and the RSVP deadline
  # relative to the start. All or nothing. Returns the number of later events updated, or false.
  def update_with_later_events(attrs)
    later = event_series ? event_series.events_after(self).to_a : []
    old_start = starts_at

    transaction do
      update!(attrs)
      changed = saved_changes.slice(*SERIES_ATTRIBUTES).transform_values(&:last)
      later.each { |event| event.update!(changed.merge(shifted_times_for(event, old_start))) }
    end
    later.size
  rescue ActiveRecord::RecordInvalid => e
    errors.add(:base, "#{e.record.starts_at&.strftime('%b %-d')} event: #{e.record.errors.full_messages.to_sentence}") unless e.record == self
    false
  end

  # Destroys this event and the later events in its series, all or nothing. Returns the number destroyed, or false.
  # (Raising out of the transaction, rather than ActiveRecord::Rollback, also undoes it when nested in another.)
  def destroy_with_later_events
    doomed = [ self ] + (event_series ? event_series.events_after(self).to_a : [])
    transaction { doomed.each(&:destroy!) }
    doomed.size
  rescue ActiveRecord::RecordNotDestroyed => e
    errors.add(:base, e.record.errors.full_messages.to_sentence)
    false
  end

  # This event's place in its series: [3, 30] for the 3rd of 30.
  def series_position
    ids = event_series.events.ids
    [ ids.index(id) + 1, ids.size ]
  end

  def previous_in_series
    event_series.events.where(starts_at: ...starts_at).last if starts_at
  end

  # The soonest date in its series that hasn't ended yet.
  def soonest_upcoming_in_series?
    in_series? && event_series.events.upcoming.first == self
  end

  def next_in_series
    event_series.events_after(self).first
  end

  private

  # New times for a later event in the series, following how this event's times just changed.
  def shifted_times_for(event, old_start)
    return {} unless saved_change_to_starts_at? || saved_change_to_ends_at? || saved_change_to_rsvp_deadline_at?
    return { starts_at: nil, ends_at: nil, rsvp_deadline_at: nil } unless scheduled?
    return {} unless event.scheduled? && old_start

    # Same calendar days and time-of-day change, so "6 PM Monday" becomes "7 PM Tuesday" for every date.
    days = (starts_at.to_date - old_start.to_date).to_i
    seconds = starts_at.seconds_since_midnight - old_start.seconds_since_midnight
    new_start = event.starts_at.advance(days: days, seconds: seconds)
    {
      starts_at: new_start,
      ends_at: new_start + (ends_at - starts_at),
      rsvp_deadline_at: rsvp_deadline_at && new_start + (rsvp_deadline_at - starts_at)
    }
  end

  def repeat_settings
    unless EventSeries::INTERVALS.include?(repeat_every_weeks)
      errors.add(:repeat_every_weeks, "must be every 1 to 4 weeks")
      return
    end
    return errors.add(:base, "An event needs a start time to repeat") unless scheduled?
    return if program_year.blank?

    if repeat_through < starts_at.to_date
      errors.add(:repeat_until, "must be on or after the start date")
    elsif repeat_through > program_year.last_day
      errors.add(:repeat_until, "must be within the #{program_year.name} program year (#{program_year.date_range})")
    end
  end

  def remove_empty_series
    event_series.destroy if event_series && !event_series.events.exists?
  end
end
