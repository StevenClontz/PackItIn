require "test_helper"

class CalendarTest < ActionDispatch::IntegrationTest
  test "guests can fetch the calendar feed" do
    get calendar_path

    assert_response :success
    assert_equal "text/calendar", response.media_type
    assert_includes response.body, "BEGIN:VCALENDAR"
    assert_includes response.body, "X-WR-CALNAME:"
  end

  test "the feed lists events with stable ids and UTC times" do
    meeting = events(:pack_meeting)
    get calendar_path

    cal = Icalendar::Calendar.parse(response.body).first
    entry = cal.events.find { |e| e.uid == "event-#{meeting.id}@www.example.com" }

    assert entry, "expected the pack meeting in the feed"
    assert_equal "Pack Meeting", entry.summary
    assert_equal meeting.starts_at.to_i, entry.dtstart.to_i
    assert_equal meeting.ends_at.to_i, entry.dtend.to_i
    assert_match(/DTSTART:\d{8}T\d{6}Z/, response.body)
    assert_equal event_url(meeting), entry.description.to_s
    assert_not_includes response.body, "advancement awards"
    assert_includes cal.events.map(&:summary), "Fall Campout"
    assert_includes cal.events.map(&:summary), "Trail Hike"
  end

  test "the feed gives an event's location and map link" do
    meeting = events(:pack_meeting)
    meeting.update!(location: "Zilker Park", maps_link: "https://maps.app.goo.gl/abc123")
    get calendar_path

    entry = Icalendar::Calendar.parse(response.body).first.events.find { |e| e.uid == "event-#{meeting.id}@www.example.com" }
    assert_equal "Zilker Park", entry.location.to_s
    assert_equal "#{event_url(meeting)}\n\nMap: https://maps.app.goo.gl/abc123", entry.description.to_s
  end

  test "multi-day events are all-day across their days, with the times in the notes" do
    travel_to Time.zone.local(2026, 10, 1, 12)
    campout = Event.create!(title: "River Campout", starts_at: Time.zone.local(2026, 10, 16, 16), ends_at: Time.zone.local(2026, 10, 18, 10),
                            program_year: program_year_for(Time.zone.local(2026, 10, 16)))
    get calendar_path

    entry = Icalendar::Calendar.parse(response.body).first.events.find { |e| e.uid == "event-#{campout.id}@www.example.com" }
    assert_equal Date.new(2026, 10, 16), entry.dtstart.to_date
    assert_equal Date.new(2026, 10, 19), entry.dtend.to_date, "all-day DTEND is the day after the last day"
    assert_match(/DTSTART;VALUE=DATE:20261016/, response.body)
    assert_match(/DTEND;VALUE=DATE:20261019/, response.body)
    assert_equal "Starts Fri Oct 16, 4:00 PM · Ends Sun Oct 18, 10:00 AM\n\n#{event_url(campout)}", entry.description.to_s
  end

  test "every date of a recurring event is in the feed" do
    first = Event.new(title: "Den Meeting", starts_at: 1.week.from_now.change(hour: 18), ends_at: 1.week.from_now.change(hour: 19),
                      program_year: program_year_for(1.week.from_now), repeat_every_weeks: 1, repeat_until: 3.weeks.from_now.to_date)
    assert first.save_with_repeats
    dates = first.event_series.events.to_a
    assert_operator dates.size, :>=, 3
    get calendar_path

    uids = Icalendar::Calendar.parse(response.body).first.events.map(&:uid)
    dates.each { |event| assert_includes uids, "event-#{event.id}@www.example.com" }
  end

  test "events that ended over a year ago are left out" do
    Event.create!(title: "Ancient Derby", starts_at: 2.years.ago, ends_at: 2.years.ago + 2.hours, program_year: program_year_for(2.years.ago))
    get calendar_path

    assert_not_includes response.body, "Ancient Derby"
  end

  test "an edited event invalidates the cached feed" do
    get calendar_path
    etag = response.headers["ETag"]

    get calendar_path, headers: { "If-None-Match" => etag }
    assert_response :not_modified

    events(:pack_meeting).update!(title: "Pack Meeting (moved)")
    get calendar_path, headers: { "If-None-Match" => etag }
    assert_response :success
    assert_includes response.body, "Pack Meeting (moved)"
  end

  test "the events page offers subscribe links" do
    get events_path

    assert_select "a[href^='https://calendar.google.com/calendar/render?cid=webcal']"
    assert_select "a[href='webcal://www.example.com/calendar.ics']"
    assert_select "input[value='http://www.example.com/calendar.ics']"
  end

  test "the homepage offers subscribe links" do
    get root_path

    assert_select "a[href^='https://calendar.google.com/calendar/render?cid=webcal']"
    assert_select "a[href='webcal://www.example.com/calendar.ics']"
    assert_select "input[value='http://www.example.com/calendar.ics']"
  end
end
