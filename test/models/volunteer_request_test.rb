require "test_helper"

class VolunteerRequestTest < ActiveSupport::TestCase
  test "valid with an event and a name; slots and description are optional" do
    assert VolunteerRequest.new(event: events(:campout), name: "Cook breakfast").valid?
    assert VolunteerRequest.new(event: events(:campout), name: "Cook breakfast", slots: 3, description: "Pancakes").valid?
  end

  test "requires a name and an event" do
    request = VolunteerRequest.new(event: events(:campout), name: "")
    assert_not request.valid?
    assert_includes request.errors[:name], "can't be blank"
    assert_not VolunteerRequest.new(name: "Cook breakfast").valid?
  end

  test "name is unique within an event, ignoring case" do
    assert_not VolunteerRequest.new(event: events(:weekend_trip), name: "BRING SNACKS").valid?
    assert VolunteerRequest.new(event: events(:campout), name: "Bring snacks").valid?
  end

  test "slots must be a positive whole number when given" do
    [ 0, -1, 1.5 ].each do |slots|
      assert_not VolunteerRequest.new(event: events(:campout), name: "Cook", slots: slots).valid?, "slots: #{slots}"
    end
  end

  test "unlimited when slots is blank" do
    request = volunteer_requests(:setup)
    assert request.unlimited?
    assert_nil request.remaining_slots
    assert_not request.full?
    assert_equal "1 volunteer so far", request.slots_summary
  end

  test "limited requests count down to full" do
    request = volunteer_requests(:snacks)
    assert_not request.unlimited?
    assert_equal 1, request.remaining_slots
    assert_equal "1 of 2 spots filled", request.slots_summary

    request.volunteer_signups.create!(person: people(:jones_dad))
    request.reload
    assert request.full?
    assert_equal 0, request.remaining_slots
  end

  test "slots can't drop below the people already signed up" do
    request = volunteer_requests(:snacks)
    request.volunteer_signups.create!(person: people(:jones_dad))

    request.slots = 1
    assert_not request.valid?
    assert_match "can't be fewer than the 2 people already signed up", request.errors[:slots].first

    request.slots = nil
    assert request.valid?, "switching to unlimited is always fine"
  end

  test "deleting a request removes its sign-ups" do
    assert_difference "VolunteerSignup.count", -1 do
      volunteer_requests(:snacks).destroy
    end
  end
end
