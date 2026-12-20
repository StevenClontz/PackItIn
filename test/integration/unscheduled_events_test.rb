require "test_helper"

class UnscheduledEventsTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def event
    events(:unscheduled_campout)
  end

  test "admin creates an event without a date, and can't open its RSVPs until it has one" do
    sign_in_as "adminfamily"

    assert_difference "Event.count", 1 do
      post events_path, params: { event: { title: "Blue and Gold", starts_at: "", ends_at: "", program_year_id: ProgramYear.current.id } }
    end
    created = Event.find_by!(title: "Blue and Gold")
    assert_not created.scheduled?

    patch event_path(created), params: { event: { rsvp_ready: "1" } }
    assert_response :unprocessable_entity
    assert_select "#error_explanation", /RSVPs are open can't be checked until the event is scheduled|Rsvp ready can't be checked/
    assert_not created.reload.rsvp_ready?

    patch event_path(created), params: { event: { starts_at: "", ends_at: "2027-02-01T19:00" } }
    assert_response :unprocessable_entity
    assert_select "#error_explanation", /both be set, or both left blank/

    patch event_path(created), params: { event: { starts_at: "2027-02-01T18:00", ends_at: "2027-02-01T20:00", rsvp_ready: "1" } }
    assert_redirected_to event_path(created)
    assert created.reload.rsvp_open?
  end

  test "the home page lists unscheduled events after the upcoming ones, with a TBD date" do
    get root_path
    body = response.body
    assert_select ".date-tbd", "TBD"
    assert_no_match "RSVPs open once a date is set", body
    assert body.index("Pack Meeting") < body.index("Spring Campout"), "after the scheduled events"
  end

  test "the event page says the date is to be announced and has no RSVP form, even for admins" do
    %w[examplefamily adminfamily].each do |username|
      sign_in_as username
      get event_path(event)
      assert_response :success
      assert_match "Date to be announced", response.body
      assert_no_match "RSVPs open once this event is scheduled.", response.body
      assert_select "form[action=?]", event_rsvp_path(event), count: 0
      assert_select "h3", text: "All responses", count: 0
      delete destroy_family_session_path
    end
  end

  test "families see their people with a note to check back once a date is set" do
    sign_in_as "examplefamily"
    get event_path(event)
    assert_match "Check back once a date is set.", response.body
    assert_select "li", text: /Sam Smith.*No response/m
  end

  test "nobody can RSVP to an unscheduled event, not even an admin" do
    %w[examplefamily adminfamily].each do |username|
      sign_in_as username
      assert_no_difference "Rsvp.count" do
        patch event_rsvp_path(event), params: { rsvps: { people(:smith_dad).id => { status: "attending" } } }
      end
      assert_redirected_to event_path(event)
      follow_redirect!
      assert_match "This event isn&#39;t scheduled yet, so it can&#39;t take RSVPs.", response.body
      delete destroy_family_session_path
    end
  end

  test "families can volunteer for an unscheduled event" do
    request = event.volunteer_requests.create!(name: "Scout campsites")
    sign_in_as "examplefamily"

    assert_difference "VolunteerSignup.count", 1 do
      post event_volunteer_request_volunteer_signups_path(event, request), params: { volunteer_signup: { person_id: people(:smith_dad).id } }
    end
  end

  test "unscheduled events are left out of the calendar feed and reminders, but have an account" do
    get calendar_path
    assert_no_match "Spring Campout", response.body

    assert_no_enqueued_emails { EventNotifier.send_reminders }

    transact from: :outside, to: events(:unscheduled_campout), dollars: 5
    sign_in_as "adminfamily"
    get funds_path
    assert_select "li", text: /Spring Campout\s*Date to be announced/
  end
end
