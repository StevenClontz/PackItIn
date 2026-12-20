require "test_helper"

class EventNotifierTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  setup do
    ActionMailer::Base.deliveries.clear
    people(:jones_dad).update!(email: "tom@example.com")
  end

  def recipients
    perform_enqueued_jobs
    ActionMailer::Base.deliveries.flat_map(&:to).sort
  end

  test "announcements go to every notifiable adult and record when they went" do
    people(:garcia_mom).update!(email: "carlos@example.com", email_opt_out: true)
    people(:smith_lion).update!(email: "lily@example.com")

    assert_equal 2, EventNotifier.announce(events(:campout), note: "Bring s'mores")
    assert_equal %w[sam@example.com tom@example.com], recipients
    assert_not_nil events(:campout).reload.announced_at

    mail = ActionMailer::Base.deliveries.first
    assert_match "Bring s'mores", mail.html_part.body.to_s
    assert_match %r{/unsubscribe/}, mail["List-Unsubscribe"].to_s
  end

  test "RSVP reminders go out once, shortly before RSVPs close, to families still missing answers" do
    event = events(:campout)
    # Smiths: no answers. Joneses: everyone answered.
    Rsvp.create!(event:, person: people(:jones_dad), status: :not_attending)
    Rsvp.create!(event:, person: people(:jones_bear), status: :attending)

    EventNotifier.send_reminders(now: event.rsvp_closes_at - 3.days)
    assert_empty recipients, "too early"

    EventNotifier.send_reminders(now: event.rsvp_closes_at - 1.day)
    assert_equal %w[sam@example.com], recipients
    assert_match "Lily Smith (no response)", ActionMailer::Base.deliveries.last.text_part.body.to_s

    ActionMailer::Base.deliveries.clear
    EventNotifier.send_reminders(now: event.rsvp_closes_at - 2.hours)
    assert_empty recipients, "sent only once"
  end

  test "no RSVP reminders for an event that isn't ready for RSVPs" do
    event = events(:campout)
    event.update!(rsvp_ready: false)
    EventNotifier.send_reminders(now: event.rsvp_closes_at - 1.day)
    assert_empty recipients
    assert_nil event.reload.rsvp_reminder_sent_at
  end

  test "announcements include the contact and packing list, and say when RSVPs aren't open yet" do
    event = events(:campout)
    event.update!(rsvp_ready: false, contact: people(:smith_dad), packing_list_url: "https://example.com/packing",
                  location: "Zilker Park", maps_link: "https://maps.app.goo.gl/abc123")
    EventNotifier.announce(event)
    perform_enqueued_jobs

    mail = ActionMailer::Base.deliveries.first
    [ mail.html_part.body.to_s, mail.text_part.body.to_s ].each do |body|
      assert_match "RSVPs will open soon", body
      assert_no_match "Please RSVP by", body
      assert_match "Sam Smith", body
      assert_match "sam@example.com", body
      assert_match "(512) 555-1234", body
      assert_match "https://example.com/packing", body
      assert_match "Zilker Park", body
      assert_match "https://maps.app.goo.gl/abc123", body
    end
  end

  test "payment reminders go to families who owe money shortly before the event" do
    event = events(:weekend_trip)

    EventNotifier.send_reminders(now: event.starts_at - 1.day)
    assert_equal %w[tom@example.com], recipients # Ben Jones is going on the day trip
    assert_match "$25.00 due", ActionMailer::Base.deliveries.last.subject

    # Once paid, nothing is owed.
    ActionMailer::Base.deliveries.clear
    event.update_column(:payment_reminder_sent_at, nil)
    transact from: :outside, to: families(:two), dollars: 25
    assert_equal :paid, EventPayment.new(event:, family: families(:two)).pay(expected_cents: 2500)
    EventNotifier.send_reminders(now: event.starts_at - 1.day)
    assert_not_includes recipients, "tom@example.com"
  end

  test "events that can't take payment (recurring, with a legacy priced option) get no payment reminder" do
    event = make_recurring(events(:weekend_trip))
    assert EventPayment.new(event:, family: families(:two)).outstanding.positive?, "a cost is still owed on paper"

    EventNotifier.send_reminders(now: event.starts_at - 1.day)
    assert_empty recipients
    assert_not_includes EventNotifier.payment_reminder_events(event.starts_at - 1.day), event
  end

  test "free events get no payment reminder" do
    assert_not_includes EventNotifier.payment_reminder_events(events(:pack_meeting).starts_at - 1.day), events(:pack_meeting)
  end
end
