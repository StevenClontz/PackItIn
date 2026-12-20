require "test_helper"

class RecurringEventsTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def assert_denied
    assert_redirected_to root_path
    follow_redirect!
    assert_match "not authorized", response.body
  end

  setup { travel_to Time.zone.local(2026, 9, 1, 12) }

  def year
    ProgramYear.find_or_create_by!(start_year: 2026)
  end

  # Weekly Monday den meetings, Oct 5 through Oct 26, 2026.
  def create_series
    event = Event.new(title: "Den Meeting", program_year: year, starts_at: Time.zone.local(2026, 10, 5, 18, 30),
                      ends_at: Time.zone.local(2026, 10, 5, 20), rsvp_ready: true, repeat_every_weeks: 1, repeat_until: Date.new(2026, 10, 26))
    assert event.save_with_repeats
    event.event_series.events.to_a
  end

  test "only the soonest upcoming date in a series gets the RSVPs open badge" do
    events = create_series
    assert events.all?(&:rsvp_open?)

    # The home page lists one-line events only a few weeks ahead: get all four dates in that window.
    travel_to Time.zone.local(2026, 10, 1, 12)
    get root_path
    assert_select "li.event-line", text: /Den Meeting/, count: 4
    assert_select "li.event-line .rsvps-open", count: 1
    assert_select "li.event-line", text: /Den Meeting.*RSVPs open/m, count: 1 do |line|
      assert_select line, "a[href=?]", event_path(events.first)
    end

    travel_to Time.zone.local(2026, 10, 6, 12)
    get root_path
    assert_select "li.event-line .rsvps-open", count: 1
    assert_select "li.event-line", text: /Den Meeting.*RSVPs open/m do |line|
      assert_select line, "a[href=?]", event_path(events.second)
    end
  end

  test "the Recurring event badge links to a public page listing every date in the series" do
    events = create_series
    other = Event.create!(title: "Hike", program_year: year, starts_at: Time.zone.local(2026, 10, 10, 9), ends_at: Time.zone.local(2026, 10, 10, 12))

    get events_path
    assert_select "a.repeats[href=?]", event_series_path(events.first.event_series), text: "Recurring event"
    assert_select "li.event-line", text: /Den Meeting/ do |lines|
      lines.each { |line| assert_select line, ".date-tile", count: 1 }
    end
    assert_select "li.event-line", text: /Hike/ do
      assert_select ".date-tile", count: 0, message: "only recurring events get a date tile on one line"
    end

    get event_series_path(events.first.event_series)
    assert_response :success
    assert_select "h2", "Den Meeting"
    assert_match "Every week until Oct 26, 2026", response.body
    assert_select "#upcoming_dates li.event-line", count: 4
    events.each { |event| assert_select "#upcoming_dates a[href=?]", event_path(event) }
    assert_select "a[href=?]", event_path(other), count: 0
    assert_select "#past_dates", count: 0

    travel_to Time.zone.local(2026, 10, 15, 12)
    get event_series_path(events.first.event_series)
    assert_select "#upcoming_dates li.event-line", count: 2
    assert_select "#past_dates li.event-line", count: 2
  end

  test "an event's page links to all dates in its series" do
    events = create_series
    get event_path(events.second)
    assert_select "#series a[href=?]", event_series_path(events.first.event_series), text: "All dates"
  end

  test "admin creates a weekly event from the form" do
    sign_in_as "adminfamily"

    get new_event_path
    assert_select "select[name=?]", "event[repeat_every_weeks]" do
      assert_select "option[value='']", "Does not repeat"
      assert_select "option[value='2']", "Every 2 weeks"
    end
    assert_select "input[type=date][name=?]", "event[repeat_until]"

    assert_difference "Event.count" => 4, "EventSeries.count" => 1 do
      post events_path, params: { event: { title: "Den Meeting", program_year_id: year.id, starts_at: "2026-10-05T18:30", ends_at: "2026-10-05T20:00",
                                           repeat_every_weeks: "1", repeat_until: "2026-10-26" } }
    end
    first = Event.where(title: "Den Meeting").order(:starts_at).first
    assert_redirected_to event_path(first)
    follow_redirect!
    assert_match "4 events created, every week until Oct 26, 2026.", response.body
    assert_match "Repeats: Every week until Oct 26, 2026 · event 1 of 4", response.body
    assert_select "#series a", text: "Next →"

    get events_path
    assert_select "li", text: /Den Meeting.*Recurring event/m, count: 4
  end

  test "a bad repeat setting re-renders the form and creates nothing" do
    sign_in_as "adminfamily"
    assert_no_difference "Event.count" do
      post events_path, params: { event: { title: "Den Meeting", program_year_id: year.id, starts_at: "2026-10-05T18:30", ends_at: "2026-10-05T20:00",
                                           repeat_every_weeks: "1", repeat_until: "2027-09-01" } }
    end
    assert_response :unprocessable_entity
    assert_select "#error_explanation", /Repeat until must be within the 2026-2027 program year/
  end

  test "editing an existing event can't make it repeat" do
    sign_in_as "adminfamily"
    get edit_event_path(events(:pack_meeting))
    assert_select "select[name=?]", "event[repeat_every_weeks]", count: 0

    patch event_path(events(:pack_meeting)), params: { event: { title: "Pack Meeting", repeat_every_weeks: "1" } }
    assert_not events(:pack_meeting).reload.in_series?
  end

  test "admin edits only this event, or this and later events" do
    first, second, third, fourth = create_series
    sign_in_as "adminfamily"

    get edit_event_path(second)
    assert_select "input[type=radio][name=apply_to][value=this][checked]"
    assert_select "input[type=radio][name=apply_to][value=later]"

    patch event_path(second), params: { apply_to: "this", event: { title: "Special Den Meeting" } }
    assert_equal "Special Den Meeting", second.reload.title
    assert_equal "Den Meeting", third.reload.title

    patch event_path(third), params: { apply_to: "later", event: { title: "Den Night", starts_at: "2026-10-19T19:00", ends_at: "2026-10-19T20:30" } }
    assert_redirected_to event_path(third)
    follow_redirect!
    assert_match "Event and 1 later event updated.", response.body
    assert_equal [ "Den Meeting", "Special Den Meeting", "Den Night", "Den Night" ], [ first, second, third, fourth ].map { |event| event.reload.title }
    assert_equal Time.zone.local(2026, 10, 26, 19), fourth.starts_at
  end

  test "admin deletes one event, or this and later events" do
    first, second, third, fourth = create_series
    sign_in_as "adminfamily"

    get event_path(second)
    assert_select "form[action=?] button", event_path(second), text: "Delete this event"
    assert_select "form[action=?] button", event_path(second, scope: "later"), text: "Delete this and later events"

    assert_difference "Event.count", -1 do
      delete event_path(second)
    end
    assert_difference "Event.count", -2 do
      delete event_path(third, scope: "later")
    end
    follow_redirect!
    assert_match "2 events deleted.", response.body
    assert_equal [ first ], first.event_series.events.reload.to_a
    assert_not Event.exists?(fourth.id)
  end

  test "admin copies ways to attend and volunteer requests to later events" do
    first, _second, _third, fourth = create_series
    first.rsvp_options.create!(name: "With dinner")
    sign_in_as "adminfamily"

    get event_path(first)
    assert_select "form[action=?] button", copy_extras_to_series_event_path(first)

    post copy_extras_to_series_event_path(first)
    assert_redirected_to event_path(first)
    follow_redirect!
    assert_match "Copied to 3 later events.", response.body
    assert fourth.rsvp_options.exists?(name: "With dinner")

    get event_path(fourth)
    assert_select "form[action=?]", copy_extras_to_series_event_path(fourth), count: 0, message: "nothing later to copy to"
  end

  test "families see the series but no series controls, and can't use them" do
    first, second = create_series
    sign_in_as "examplefamily"

    get event_path(second)
    assert_match "Repeats: Every week until Oct 26, 2026 · event 2 of 4", response.body
    assert_select "button", text: /Delete|Copy/, count: 0

    post copy_extras_to_series_event_path(first)
    assert_denied
    assert_no_difference "Event.count" do
      delete event_path(second, scope: "later")
    end
    assert_denied
  end

  test "each date in a series has its own RSVPs" do
    first, second = create_series
    sign_in_as "examplefamily"

    patch event_rsvp_path(first), params: { rsvps: { people(:smith_dad).id => { status: "attending" } } }
    assert_equal "attending", Rsvp.find_by!(event: first, person: people(:smith_dad)).status
    assert_nil Rsvp.find_by(event: second, person: people(:smith_dad))
  end

  test "recurring events have no Event Account and no costs" do
    first, = create_series
    sign_in_as "adminfamily"

    get event_path(first)
    assert_select "a[href=?]", event_account_path(first), count: 0

    get event_account_path(first)
    assert_redirected_to event_path(first)

    get new_event_rsvp_option_path(first)
    assert_select "input[name=?]", "rsvp_option[cost_dollars]", count: 0
    assert_match "Recurring events have no Event Account", response.body
  end
end
