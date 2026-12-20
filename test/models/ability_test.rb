require "test_helper"

class AbilityTest < ActiveSupport::TestCase
  test "guests have no abilities" do
    ability = Ability.new(nil)
    assert ability.cannot?(:read, Family)
    assert ability.cannot?(:read, families(:one))
  end

  test "signed-in family can read only its own family" do
    ability = Ability.new(families(:one))
    assert ability.can?(:read, families(:one))
    assert ability.cannot?(:read, families(:two))
  end

  test "signed-in family can update only itself" do
    ability = Ability.new(families(:one))
    assert ability.can?(:update, families(:one))
    assert ability.cannot?(:update, families(:two))
  end

  test "non-admin family cannot destroy any family, even itself" do
    ability = Ability.new(families(:one))
    assert ability.cannot?(:destroy, families(:one))
    assert ability.cannot?(:destroy, families(:two))
    assert ability.cannot?(:destroy, Family)
  end

  test "non-admin family cannot create families" do
    ability = Ability.new(families(:one))
    assert ability.cannot?(:new, Family.new)
    assert ability.cannot?(:create, Family.new)
  end

  test "non-admin family cannot manage everything" do
    assert Ability.new(families(:one)).cannot?(:manage, :all)
  end

  test "admin family can manage everything" do
    ability = Ability.new(families(:admin))
    assert ability.can?(:manage, :all)
    assert ability.can?(:read, families(:one))
    assert ability.can?(:update, families(:one))
    assert ability.can?(:update, families(:two))
    assert ability.can?(:create, Family)
  end

  test "no family can be destroyed, not even by an admin" do
    ability = Ability.new(families(:admin))
    assert ability.cannot?(:destroy, families(:one))
    assert ability.cannot?(:destroy, families(:admin))
    assert ability.cannot?(:destroy, Family)
    assert ability.can?(:update, families(:admin))
    assert ability.can?(:read, families(:admin))
  end

  test "guests have no abilities on people" do
    ability = Ability.new(nil)
    assert ability.cannot?(:read, people(:smith_dad))
    assert ability.cannot?(:read, Person)
  end

  test "non-admin family can read only its own people" do
    ability = Ability.new(families(:one))
    assert ability.can?(:read, people(:smith_dad))
    assert ability.can?(:read, Person.new(family: families(:one)))
    assert ability.cannot?(:read, people(:jones_bear))
    assert ability.cannot?(:read, Person.new(family: families(:two)))
  end

  test "non-admin family cannot change any person, even its own" do
    ability = Ability.new(families(:one))
    %i[create new update destroy].each do |action|
      assert ability.cannot?(action, people(:smith_dad)), "own person: #{action}"
      assert ability.cannot?(action, people(:jones_bear)), "other person: #{action}"
      assert ability.cannot?(action, Person.new(family: families(:one))), "new own person: #{action}"
    end
  end

  test "admin family can manage every person" do
    ability = Ability.new(families(:admin))
    %i[read create update destroy].each do |action|
      assert ability.can?(action, people(:smith_dad)), action
      assert ability.can?(action, people(:jones_bear)), action
    end
    assert ability.can?(:create, Person.new(family: families(:two)))
  end

  test "guests can read events but have no other abilities on events or rsvps" do
    ability = Ability.new(nil)
    assert ability.can?(:read, events(:pack_meeting))
    assert ability.can?(:read, Event)
    %i[create new update destroy].each do |action|
      assert ability.cannot?(action, events(:pack_meeting)), action
    end
    assert ability.cannot?(:update, rsvps(:smith_dad_pack_meeting))
  end

  test "non-admin family can read events but not change them" do
    ability = Ability.new(families(:one))
    assert ability.can?(:read, events(:pack_meeting))
    assert ability.can?(:read, Event)
    %i[create new update destroy].each do |action|
      assert ability.cannot?(action, events(:pack_meeting)), action
      assert ability.cannot?(action, Event.new), "new: #{action}"
    end
  end

  test "non-admin family can RSVP only its own people, and only read its own RSVPs" do
    ability = Ability.new(families(:one))
    assert ability.can?(:read, rsvps(:smith_dad_pack_meeting))
    assert ability.can?(:update, rsvps(:smith_dad_pack_meeting))
    assert ability.can?(:create, Rsvp.new(event: events(:campout), person: people(:smith_lion)))
    assert ability.can?(:update, Rsvp.new(event: events(:campout), person: people(:smith_lion)))

    assert ability.cannot?(:read, rsvps(:jones_bear_pack_meeting))
    assert ability.cannot?(:update, rsvps(:jones_bear_pack_meeting))
    assert ability.cannot?(:create, Rsvp.new(event: events(:campout), person: people(:jones_bear)))
  end

  test "non-admin family cannot destroy an RSVP" do
    assert Ability.new(families(:one)).cannot?(:destroy, rsvps(:smith_dad_pack_meeting))
  end

  test "non-admin family cannot RSVP after the default deadline (the end time)" do
    ability = Ability.new(families(:one))
    rsvp = Rsvp.new(event: events(:pack_meeting), person: people(:smith_dad))

    travel_to events(:pack_meeting).ends_at - 1.minute do
      assert ability.can?(:update, rsvps(:smith_dad_pack_meeting))
    end
    travel_to events(:pack_meeting).ends_at + 1.minute do
      assert ability.cannot?(:update, rsvps(:smith_dad_pack_meeting))
      assert ability.cannot?(:create, rsvp)
    end
    assert ability.cannot?(:update, Rsvp.new(event: events(:past_hike), person: people(:smith_dad)))
  end

  test "non-admin family cannot RSVP after an explicit earlier deadline" do
    ability = Ability.new(families(:one))
    rsvp = Rsvp.new(event: events(:campout), person: people(:smith_dad)) # deadline is 2 weeks out, event 3 weeks out

    travel_to events(:campout).rsvp_deadline_at - 1.minute do
      assert ability.can?(:create, rsvp)
    end
    travel_to events(:campout).rsvp_deadline_at + 1.minute do
      assert events(:campout).starts_at.future?, "the event itself hasn't started"
      assert ability.cannot?(:create, rsvp)
    end
  end

  test "a family can't change its RSVPs for an event it has paid toward, but an admin can" do
    rsvp = Rsvp.new(event: events(:weekend_trip), person: people(:smith_dad))
    assert Ability.new(families(:one)).can?(:update, rsvp)

    transact from: families(:one), to: events(:weekend_trip), dollars: 10
    assert Ability.new(families(:one)).cannot?(:update, rsvp)
    assert Ability.new(families(:one)).cannot?(:create, rsvp)
    assert Ability.new(families(:two)).can?(:create, Rsvp.new(event: events(:weekend_trip), person: people(:jones_bear))), "only the family that paid"
    assert Ability.new(families(:admin)).can?(:update, rsvp)

    transact from: events(:weekend_trip), to: families(:one), dollars: 10
    assert Ability.new(families(:one)).can?(:update, rsvp), "unlocked by a full refund"
  end

  test "admin family can manage events and every RSVP, even after the deadline" do
    ability = Ability.new(families(:admin))
    assert ability.can?(:manage, Event)
    assert ability.can?(:create, Event.new)
    assert ability.can?(:destroy, events(:pack_meeting))
    assert ability.can?(:update, rsvps(:jones_bear_pack_meeting))
    assert ability.can?(:create, Rsvp.new(event: events(:past_hike), person: people(:jones_bear)))
  end

  test "guests have no abilities on funds, accounts or ledger transactions" do
    ability = Ability.new(nil)
    assert ability.cannot?(:read, funds(:general))
    assert ability.cannot?(:view_account, families(:one))
    assert ability.cannot?(:create, LedgerTransaction)
  end

  test "non-admin family can view only its own money account" do
    ability = Ability.new(families(:one))
    assert ability.can?(:view_account, families(:one))
    assert ability.cannot?(:view_account, families(:two))
    assert ability.cannot?(:view_account, families(:admin))
  end

  test "non-admin family cannot read or change any fund" do
    ability = Ability.new(families(:one))
    assert ability.cannot?(:read, funds(:general))
    assert ability.cannot?(:read, Fund)
    %i[create new update destroy].each do |action|
      assert ability.cannot?(action, funds(:general)), action
      assert ability.cannot?(action, Fund.new), "new: #{action}"
    end
  end

  test "non-admin family cannot record ledger transactions" do
    ability = Ability.new(families(:one))
    assert ability.cannot?(:create, LedgerTransaction)
    assert ability.cannot?(:new, LedgerTransaction)
  end

  test "admin family can manage funds, ledger transactions and every account" do
    ability = Ability.new(families(:admin))
    assert ability.can?(:manage, Fund)
    assert ability.can?(:create, LedgerTransaction)
    assert ability.can?(:view_account, families(:one))
    assert ability.can?(:view_account, families(:admin))
    assert ability.can?(:view_account, events(:weekend_trip))
  end

  test "non-admin family can read RSVP options but not change them" do
    ability = Ability.new(families(:one))
    assert ability.can?(:read, rsvp_options(:day_trip))
    %i[create new update destroy].each do |action|
      assert ability.cannot?(action, rsvp_options(:day_trip)), action
      assert ability.cannot?(action, RsvpOption.new(event: events(:weekend_trip))), "new: #{action}"
    end
  end

  test "guests can read RSVP options but not change them, and admins manage them" do
    assert Ability.new(nil).can?(:read, rsvp_options(:day_trip))
    assert Ability.new(nil).cannot?(:create, RsvpOption.new(event: events(:weekend_trip)))
    assert Ability.new(families(:admin)).can?(:manage, RsvpOption)
  end

  test "families can pay for events, guests can't" do
    assert Ability.new(families(:one)).can?(:pay, events(:weekend_trip))
    assert Ability.new(families(:admin)).can?(:pay, events(:weekend_trip))
    assert Ability.new(nil).cannot?(:pay, events(:weekend_trip))
  end

  test "any signed-in family can read an event, but not its account" do
    ability = Ability.new(families(:one))
    assert ability.can?(:read, events(:weekend_trip))
    assert ability.cannot?(:view_account, events(:weekend_trip))
  end

  test "everyone can read volunteer requests, but only admins change them" do
    [ nil, families(:one) ].each do |family|
      ability = Ability.new(family)
      assert ability.can?(:read, volunteer_requests(:snacks))
      %i[create update destroy].each do |action|
        assert ability.cannot?(action, VolunteerRequest.new(event: events(:weekend_trip))), "#{family&.username || 'guest'}: #{action}"
      end
    end
    assert Ability.new(families(:admin)).can?(:manage, VolunteerRequest)
  end

  test "non-admin family can volunteer only its own people, and change only their sign-ups" do
    ability = Ability.new(families(:one))
    assert ability.can?(:create, VolunteerSignup.new(volunteer_request: volunteer_requests(:setup), person: people(:smith_lion)))
    assert ability.can?(:update, volunteer_signups(:smith_dad_snacks))
    assert ability.can?(:destroy, volunteer_signups(:smith_dad_snacks))

    assert ability.cannot?(:create, VolunteerSignup.new(volunteer_request: volunteer_requests(:setup), person: people(:jones_bear)))
    assert ability.cannot?(:update, volunteer_signups(:jones_dad_setup))
    assert ability.cannot?(:destroy, volunteer_signups(:jones_dad_setup))
    assert Ability.new(nil).cannot?(:create, VolunteerSignup.new(volunteer_request: volunteer_requests(:setup), person: people(:smith_lion)))
  end

  test "non-admin family can't change volunteer sign-ups once the event ends, but admins can" do
    travel_to events(:weekend_trip).ends_at + 1.minute do
      ability = Ability.new(families(:one))
      assert ability.cannot?(:create, VolunteerSignup.new(volunteer_request: volunteer_requests(:setup), person: people(:smith_lion)))
      assert ability.cannot?(:update, volunteer_signups(:smith_dad_snacks))
      assert ability.cannot?(:destroy, volunteer_signups(:smith_dad_snacks))
      assert Ability.new(families(:admin)).can?(:destroy, volunteer_signups(:smith_dad_snacks))
    end
  end

  test "a family submits and reads its own receipts, and changes them only while pending" do
    ability = Ability.new(families(:one))
    own = create_receipt(families(:one))
    other = create_receipt(families(:two))

    assert ability.can?(:create, Receipt.new(family: families(:one)))
    assert ability.cannot?(:create, Receipt.new(family: families(:two)))
    %i[show file update destroy].each { |action| assert ability.can?(action, own), "own pending: #{action}" }
    %i[show file update destroy].each { |action| assert ability.cannot?(action, other), "other family's: #{action}" }
    assert ability.cannot?(:index, Receipt), "the receipts index is admins' review queue"
    %i[accept decline reimburse].each { |action| assert ability.cannot?(action, own), "own: #{action}" }

    own.accept(families(:admin))
    assert ability.can?(:show, own)
    assert ability.cannot?(:update, own)
    assert ability.cannot?(:destroy, own)
  end

  test "admins review every receipt and can edit one until it's reimbursed" do
    ability = Ability.new(families(:admin))
    receipt = create_receipt(families(:one))
    %i[read file update destroy accept decline reimburse].each { |action| assert ability.can?(action, receipt), action.to_s }

    receipt.accept(families(:admin))
    assert ability.can?(:update, receipt)
    assert ability.can?(:destroy, receipt)
    assert ability.can?(:reimburse, receipt)

    transact from: :outside, to: funds(:general), dollars: 100
    assert receipt.reimburse(admin: families(:admin), from: "fund:#{funds(:general).id}", method: "account")
    assert ability.cannot?(:update, receipt)
    assert ability.cannot?(:destroy, receipt)
  end
end
