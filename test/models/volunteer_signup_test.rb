require "test_helper"

class VolunteerSignupTest < ActiveSupport::TestCase
  test "valid with a request and a person; notes are optional" do
    assert VolunteerSignup.new(volunteer_request: volunteer_requests(:setup), person: people(:smith_dad)).valid?
    assert VolunteerSignup.new(volunteer_request: volunteer_requests(:setup), person: people(:smith_dad), notes: "After lunch").valid?
  end

  test "only adults can volunteer" do
    signup = VolunteerSignup.new(volunteer_request: volunteer_requests(:setup), person: people(:smith_lion))
    assert_not signup.valid?
    assert_includes signup.errors[:base], "Only adults can volunteer"
  end

  test "a person can sign up for a request only once" do
    signup = VolunteerSignup.new(volunteer_request: volunteer_requests(:snacks), person: people(:smith_dad))
    assert_not signup.valid?
    assert_includes signup.errors[:person_id], "is already signed up for this"
  end

  test "a full request takes no more sign-ups" do
    VolunteerSignup.create!(volunteer_request: volunteer_requests(:snacks), person: people(:jones_dad))
    signup = VolunteerSignup.new(volunteer_request: volunteer_requests(:snacks), person: people(:garcia_mom))
    assert_not signup.valid?
    assert_includes signup.errors[:base], "Bring snacks is already full"
  end

  test "an existing sign-up on a full request can still change its notes" do
    VolunteerSignup.create!(volunteer_request: volunteer_requests(:snacks), person: people(:jones_dad))
    assert volunteer_signups(:smith_dad_snacks).update(notes: "Just fruit")
  end

  test "inactive people can't sign up" do
    people(:smith_dad).update!(active: false)
    signup = VolunteerSignup.new(volunteer_request: volunteer_requests(:setup), person: people(:smith_dad))
    assert_not signup.valid?
    assert_includes signup.errors[:person], "isn't active"
  end

  test "blank notes are stored as nil and notes are trimmed" do
    signup = VolunteerSignup.create!(volunteer_request: volunteer_requests(:setup), person: people(:smith_dad), notes: "  ")
    assert_nil signup.notes
    signup.update!(notes: "  Bringing a table ")
    assert_equal "Bringing a table", signup.notes
  end

  test "deleting a person removes their sign-ups" do
    assert_difference "VolunteerSignup.count", -1 do
      people(:jones_dad).destroy
    end
  end
end
