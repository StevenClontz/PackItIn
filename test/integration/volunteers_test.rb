require "test_helper"

class VolunteersTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def section_for(event)
    "section##{ActionView::RecordIdentifier.dom_id(event)}"
  end

  test "guests see the events needing volunteers and a prompt to log in, but no forms" do
    get volunteer_path
    assert_response :success
    assert_select "h2", "Volunteers needed"
    assert_select "a[href=?]", new_family_session_path, text: "Log in"
    assert_select section_for(events(:weekend_trip)) do
      assert_select "a[href=?]", event_path(events(:weekend_trip)), text: "Weekend Trip"
      assert_select "li", text: /Bring snacks\s*- 1 of 2 spots filled/
      assert_select "form", count: 0
    end
    assert_no_match "Sam Smith", response.body, "volunteers' names stay private to signed-in families"
  end

  test "only events with an open spot are listed, soonest first, then unscheduled ones" do
    events(:pack_meeting).volunteer_requests.create!(name: "Greeters")
    events(:unscheduled_campout).volunteer_requests.create!(name: "Find a campsite")
    events(:past_hike).volunteer_requests.create!(name: "Trail sweep")
    VolunteerSignup.create!(volunteer_request: volunteer_requests(:snacks), person: people(:jones_dad)) # now full

    get volunteer_path
    titles = css_select("section h3 > a:first-child").map(&:text) # the title, not the badges after it
    assert_equal [ "Pack Meeting", "Spring Campout" ], titles
  end

  test "an empty page says so" do
    VolunteerSignup.create!(volunteer_request: volunteer_requests(:snacks), person: people(:jones_dad))
    get volunteer_path
    assert_match "No volunteers needed right now.", response.body
  end

  test "a family signs up from the page and comes back to it" do
    pat = families(:one).people.create!(first_name: "Pat", last_name: "Smith", den: :adult)
    sign_in_as "examplefamily"

    get volunteer_path
    assert_select section_for(events(:weekend_trip)) do
      assert_select "input[type=hidden][name=return_to][value=volunteers]"
      assert_select "option", text: "Pat Smith"
      assert_select "option", text: "Lily Smith", count: 0
    end

    post event_volunteer_request_volunteer_signups_path(events(:weekend_trip), volunteer_requests(:snacks)),
         params: { return_to: "volunteers", volunteer_signup: { person_id: pat.id } }
    assert_redirected_to volunteer_path
    follow_redirect!
    assert_match "Pat Smith is signed up for Bring snacks.", response.body
    assert_match "No volunteers needed right now.", response.body, "the last spot is taken"
  end

  test "withdrawing and notes can come back to the page too, and other return values are ignored" do
    sign_in_as "examplefamily"
    signup = volunteer_signups(:smith_dad_snacks)
    path = event_volunteer_request_volunteer_signup_path(events(:weekend_trip), volunteer_requests(:snacks), signup)

    patch path, params: { return_to: "https://evil.example.com", volunteer_signup: { notes: "Apples" } }
    assert_redirected_to event_path(events(:weekend_trip))

    delete path, params: { return_to: "volunteers" }
    assert_redirected_to volunteer_path
  end

  test "pack-adults-only events offer only adults" do
    events(:weekend_trip).update!(adults_only: true)
    sign_in_as "examplefamily"

    get volunteer_path
    assert_select section_for(events(:weekend_trip)) do
      assert_select "option", text: "Lily Smith", count: 0
      assert_select ".adults-only", "Pack adults only"
    end
  end

  test "admins don't get the add-request link on this page" do
    sign_in_as "adminfamily"
    get volunteer_path
    assert_select "a", text: "Add volunteer request", count: 0
  end

  test "the menu links to the page with a badge counting events in the next month that need help" do
    get root_path
    assert_select "a[href=?]", volunteer_path, text: /Volunteer/, minimum: 1
    assert_select ".volunteer-badge", count: 0, message: "the only event needing help is five weeks out"

    events(:pack_meeting).volunteer_requests.create!(name: "Greeters", slots: 1)
    events(:campout).volunteer_requests.create!(name: "Cook")
    get root_path
    assert_select ".volunteer-badge", count: 2 # desktop and mobile menus
    assert_select ".volunteer-badge [aria-hidden]", "2"
    assert_select ".volunteer-badge .sr-only", "2 events need volunteers in the next month"

    sign_in_as "examplefamily"
    post event_volunteer_request_volunteer_signups_path(events(:pack_meeting), events(:pack_meeting).volunteer_requests.first),
         params: { volunteer_signup: { person_id: people(:smith_dad).id } }
    get root_path
    assert_select ".volunteer-badge .sr-only", "1 event needs volunteers in the next month"
  end

  test "a dismissable modal lists the nearest volunteer needs to signed-in families when the badge is showing" do
    sign_in_as "examplefamily"
    get root_path
    assert_select "dialog#volunteer-needs-modal", count: 0, message: "the only event needing help is five weeks out"

    events(:pack_meeting).volunteer_requests.create!(name: "Greeters", slots: 2)
    events(:campout).volunteer_requests.create!(name: "Cook")
    get root_path
    assert_select "dialog#volunteer-needs-modal[data-controller=volunteer-modal]" do |dialog|
      assert_equal [ events(:pack_meeting), events(:campout) ].sort_by(&:starts_at).map(&:id).join("-"),
                   dialog.first["data-volunteer-modal-key-value"]
      assert_select "a[href=?][data-action='volunteer-modal#remember']", event_path(events(:pack_meeting)),
                    text: events(:pack_meeting).title
      assert_select "a[href=?]", event_path(events(:campout)), text: events(:campout).title
      assert_select "li", text: /Greeters/
      assert_select "a[href=?]", volunteer_path, text: "See all volunteer needs"
    end

    get volunteer_path
    assert_select "dialog#volunteer-needs-modal", count: 0, message: "not on the full list itself"

    delete destroy_family_session_path
    get root_path
    assert_select ".volunteer-badge", count: 2
    assert_select "dialog#volunteer-needs-modal", count: 0, message: "not for guests"
  end

  test "the modal shows at most three events and links to all of them" do
    base = events(:pack_meeting)
    4.times do |i|
      base.dup.tap { |e| e.update!(title: "Soon #{i}", starts_at: (i + 1).days.from_now, ends_at: (i + 1).days.from_now + 1.hour) }
          .volunteer_requests.create!(name: "Help")
    end
    sign_in_as "examplefamily"
    get root_path
    assert_select "dialog#volunteer-needs-modal" do
      assert_select "a[href^='/events/']", count: 3
      assert_select "a[href=?]", volunteer_path, text: "See all 4"
    end
  end
end
