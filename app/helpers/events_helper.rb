module EventsHelper
  # "Mon, Oct 5 · 6:30 PM", or "Date TBD" for an unscheduled event: the date on a one-line listing.
  def short_event_time(event)
    event.scheduled? ? event.starts_at.strftime("%a, %b %-d · %-I:%M %p") : "Date TBD"
  end

  def format_event_time(time)
    time.strftime("%a, %b %-d, %-I:%M %p %Z")
  end

  # "Sat, Oct 3, 6:00 PM to 7:30 PM CDT", two full stamps when the event spans days, or
  # "Date to be announced" while it is unscheduled.
  def event_time_range(event)
    if !event.scheduled?
      "Date to be announced"
    elsif event.starts_at.to_date == event.ends_at.to_date
      "#{event.starts_at.strftime('%a, %b %-d, %-I:%M %p')} to #{event.ends_at.strftime('%-I:%M %p %Z')}"
    else
      "#{format_event_time(event.starts_at)} to #{format_event_time(event.ends_at)}"
    end
  end
end
