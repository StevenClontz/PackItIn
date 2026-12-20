require "test_helper"

class OnlinePaymentTest < ActiveSupport::TestCase
  include FakeStripeGateway::TestHelper

  def family
    families(:one)
  end

  def trip
    events(:weekend_trip)
  end

  # Sam takes the $60 weekend; Lily isn't going.
  def sam_attends
    Rsvp.create!(event: trip, person: people(:smith_dad), status: "attending", rsvp_option: rsvp_options(:full_weekend))
    Rsvp.create!(event: trip, person: people(:smith_lion), status: "not_attending")
  end

  def dollars(amount)
    Money.from_amount(amount)
  end

  def started(online_payment)
    online_payment.start_checkout(return_url: "https://app.test/back", cancel_url: "https://app.test/cancel")
    online_payment
  end

  test "the fee is 5% of the amount, rounded to the cent, but at least $1" do
    assert_equal dollars(1), OnlinePayment.fee_for(dollars(5))
    assert_equal dollars(1), OnlinePayment.fee_for(dollars(20))
    assert_equal dollars(2), OnlinePayment.fee_for(dollars(40))
    assert_equal dollars(2.01), OnlinePayment.fee_for(dollars(40.10))
    assert_equal dollars(1.03), OnlinePayment.fee_for(dollars(20.50)) # 1.025 rounds up
  end

  test "a reload charges the amount plus the fee" do
    payment = OnlinePayment.for_reload(family, dollars(40))
    assert_equal dollars(40), payment.amount
    assert_equal dollars(2), payment.fee
    assert_equal dollars(42), payment.charge
  end

  test "a reload must be positive and not over the maximum" do
    assert_not OnlinePayment.for_reload(family, dollars(0)).valid?
    assert_not OnlinePayment.for_reload(family, OnlinePayment::MAX_AMOUNT + Money.new(1)).valid?
    assert OnlinePayment.for_reload(family, OnlinePayment::MAX_AMOUNT).valid?
  end

  test "an event payment covers everything when the Scout Account is empty or negative" do
    sam_attends
    payment = OnlinePayment.for_event(family, trip, expected_cents: 6000)
    assert_equal dollars(60), payment.amount
    assert_equal 6000, payment.event_cents

    transact from: family, to: funds(:general), dollars: 10
    assert_equal dollars(60), OnlinePayment.for_event(family, trip, expected_cents: 6000).amount
  end

  test "an event payment covers only the remainder of a positive balance" do
    sam_attends
    transact from: :outside, to: family, dollars: 25
    payment = OnlinePayment.for_event(family, trip, expected_cents: 6000)
    assert_equal dollars(35), payment.amount
    assert_equal dollars(1.75), payment.fee
    assert_equal 6000, payment.event_cents
  end

  test "no event payment when the balance covers it, nothing is due, or the amount changed" do
    sam_attends
    assert_nil OnlinePayment.for_event(family, trip, expected_cents: 5000)

    transact from: :outside, to: family, dollars: 60
    assert_nil OnlinePayment.for_event(family, trip, expected_cents: 6000)

    assert_nil OnlinePayment.for_event(families(:two), trip, expected_cents: 0)
  end

  test "starting checkout sends the amount and the fee to Stripe and keeps the session id" do
    payment = started(OnlinePayment.for_reload(family, dollars(40)))

    assert_equal "cs_test_1", payment.stripe_checkout_session_id
    options = FakeStripeGateway.created.last
    assert_equal [ 40_00, 2_00 ], options[:line_items].map { |item| item.dig(:price_data, :unit_amount) }
    assert_equal [ "Scout Account reload", "Processing fee" ], options[:line_items].map { |item| item.dig(:price_data, :product_data, :name) }
    assert_equal({ online_payment_id: payment.id }, options[:metadata])
  end

  test "fulfilling a reload credits the Scout Account from the Online Payments fund, once" do
    payment = started(OnlinePayment.for_reload(family, dollars(40)))
    session = FakeStripeGateway.paid_session(payment)

    assert payment.fulfill(session)
    assert_not payment.fulfill(session)

    assert_equal dollars(40), family.balance
    assert_equal dollars(-40), Fund.online_payments.balance
    assert payment.reload.completed?
    assert_equal "pi_test_#{payment.id}", payment.stripe_payment_intent_id

    line = family.ledger_lines.first
    assert_equal :online_payment, line.code
    assert_equal "Stripe", line.metadata["tender_type"]
    assert_equal "pi_test_#{payment.id}", line.metadata["stripe_charge"]
    assert_match "$42.00 charged through Stripe, less $2.00 processing fee", line.metadata["memo"]
  end

  test "a completed session still clearing (a bank debit) credits immediately" do
    payment = started(OnlinePayment.for_reload(family, dollars(40)))

    assert payment.fulfill(FakeStripeGateway.paid_session(payment, payment_status: "unpaid"))
    assert_equal dollars(40), family.balance
  end

  test "an incomplete or mismatched session credits nothing" do
    payment = started(OnlinePayment.for_reload(family, dollars(40)))

    assert_not payment.fulfill(FakeStripeGateway.paid_session(payment, status: "open", payment_status: "unpaid"))
    assert_not payment.fulfill(FakeStripeGateway.paid_session(payment, status: "expired", payment_status: "unpaid"))
    assert_not payment.fulfill(FakeStripeGateway.paid_session(payment, amount_total: 40_00))
    assert_not payment.fulfill(FakeStripeGateway.paid_session(payment, id: "cs_other"))
    assert payment.reload.pending?
    assert_equal dollars(0), family.balance
  end

  test "fulfilling an event payment credits the Scout Account and pays the event" do
    sam_attends
    transact from: :outside, to: family, dollars: 25
    payment = started(OnlinePayment.for_event(family, trip, expected_cents: 6000))

    assert payment.fulfill(FakeStripeGateway.paid_session(payment))
    assert_equal dollars(0), family.balance
    assert_equal dollars(60), trip.balance
    assert_equal dollars(-35), Fund.online_payments.balance
    assert_equal dollars(60), payment.reload.event_paid
  end

  test "if the cost dropped meanwhile, only what is owed goes to the event and the rest stays in the Scout Account" do
    sam_attends
    payment = started(OnlinePayment.for_event(family, trip, expected_cents: 6000))
    Rsvp.find_by(person: people(:smith_dad), event: trip).update!(rsvp_option: rsvp_options(:day_trip))
    owed = EventPayment.new(event: trip, family: family).outstanding

    payment.fulfill(FakeStripeGateway.paid_session(payment))
    assert_equal owed, trip.balance
    assert_equal dollars(60) - owed, family.balance
  end

  test "a payment that fails after crediting is reversed, once" do
    payment = started(OnlinePayment.for_reload(family, dollars(40)))
    session = FakeStripeGateway.paid_session(payment, payment_status: "unpaid")
    payment.fulfill(session)

    assert payment.reverse_failed(session)
    assert_not payment.reverse_failed(session)

    assert payment.failed?
    assert_equal dollars(0), family.balance
    assert_equal dollars(0), Fund.online_payments.balance
    credit = payment.ledger_entries.sole
    assert credit.voided?
    assert_match "Void: Stripe payment failed", LedgerEntry.find(credit.voided_by_id).memo
  end

  test "a refused void raises and changes nothing, so the reversal can be retried" do
    payment = started(OnlinePayment.for_reload(family, dollars(40)))
    session = FakeStripeGateway.paid_session(payment, payment_status: "unpaid")
    payment.fulfill(session)
    # The app never archives its own fund (Fund#archivable); force it, to stand in for any refused void.
    Fund.online_payments.update_column(:archived_at, Time.current)

    error = assert_raises(OnlinePayment::ReversalFailed) { payment.reverse_failed(session) }
    assert_match "archived", error.message
    assert payment.reload.completed?
    assert_equal dollars(40), family.balance
    assert_not payment.ledger_entries.any?(&:voided?)

    Fund.online_payments.update_column(:archived_at, nil)
    assert payment.reverse_failed(session)
    assert payment.failed?
    assert_equal dollars(0), family.balance
  end

  test "a failed event payment voids the event payment too, so the event is owed again" do
    sam_attends
    transact from: :outside, to: family, dollars: 25
    payment = started(OnlinePayment.for_event(family, trip, expected_cents: 6000))
    session = FakeStripeGateway.paid_session(payment, payment_status: "unpaid")
    payment.fulfill(session)
    assert_equal dollars(60), trip.balance

    assert payment.reverse_failed(session)
    assert_equal dollars(25), family.balance
    assert_equal dollars(0), trip.balance
    assert_equal dollars(0), Fund.online_payments.balance
    assert_equal dollars(60), EventPayment.new(event: trip, family: family).outstanding
    assert_equal 2, payment.ledger_entries.count(&:voided?)
  end

  test "a payment that fails before it was credited is never credited" do
    payment = started(OnlinePayment.for_reload(family, dollars(40)))
    session = FakeStripeGateway.paid_session(payment, payment_status: "unpaid")

    assert payment.reverse_failed(session)
    assert payment.failed?
    assert_not payment.fulfill(session)
    assert_equal dollars(0), family.balance
    assert_empty payment.ledger_entries
  end

  test "a failure for another session reverses nothing" do
    payment = started(OnlinePayment.for_reload(family, dollars(40)))
    payment.fulfill(FakeStripeGateway.paid_session(payment))

    assert_not payment.reverse_failed(FakeStripeGateway.paid_session(payment, id: "cs_other"))
    assert payment.reload.completed?
    assert_equal dollars(40), family.balance
  end

  test "the failure webhook reverses the payment named in the session" do
    payment = started(OnlinePayment.for_reload(family, dollars(10)))
    session = FakeStripeGateway.paid_session(payment, payment_status: "unpaid")
    payment.fulfill(session)

    OnlinePayment.reverse_from_webhook(Struct.new(:data).new(Struct.new(:object).new(session)))
    assert payment.reload.failed?
    assert_equal dollars(0), family.balance
  end

  test "the webhook fulfills the payment named in the session" do
    payment = started(OnlinePayment.for_reload(family, dollars(10)))
    event = Struct.new(:data).new(Struct.new(:object).new(FakeStripeGateway.paid_session(payment)))

    OnlinePayment.fulfill_from_webhook(event)
    assert payment.reload.completed?
    assert_equal dollars(10), family.balance
  end

  test "the Online Payments fund is created once and can't be archived or deleted" do
    fund = Fund.online_payments
    assert_equal fund, Fund.online_payments
    assert fund.system?

    assert_not fund.archive
    assert_match "can't be archived", fund.errors.full_messages.to_sentence
    assert_not fund.reload.destroy
    assert Fund.exists?(fund.id)

    fund.update!(name: "Card Payments")
    assert_equal fund, Fund.online_payments
  end
end
