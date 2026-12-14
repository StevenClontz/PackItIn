require "test_helper"

class VolunteerRequestsTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def assert_denied
    assert_redirected_to root_path
    follow_redirect!
    assert_match "not authorized", response.body
  end

  def request_params(**overrides)
    { volunteer_request: { name: "Cook breakfast", slots: "3", description: "Pancakes for everyone" }.merge(overrides) }
  end

  # --- guests ---

  test "guests see requests and counts, but not who volunteered, and can't change anything" do
    get event_path(events(:weekend_trip))
    assert_response :success
    assert_select "h3", "Volunteers needed"
    assert_select "li", text: /Bring snacks\s*- 1 of 2 spots filled/
    assert_select "li", text: /Set up campsite\s*- 1 volunteer so far/
    assert_no_match "Sam Smith", response.body
    assert_select "input[type=submit][value=?]", "Volunteer", count: 0

    event = events(:weekend_trip)
    [ new_event_volunteer_request_path(event), edit_event_volunteer_request_path(event, volunteer_requests(:snacks)) ].each do |path|
      get path
      assert_redirected_to new_family_session_path, "GET #{path}"
    end
    assert_no_difference "VolunteerRequest.count" do
      post event_volunteer_requests_path(event), params: request_params
      delete event_volunteer_request_path(event, volunteer_requests(:snacks))
    end
  end

  # --- families ---

  test "families see requests, volunteers and notes, with no admin controls" do
    sign_in_as "examplefamily"

    get event_path(events(:weekend_trip))
    assert_select "li", text: /Bring snacks\s*- 1 of 2 spots filled\s*Enough for the whole pack on Saturday\./
    assert_match "Sam Smith", response.body
    assert_match "Bringing fruit and granola bars.", response.body
    assert_select "a", text: "Add volunteer request", count: 0
    assert_select "a[href=?]", edit_event_volunteer_request_path(events(:weekend_trip), volunteer_requests(:snacks)), count: 0
  end

  test "an event without requests shows families no volunteer section" do
    sign_in_as "examplefamily"
    get event_path(events(:campout))
    assert_select "h3", text: "Volunteers needed", count: 0
  end

  test "families can't add, edit or delete requests" do
    sign_in_as "examplefamily"
    event = events(:weekend_trip)

    get new_event_volunteer_request_path(event)
    assert_denied
    get edit_event_volunteer_request_path(event, volunteer_requests(:snacks))
    assert_denied

    assert_no_difference "VolunteerRequest.count" do
      post event_volunteer_requests_path(event), params: request_params
      assert_denied
      delete event_volunteer_request_path(event, volunteer_requests(:snacks))
      assert_denied
    end
    patch event_volunteer_request_path(event, volunteer_requests(:snacks)), params: request_params(name: "Hijacked")
    assert_denied
    assert_equal "Bring snacks", volunteer_requests(:snacks).reload.name
  end

  # --- admin ---

  test "admin sees request controls, and Add volunteer request even when an event has none" do
    sign_in_as "adminfamily"

    get event_path(events(:weekend_trip))
    assert_select "a[href=?]", edit_event_volunteer_request_path(events(:weekend_trip), volunteer_requests(:snacks)), text: "Edit"
    assert_select "form[action=?] button", event_volunteer_request_path(events(:weekend_trip), volunteer_requests(:snacks)), text: "Delete"
    assert_match "The Example Family", response.body

    get event_path(events(:campout))
    assert_select "h3", "Volunteers needed"
    assert_match "No volunteer requests yet", response.body
    assert_select "a[href=?]", new_event_volunteer_request_path(events(:campout)), text: "Add volunteer request"
  end

  test "admin adds limited and unlimited requests" do
    sign_in_as "adminfamily"

    get new_event_volunteer_request_path(events(:campout))
    assert_response :success
    assert_select "input[name=?]", "volunteer_request[slots]"

    assert_difference "VolunteerRequest.count", 2 do
      post event_volunteer_requests_path(events(:campout)), params: request_params
      assert_redirected_to event_path(events(:campout))
      post event_volunteer_requests_path(events(:campout)), params: request_params(name: "Clean up", slots: "")
    end
    assert_equal 3, events(:campout).volunteer_requests.find_by!(name: "Cook breakfast").slots
    assert events(:campout).volunteer_requests.find_by!(name: "Clean up").unlimited?
    follow_redirect!
    assert_match "Volunteer request added.", response.body
  end

  test "adding an invalid request re-renders the form" do
    sign_in_as "adminfamily"

    assert_no_difference "VolunteerRequest.count" do
      post event_volunteer_requests_path(events(:weekend_trip)), params: request_params(name: "")
      assert_response :unprocessable_entity
      assert_select "#error_explanation", /Name can't be blank/

      post event_volunteer_requests_path(events(:weekend_trip)), params: request_params(name: "bring snacks")
      assert_response :unprocessable_entity

      post event_volunteer_requests_path(events(:weekend_trip)), params: request_params(slots: "0")
      assert_response :unprocessable_entity
    end
  end

  test "admin edits a request, but can't shrink it below its volunteers" do
    sign_in_as "adminfamily"
    event = events(:weekend_trip)

    get edit_event_volunteer_request_path(event, volunteer_requests(:snacks))
    assert_response :success
    assert_select "input[name=?][value=?]", "volunteer_request[name]", "Bring snacks"

    patch event_volunteer_request_path(event, volunteer_requests(:snacks)), params: request_params(name: "Bring lunch", slots: "5")
    assert_redirected_to event_path(event)
    assert_equal [ "Bring lunch", 5 ], volunteer_requests(:snacks).reload.values_at(:name, :slots)

    VolunteerSignup.create!(volunteer_request: volunteer_requests(:snacks), person: people(:jones_dad))
    patch event_volunteer_request_path(event, volunteer_requests(:snacks)), params: request_params(slots: "1")
    assert_response :unprocessable_entity
    assert_select "#error_explanation", /already signed up/
  end

  test "a request is only reachable through its own event" do
    sign_in_as "adminfamily"

    get edit_event_volunteer_request_path(events(:campout), volunteer_requests(:snacks))
    assert_response :not_found
    delete event_volunteer_request_path(events(:campout), volunteer_requests(:snacks))
    assert_response :not_found
    assert VolunteerRequest.exists?(volunteer_requests(:snacks).id)
  end

  test "admin deletes a request along with its sign-ups" do
    sign_in_as "adminfamily"

    assert_difference [ "VolunteerRequest.count", "VolunteerSignup.count" ], -1 do
      delete event_volunteer_request_path(events(:weekend_trip), volunteer_requests(:snacks))
    end
    assert_response :see_other
    follow_redirect!
    assert_match "Volunteer request deleted. 1 volunteer removed.", response.body
  end
end
