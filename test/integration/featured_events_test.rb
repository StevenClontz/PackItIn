require "test_helper"

class FeaturedEventsTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def create_event(title, starts_at, featured:)
    Event.create!(title: title, starts_at: starts_at, ends_at: starts_at + 2.hours, featured: featured,
                  program_year: program_year_for(starts_at), description: "About #{title}.")
  end

  test "events taking RSVPs get an RSVPs open badge" do
    open_event = create_event("Open Hike", 3.days.from_now, featured: true)
    open_event.update!(rsvp_ready: true)
    create_event("Not Ready Hike", 4.days.from_now, featured: true)

    get root_path

    assert_select "li.event-card", text: /Open Hike/ do
      assert_select ".rsvps-open", "RSVPs open"
    end
    assert_select "li.event-card", text: /Not Ready Hike/ do
      assert_select ".rsvps-open", count: 0
    end
    assert_no_match "RSVPs not open yet", response.body
  end

  test "the home page shows featured events as large cards and the rest as small ones, in date order" do
    get root_path

    assert_select "li.event-card", text: /Fall Campout/ do
      assert_select "span", text: events(:campout).starts_at.strftime("%b")
      assert_select "p", text: /Weekend campout\. Bring a sleeping bag\./
    end
    assert_select "li.event-line", text: /Pack Meeting/ do
      starts_at = events(:pack_meeting).starts_at
      assert_select ".date-tile span", text: starts_at.strftime("%b")
      assert_select ".date-tile span", text: starts_at.strftime("%d")
      assert_select "span", text: starts_at.strftime("%a %-I:%M %p")
      assert_select "p", count: 0, message: "no description or RSVP lines"
    end
    assert_select "li.event-card", text: /Spring Campout/
    assert_select "li.event-card .date-tbd", "TBD"

    titles = css_select("li.event-card, li.event-line").map { |li| li.at_css("a").text }
    assert_equal [ "Pack Meeting", "Den Leader Planning", "Fall Campout", "Weekend Trip", "Spring Campout" ], titles,
                 "by date (lines and cards mixed), then not yet scheduled"
  end

  test "the home page shows the next five featured events, and other events only for the next four weeks" do
    7.times { |n| create_event("Featured #{n}", (6 + n).weeks.from_now, featured: true) }
    create_event("Soon Den Meeting", 3.weeks.from_now, featured: false)
    create_event("Far Den Meeting", 5.weeks.from_now, featured: false)

    get root_path
    assert_select "li.event-card", text: /Featured|Fall Campout|Weekend Trip/, count: 5
    assert_select "li.event-card", text: /Featured 3/, count: 0, message: "only the next five featured"
    assert_select "li.event-line", text: /Soon Den Meeting/
    assert_select "li", text: /Far Den Meeting/, count: 0
  end

  test "the events page uses cards and lines for coming events, with admin controls on both" do
    sign_in_as "adminfamily"
    get events_path

    assert_select "li.event-card", text: /Fall Campout/ do
      assert_select "a[href=?]", edit_event_path(events(:campout)), text: "Edit"
      assert_select "button", text: "Delete"
    end
    assert_select "li.event-line", text: /Pack Meeting/ do
      assert_select "a[href=?]", edit_event_path(events(:pack_meeting)), text: "Edit"
    end
    assert_select "li.event-card", text: /Spring Campout/, count: 1, message: "not yet scheduled too"
  end

  test "past events stay small cards, featured or not" do
    events(:past_hike).update!(featured: true)
    get events_path
    assert_select "li.event-card", text: /Trail Hike/, count: 0
    assert_select "li.event-line", text: /Trail Hike/ do
      assert_select ".date-tile", count: 1
    end
  end

  test "admins can feature an event" do
    sign_in_as "adminfamily"
    get edit_event_path(events(:pack_meeting))
    assert_select "input[type=checkbox][name=?]", "event[featured]"

    patch event_path(events(:pack_meeting)), params: { event: { featured: "1" } }
    assert events(:pack_meeting).reload.featured?
  end

  test "a series copies Featured to each date, and this-and-later changes carry it" do
    year = ProgramYear.find_or_create_by!(start_year: 2026)
    first = Event.new(title: "Den Meeting", program_year: year, starts_at: Time.zone.local(2026, 10, 5, 18, 30),
                      ends_at: Time.zone.local(2026, 10, 5, 20), featured: true, repeat_every_weeks: 1, repeat_until: Date.new(2026, 10, 19))
    assert first.save_with_repeats
    _first, second, third = first.event_series.events.to_a
    assert second.featured? && third.featured?

    second.update_with_later_events(featured: false)
    assert_not third.reload.featured?
    assert first.reload.featured?
  end
end
