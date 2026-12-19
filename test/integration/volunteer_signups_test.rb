require "test_helper"

class VolunteerSignupsTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def assert_denied
    assert_redirected_to root_path
    follow_redirect!
    assert_match "not authorized", response.body
  end

  def volunteer(request, person, notes: nil)
    post event_volunteer_request_volunteer_signups_path(request.event, request), params: { volunteer_signup: { person_id: person.id, notes: notes } }
  end

  def signup_path(signup)
    event_volunteer_request_volunteer_signup_path(signup.volunteer_request.event, signup.volunteer_request, signup)
  end

  test "guests are sent to sign in" do
    assert_no_difference "VolunteerSignup.count" do
      volunteer volunteer_requests(:setup), people(:smith_lion)
    end
    assert_redirected_to new_family_session_path
  end

  test "the event page offers the family's own active adults who haven't signed up yet" do
    sign_in_as "examplefamily"

    get event_path(events(:weekend_trip))
    request = volunteer_requests(:setup)
    assert_select "##{ActionView::RecordIdentifier.dom_id(request)} select[name=?]", "volunteer_signup[person_id]" do
      assert_select "option", text: "Sam Smith"
      assert_select "option", text: "Lily Smith", count: 0
      assert_select "option", text: "Ben Jones", count: 0
    end
    assert_select "##{ActionView::RecordIdentifier.dom_id(volunteer_requests(:snacks))} option", text: "Sam Smith", count: 0
  end

  test "a family volunteers its own person, with a note" do
    sign_in_as "examplefamily"

    assert_difference "VolunteerSignup.count", 1 do
      volunteer volunteer_requests(:setup), people(:smith_dad), notes: "Can help until noon"
    end
    assert_redirected_to event_path(events(:weekend_trip))
    follow_redirect!
    assert_match "Sam Smith is signed up for Set up campsite.", response.body
    assert_match "Can help until noon", response.body
    assert_equal "Can help until noon", VolunteerSignup.find_by!(person: people(:smith_dad), volunteer_request: volunteer_requests(:setup)).notes
  end

  test "a family can't volunteer its youth" do
    sign_in_as "examplefamily"

    assert_no_difference "VolunteerSignup.count" do
      volunteer volunteer_requests(:setup), people(:smith_lion)
    end
    follow_redirect!
    assert_match "Lily Smith: Only adults can volunteer.", response.body
  end

  test "a family can't volunteer another family's person" do
    sign_in_as "examplefamily"

    assert_no_difference "VolunteerSignup.count" do
      volunteer volunteer_requests(:setup), people(:garcia_mom)
    end
    assert_denied
  end

  test "a full request or a repeat sign-up is turned away with a reason" do
    VolunteerSignup.create!(volunteer_request: volunteer_requests(:snacks), person: people(:jones_dad))
    pat = families(:one).people.create!(first_name: "Pat", last_name: "Smith", den: :adult)
    sign_in_as "examplefamily"

    get event_path(events(:weekend_trip))
    assert_select "##{ActionView::RecordIdentifier.dom_id(volunteer_requests(:snacks))} span", text: "Full"
    assert_select "##{ActionView::RecordIdentifier.dom_id(volunteer_requests(:snacks))} select", count: 0

    assert_no_difference "VolunteerSignup.count" do
      volunteer volunteer_requests(:snacks), pat
      follow_redirect!
      assert_match "Bring snacks is already full", response.body

      volunteer volunteer_requests(:snacks), people(:smith_dad)
      follow_redirect!
      assert_match "already signed up", response.body
    end
  end

  test "a family edits the note on its own sign-up, but not another family's" do
    sign_in_as "examplefamily"

    patch signup_path(volunteer_signups(:smith_dad_snacks)), params: { volunteer_signup: { notes: "Just fruit" } }
    assert_redirected_to event_path(events(:weekend_trip))
    assert_equal "Just fruit", volunteer_signups(:smith_dad_snacks).reload.notes

    patch signup_path(volunteer_signups(:jones_dad_setup)), params: { volunteer_signup: { notes: "Hijacked" } }
    assert_denied
    assert_nil volunteer_signups(:jones_dad_setup).reload.notes
  end

  test "a family withdraws its own person, but not another family's" do
    sign_in_as "examplefamily"

    assert_difference "VolunteerSignup.count", -1 do
      delete signup_path(volunteer_signups(:smith_dad_snacks))
    end
    assert_response :see_other
    follow_redirect!
    assert_match "Sam Smith is no longer signed up for Bring snacks.", response.body

    assert_no_difference "VolunteerSignup.count" do
      delete signup_path(volunteer_signups(:jones_dad_setup))
    end
    assert_denied
  end

  test "sign-ups close for families when the event ends" do
    sign_in_as "examplefamily"

    travel_to events(:weekend_trip).ends_at + 1.minute do
      get event_path(events(:weekend_trip))
      assert_match "volunteer sign-ups are closed", response.body
      assert_select "input[type=submit][value=?]", "Volunteer", count: 0
      assert_select "button", text: "Withdraw", count: 0

      assert_no_difference "VolunteerSignup.count" do
        volunteer volunteer_requests(:setup), people(:smith_dad)
        delete signup_path(volunteer_signups(:smith_dad_snacks))
      end
      patch signup_path(volunteer_signups(:smith_dad_snacks)), params: { volunteer_signup: { notes: "Late" } }
      assert_redirected_to event_path(events(:weekend_trip))
      follow_redirect!
      assert_match "volunteer sign-ups are closed", response.body
    end
  end

  test "admins sign up and remove anyone, even after the event" do
    sign_in_as "adminfamily"

    travel_to events(:weekend_trip).ends_at + 1.minute do
      assert_difference "VolunteerSignup.count", 1 do
        volunteer volunteer_requests(:setup), people(:garcia_mom)
      end
      assert_difference "VolunteerSignup.count", -1 do
        delete signup_path(volunteer_signups(:smith_dad_snacks))
      end
    end
  end

  test "a sign-up is only reachable through its own request" do
    sign_in_as "adminfamily"

    delete event_volunteer_request_volunteer_signup_path(events(:weekend_trip), volunteer_requests(:setup), volunteer_signups(:smith_dad_snacks))
    assert_response :not_found
    assert VolunteerSignup.exists?(volunteer_signups(:smith_dad_snacks).id)
  end
end
