require "test_helper"

class EventsTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def assert_denied
    assert_redirected_to root_path
    follow_redirect!
    assert_match "not authorized", response.body
  end

  def valid_event_params(**overrides)
    { event: { title: "Cookout", description: "Burgers", starts_at: "2026-10-03T18:00", ends_at: "2026-10-03T19:30",
               program_year_id: ProgramYear.find_or_create_by!(start_year: 2026).id }.merge(overrides) }
  end

  # --- guests ---

  test "guests can view events but must sign in to manage them" do
    get events_path
    assert_response :success

    get event_path(events(:pack_meeting))
    assert_response :success

    [ new_event_path, edit_event_path(events(:pack_meeting)) ].each do |path|
      get path
      assert_redirected_to new_family_session_path, "GET #{path}"
    end

    assert_no_difference "Event.count" do
      post events_path, params: valid_event_params
      patch event_path(events(:pack_meeting)), params: { event: { title: "X" } }
      delete event_path(events(:pack_meeting))
    end
    assert_equal "Pack Meeting", events(:pack_meeting).reload.title
  end

  test "guests see event details but no RSVP form or admin controls" do
    get event_path(events(:pack_meeting))
    assert_response :success
    assert_select "h2", "Pack Meeting"
    assert_select "form", count: 0
    assert_select "h3", text: "All responses", count: 0
    assert_match "Log in", response.body
  end

  test "home page links to events for guests too" do
    get root_path
    assert_select "a[href=?]", events_path, text: "Events"
  end

  # --- non-admin: read only ---

  test "non-admin sees upcoming and past events with no controls" do
    sign_in_as "examplefamily"

    get events_path
    assert_response :success
    assert_select "h3", "Upcoming"
    assert_select "h3", "Past"
    assert_select "a[href=?]", event_path(events(:pack_meeting)), text: "Pack Meeting"
    assert_select "a[href=?]", event_path(events(:campout)), text: "Fall Campout"
    assert_select "a[href=?]", event_path(events(:past_hike)), text: "Trail Hike"
    assert_select "a", text: "New event", count: 0
    assert_select "a", text: "Edit", count: 0
    assert_select "button", text: "Delete", count: 0
  end

  test "index puts each event in the right section" do
    # Mid program year, so the two-week-old hike can't fall before August 1.
    travel_to Time.zone.local(2026, 12, 14, 12)
    events(:past_hike).update!(starts_at: Time.zone.local(2026, 12, 1, 9), ends_at: Time.zone.local(2026, 12, 1, 12),
                               program_year: program_year_for(Time.zone.local(2026, 12, 1)))
    sign_in_as "examplefamily"
    get events_path

    upcoming, unscheduled, past = response.body.split("<h3", 4).last(3)
    assert_includes upcoming, "Pack Meeting"
    assert_includes upcoming, "Fall Campout"
    assert_not_includes upcoming, "Trail Hike"
    assert_not_includes upcoming, "Spring Campout"
    assert_match(/\A[^<]*>Not yet scheduled</, unscheduled)
    assert_includes unscheduled, "Spring Campout"
    assert_includes unscheduled, "Date to be announced"
    assert_includes past, "Trail Hike"
    assert_not_includes past, "Spring Campout"
  end

  test "non-admin can view an event but sees no edit or delete controls" do
    sign_in_as "examplefamily"

    get event_path(events(:pack_meeting))
    assert_response :success
    assert_select "h2", "Pack Meeting"
    assert_match "Monthly pack meeting", response.body
    assert_select "a", text: "Edit", count: 0
    assert_select "button", text: "Delete", count: 0
  end

  test "non-admin cannot create, edit, update or delete events" do
    sign_in_as "examplefamily"

    get new_event_path
    assert_denied
    get edit_event_path(events(:pack_meeting))
    assert_denied

    assert_no_difference "Event.count" do
      post events_path, params: valid_event_params
      assert_denied
      delete event_path(events(:pack_meeting))
      assert_denied
    end

    patch event_path(events(:pack_meeting)), params: { event: { title: "Hijacked" } }
    assert_denied
    assert_equal "Pack Meeting", events(:pack_meeting).reload.title
  end

  test "home page links to events for signed-in families" do
    sign_in_as "examplefamily"
    get root_path
    assert_select "a[href=?]", events_path, text: "Events"
  end

  test "home page shows the signed-in family's Scout Account balance and links to it" do
    transact from: :outside, to: families(:one), dollars: 42
    sign_in_as "examplefamily"

    get root_path
    assert_response :success
    assert_match "$42.00", response.body
    assert_select "a[href=?]", family_account_path(families(:one)), text: "View full statement"
  end

  test "home page has no Scout Account balance for guests" do
    get root_path
    assert_response :success
    assert_no_match "Scout Account balance", response.body
  end

  test "home page lists the three closest upcoming events, but not past ones" do
    get root_path
    assert_response :success

    assert_select "a[href=?]", event_path(events(:pack_meeting)), text: "Pack Meeting"
    assert_select "a[href=?]", event_path(events(:campout)), text: "Fall Campout"
    assert_select "a[href=?]", event_path(events(:weekend_trip)), text: "Weekend Trip"
    assert_no_match "Trail Hike", response.body

    body = response.body
    assert_operator body.index("Pack Meeting"), :<, body.index("Fall Campout")
    assert_operator body.index("Fall Campout"), :<, body.index("Weekend Trip")

    assert_select "a[href=?]", events_path, text: "View all events"
  end

  test "home page digest shows each event's description excerpt and an open RSVP deadline" do
    events(:campout).update!(description: "**Weekend** campout. " + "Bring a sleeping bag. " * 20)
    get root_path

    assert_match "Weekend campout. Bring a sleeping bag.", response.body # markdown stripped
    assert_no_match "<strong>Weekend</strong>", response.body
    assert_match "...", response.body # long descriptions are cut short
    assert_match "RSVP by", response.body
  end

  test "home page says so when there are no upcoming or unscheduled events" do
    events(:unscheduled_campout).destroy!
    Event.upcoming.find_each { |event| event.update_columns(starts_at: 3.weeks.ago, ends_at: 3.weeks.ago + 1.hour) }
    get root_path
    assert_match "No upcoming events.", response.body
  end

  # --- admin ---

  test "admin index shows New event, Edit and Delete" do
    sign_in_as "adminfamily"
    get events_path

    assert_select "a", text: "New event", count: 1
    assert_select "a[href=?]", edit_event_path(events(:pack_meeting)), text: "Edit"
    assert_select "form[action=?] button", event_path(events(:pack_meeting)), text: "Delete"
  end

  test "a new event isn't ready for RSVPs unless the admin checks the box" do
    sign_in_as "adminfamily"
    get new_event_path
    assert_select "input[type=checkbox][name=?]", "event[rsvp_ready]"
    assert_select "input[type=checkbox][name=?][checked]", "event[rsvp_ready]", count: 0

    post events_path, params: valid_event_params
    assert_not Event.find_by!(title: "Cookout").rsvp_ready?

    post events_path, params: valid_event_params(title: "Hike", rsvp_ready: "1")
    assert Event.find_by!(title: "Hike").rsvp_ready?
  end

  test "admin sets an event's packing list and an adult contact" do
    sign_in_as "adminfamily"
    get edit_event_path(events(:campout))
    assert_select "input[type=url][name=?]", "event[packing_list_url]"
    assert_select "select[name=?] option", "event[contact_id]", text: "Sam Smith (The Example Family)"
    assert_select "select[name=?] option", "event[contact_id]", text: /Lily Smith/, count: 0

    patch event_path(events(:campout)), params: { event: { packing_list_url: "https://example.com/packing", contact_id: people(:smith_dad).id } }
    assert_redirected_to event_path(events(:campout))
    assert_equal people(:smith_dad), events(:campout).reload.contact
    assert_equal "https://example.com/packing", events(:campout).packing_list_url
  end

  test "admin can't make a youth the contact or save a bad packing list link" do
    sign_in_as "adminfamily"
    patch event_path(events(:campout)), params: { event: { packing_list_url: "not a link", contact_id: people(:smith_lion).id } }
    assert_response :unprocessable_content
    assert_match "must be an adult", response.body
    assert_match "must be a web address", response.body
    assert_nil events(:campout).reload.contact
  end

  test "admin sets an event's location and Google Maps link, shown on its page" do
    sign_in_as "adminfamily"
    get edit_event_path(events(:campout))
    assert_select "input[name=?]", "event[location]"
    assert_select "input[type=url][name=?]", "event[maps_link]"

    patch event_path(events(:campout)), params: { event: { location: "Zilker Park", maps_link: "https://maps.app.goo.gl/abc123" } }
    assert_redirected_to event_path(events(:campout))
    follow_redirect!
    assert_select "a[href=?][target=_blank]", "https://maps.app.goo.gl/abc123", text: "Zilker Park"

    events(:campout).reload.update!(maps_link: nil)
    get event_path(events(:campout))
    assert_match "Zilker Park", response.body
    assert_select "a[href=?]", "https://maps.app.goo.gl/abc123", count: 0
  end

  test "a map link that isn't Google Maps is rejected" do
    sign_in_as "adminfamily"
    patch event_path(events(:campout)), params: { event: { location: "Park", maps_link: "https://example.com/map" } }
    assert_response :unprocessable_content
    assert_match "must be a Google Maps link", response.body
    assert_nil events(:campout).reload.maps_link
  end

  test "guests see the contact's name only; signed-in families also see their email and phone" do
    events(:campout).update!(contact: people(:smith_dad), packing_list_url: "https://example.com/packing")

    get event_path(events(:campout))
    assert_match "Sam Smith", response.body
    assert_no_match "sam@example.com", response.body
    assert_no_match "555-1234", response.body
    assert_select "a[href=?][target=_blank]", "https://example.com/packing", text: "View packing list"

    sign_in_as "joneses"
    get event_path(events(:campout))
    assert_select "a[href=?]", "mailto:sam@example.com"
    assert_select "a[href=?]", "tel:+15125551234", text: "(512) 555-1234"
  end

  test "admin creates an event with times entered in Central Time" do
    sign_in_as "adminfamily"

    get new_event_path
    assert_response :success
    assert_select "input[type=datetime-local][name=?]", "event[starts_at]"
    assert_select "input[type=datetime-local][name=?]", "event[ends_at]"
    assert_select "input[type=datetime-local][name=?]", "event[rsvp_deadline_at]"

    travel_to Time.zone.local(2026, 9, 1) do
      assert_difference "Event.count", 1 do
        post events_path, params: valid_event_params(rsvp_deadline_at: "2026-10-02T12:00", rsvp_ready: "1")
      end
      event = Event.find_by!(title: "Cookout")
      assert_redirected_to event_path(event)

      assert_equal Time.utc(2026, 10, 3, 23, 0), event.starts_at.utc, "6 PM CDT is 23:00 UTC"
      assert_equal Time.utc(2026, 10, 2, 17, 0), event.rsvp_deadline_at.utc

      follow_redirect!
      assert_match "Sat, Oct 3, 6:00 PM to 7:30 PM CDT", response.body
      assert_match "RSVP by Fri, Oct 2, 12:00 PM CDT", response.body
    end
  end

  test "creating with invalid data re-renders the form" do
    sign_in_as "adminfamily"

    assert_no_difference "Event.count" do
      post events_path, params: valid_event_params(title: "", ends_at: "2026-10-03T17:00")
    end
    assert_response :unprocessable_entity
    assert_select "#error_explanation", /Title can't be blank/
    assert_select "#error_explanation", /Ends at must be after the start time/
  end

  test "admin edits an event and can set and clear the RSVP deadline" do
    sign_in_as "adminfamily"
    event = events(:pack_meeting)

    get edit_event_path(event)
    assert_response :success
    assert_select "input[name=?][value=?]", "event[title]", "Pack Meeting"

    patch event_path(event), params: { event: { title: "Pack Meeting!", rsvp_deadline_at: "2026-10-01T09:00" } }
    assert_redirected_to event_path(event)
    event.reload
    assert_equal "Pack Meeting!", event.title
    assert_equal Time.utc(2026, 10, 1, 14, 0), event.rsvp_deadline_at.utc

    patch event_path(event), params: { event: { rsvp_deadline_at: "" } }
    assert_nil event.reload.rsvp_deadline_at
    assert_equal event.ends_at, event.rsvp_closes_at
  end

  test "updating with invalid data re-renders the form and changes nothing" do
    sign_in_as "adminfamily"

    patch event_path(events(:pack_meeting)), params: { event: { title: "" } }
    assert_response :unprocessable_entity
    assert_select "#error_explanation"
    assert_equal "Pack Meeting", events(:pack_meeting).reload.title
  end

  test "admin deletes an event and its RSVPs" do
    sign_in_as "adminfamily"

    assert_difference({ "Event.count" => -1, "Rsvp.count" => -3 }) do # pack_meeting has 3 RSVPs
      delete event_path(events(:pack_meeting))
    end
    assert_redirected_to events_path
    assert_response :see_other
  end

  test "raw HTML in an event description is dropped" do
    events(:campout).update!(description: "<script>alert(1)</script>")
    sign_in_as "examplefamily"

    get event_path(events(:campout))
    assert_no_match "alert(1)", response.body
  end

  test "a multi-day event shows both full timestamps" do
    sign_in_as "examplefamily"
    get event_path(events(:campout))

    assert_match(/\w{3}, \w{3} \d+, 5:00 PM C[DS]T to \w{3}, \w{3} \d+, 11:00 AM C[DS]T/, response.body)
  end

  # --- event account ---

  test "the event page has no Event Account link for a non-admin" do
    transact from: :outside, to: events(:campout), dollars: 100, memo: "Sponsor gift"
    sign_in_as "examplefamily"

    get event_path(events(:campout))
    assert_response :success
    assert_select "a[href=?]", event_account_path(events(:campout)), count: 0
    assert_no_match "Sponsor gift", response.body
    assert_no_match "Statement", response.body
  end

  test "the event page links to the event's account instead of listing its transactions, for an admin" do
    transact from: :outside, to: events(:campout), dollars: 100, memo: "Sponsor gift"
    sign_in_as "adminfamily"

    get event_path(events(:campout))
    assert_response :success
    assert_select "a[href=?]", event_account_path(events(:campout)), text: "View Event Account"
    assert_select "span", text: /balance\s*\$100\.00/
    assert_select "table", count: 0
    assert_no_match "Sponsor gift", response.body
    assert_no_match "Statement", response.body
  end

  test "an admin can't delete an event that has account activity" do
    transact from: :outside, to: events(:campout), dollars: 5
    sign_in_as "adminfamily"

    assert_no_difference [ "Event.count", "Rsvp.count" ] do
      delete event_path(events(:campout))
    end
    assert_redirected_to event_path(events(:campout))
    follow_redirect!
    assert_match "Fall Campout has Event Account activity and can&#39;t be deleted", response.body
  end

  test "event descriptions render as markdown" do
    events(:pack_meeting).update!(description: "Bring **snacks**.")
    get event_path(events(:pack_meeting))
    assert_select ".prose strong", "snacks"
  end

  test "the event form uses the markdown editor" do
    sign_in_as "adminfamily"
    get edit_event_path(events(:pack_meeting))
    assert_select "textarea[data-controller=markdown-editor][data-markdown-editor-upload-url-value=?]", event_uploads_path
  end

  test "past events from earlier program years are grouped by year in collapsed sections" do
    travel_to Time.zone.local(2026, 12, 14, 12)
    create_past = lambda do |title, starts_at|
      Event.create!(title: title, starts_at: starts_at, ends_at: starts_at + 3.hours, program_year: program_year_for(starts_at))
    end
    events(:past_hike).update!(starts_at: Time.zone.local(2026, 8, 1, 9), ends_at: Time.zone.local(2026, 8, 1, 12),
                               program_year: program_year_for(Time.zone.local(2026, 8, 1)))
    july = create_past.call("July Derby", Time.zone.local(2026, 7, 31, 9))
    august = create_past.call("August Hike", Time.zone.local(2025, 8, 1, 9))
    old = create_past.call("Old Campout", Time.zone.local(2024, 5, 3, 17))
    sign_in_as "examplefamily"

    get events_path
    past = response.body.split("<details class=\"program-year").first.split(">Past<").last
    assert_includes past, "Trail Hike", "August 1 starts this program year, so it stays in Past"
    assert_not_includes past, "July Derby"

    assert_select "details.program-year:not([open])", 2
    assert_select "details#program_year_2025-2026 summary", "2025-2026 (2 events)"
    assert_select "details#program_year_2025-2026 a[href=?]", event_path(july)
    assert_select "details#program_year_2025-2026 a[href=?]", event_path(august)
    assert_select "details#program_year_2023-2024 a[href=?]", event_path(old)
    summaries = css_select("details.program-year summary").map(&:text)
    assert_equal [ "2025-2026 (2 events)", "2023-2024 (1 event)" ], summaries, "newest program year first"
  end

  test "event forms offer this year and next without creating them, and saving creates the one chosen" do
    this_year = ProgramYear.start_year_for(Time.current)
    ProgramYear.where(start_year: this_year + 1).destroy_all
    sign_in_as "adminfamily"

    assert_no_difference "ProgramYear.count" do
      get new_event_path
      assert_select "option[value=?]", (this_year + 1).to_s
      get edit_event_path(events(:campout))
      assert_select "option[value=?]", (this_year + 1).to_s
    end

    starts = ProgramYear.new(start_year: this_year + 1).starts_at + 1.month
    assert_difference "ProgramYear.count", 1 do
      post events_path, params: valid_event_params(program_year_start_year: this_year + 1,
                                                   starts_at: starts.strftime("%Y-%m-%dT%H:%M"),
                                                   ends_at: (starts + 2.hours).strftime("%Y-%m-%dT%H:%M"))
    end
    assert_equal this_year + 1, Event.find_by!(title: "Cookout").program_year.start_year

    assert_no_difference [ "Event.count", "ProgramYear.count" ] do
      post events_path, params: valid_event_params(program_year_start_year: 1990)
      assert_response :unprocessable_entity
      assert_select "#error_explanation", /Program year must exist/
    end
  end

  test "the program year defaults to the current one, and the start time must fall within it" do
    sign_in_as "adminfamily"

    get new_event_path
    assert_select "select[name=?][required]", "event[program_year_start_year]" do
      assert_select "option[selected]", count: 1
      assert_select "option[selected][value=?]", ProgramYear.current.start_year.to_s, text: ProgramYear.current.name
    end

    assert_no_difference "Event.count" do
      post events_path, params: valid_event_params(program_year_id: "")
      assert_response :unprocessable_entity
      assert_select "#error_explanation", /Program year must exist/

      post events_path, params: valid_event_params(program_year_id: ProgramYear.find_or_create_by!(start_year: 2025).id)
      assert_response :unprocessable_entity
      assert_select "#error_explanation", /must fall within the 2025-2026 program year/
    end

    post events_path, params: valid_event_params
    event = Event.find_by!(title: "Cookout")
    follow_redirect!
    assert_match "2026-2027 program year", response.body
    assert_equal 2026, event.program_year.start_year
  end
end
