require "test_helper"

class AdultsOnlyEventsTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def meeting
    events(:campout)
  end

  setup { meeting.update!(adults_only: true) }

  test "the event page, events list and home page mark the event adults only" do
    get event_path(meeting)
    assert_select "h2 .adults-only", "Pack adults only"
    get events_path
    assert_select "li", text: /Fall Campout\s*Pack adults only/
    get root_path
    assert_select "li", text: /Fall Campout\s*Pack adults only/
    assert_select "li", text: /Pack Meeting\s*Pack adults only/, count: 0
  end

  test "families only see their adults on the RSVP form" do
    sign_in_as "examplefamily"

    get event_path(meeting)
    assert_match "This event is for pack adults only.", response.body
    assert_select "input[name=?]", "rsvps[#{people(:smith_dad).id}][status]", minimum: 1
    assert_select "input[name=?]", "rsvps[#{people(:smith_lion).id}][status]", count: 0
  end

  test "a youth RSVP is rejected, with the adult's left unsaved too" do
    sign_in_as "examplefamily"

    assert_no_difference "Rsvp.count" do
      patch event_rsvp_path(meeting), params: { rsvps: { people(:smith_dad).id => { status: "attending" }, people(:smith_lion).id => { status: "attending" } } }
    end
    follow_redirect!
    assert_match "Lily Smith: Fall Campout is for pack adults only.", response.body

    patch event_rsvp_path(meeting), params: { rsvps: { people(:smith_dad).id => { status: "attending" } } }
    assert_equal "attending", Rsvp.find_by!(event: meeting, person: people(:smith_dad)).status
  end

  test "admins create and edit adults-only events" do
    sign_in_as "adminfamily"

    get edit_event_path(events(:pack_meeting))
    assert_select "input[type=checkbox][name=?]", "event[adults_only]"
    patch event_path(events(:pack_meeting)), params: { event: { adults_only: "1" } }
    assert events(:pack_meeting).reload.adults_only?
  end

  test "making an event adults only removes its youth RSVPs and volunteer sign-ups" do
    trip = events(:weekend_trip)
    youth_rsvp_id = rsvps(:jones_bear_weekend_trip).id
    # A youth sign-up from before only adults could volunteer.
    VolunteerSignup.new(volunteer_request: volunteer_requests(:setup), person: people(:smith_lion)).save!(validate: false)
    Rsvp.create!(event: trip, person: people(:smith_dad), status: "attending", rsvp_option: rsvp_options(:day_trip))

    assert_difference -> { trip.rsvps.count } => -1, -> { VolunteerSignup.count } => -1 do
      trip.update!(adults_only: true)
    end
    assert_not Rsvp.exists?(youth_rsvp_id)
    assert trip.rsvps.exists?(person: people(:smith_dad))
    assert VolunteerSignup.exists?(volunteer_signups(:smith_dad_snacks).id)
  end

  test "only adults are offered, or accepted, as volunteers" do
    events(:weekend_trip).update!(adults_only: true)
    sign_in_as "examplefamily"

    get event_path(events(:weekend_trip))
    assert_select "##{ActionView::RecordIdentifier.dom_id(volunteer_requests(:setup))} option", text: "Lily Smith", count: 0
    assert_select "##{ActionView::RecordIdentifier.dom_id(volunteer_requests(:setup))} option", text: "Sam Smith"

    assert_no_difference "VolunteerSignup.count" do
      post event_volunteer_request_volunteer_signups_path(events(:weekend_trip), volunteer_requests(:setup)), params: { volunteer_signup: { person_id: people(:smith_lion).id } }
    end
    follow_redirect!
    assert_match "Only adults can volunteer", response.body
  end

  test "youth don't count toward payment blockers on adults-only events" do
    family = families(:one)
    Rsvp.create!(event: meeting, person: people(:smith_dad), status: "attending")
    assert_empty EventPayment.new(event: meeting, family: family).blockers
  end
end
