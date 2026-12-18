require "test_helper"

class OnlinePaymentsTest < ActionDispatch::IntegrationTest
  include FakeStripeGateway::TestHelper

  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def trip
    events(:weekend_trip)
  end

  def sam_attends
    Rsvp.create!(event: trip, person: people(:smith_dad), status: "attending", rsvp_option: rsvp_options(:full_weekend))
    Rsvp.create!(event: trip, person: people(:smith_lion), status: "not_attending")
  end

  # Stripe sending the family back after it paid for the most recent online payment.
  def return_from_stripe(online_payment = OnlinePayment.last)
    FakeStripeGateway.will_retrieve(FakeStripeGateway.paid_session(online_payment))
    get online_payment_path(online_payment, stripe_checkout_session_id: online_payment.stripe_checkout_session_id)
  end

  # --- reloading ---

  test "the Scout Account offers a reload, only to the family itself" do
    sign_in_as "examplefamily"
    get family_account_path(families(:one))
    assert_select "a[href=?]", new_online_payment_path, text: "Reload funds with Stripe"

    get root_path
    assert_select "a[href=?]", new_online_payment_path, text: "Reload funds with Stripe"

    delete destroy_family_session_path
    sign_in_as "adminfamily"
    get family_account_path(families(:one))
    assert_select "a", text: "Reload funds with Stripe", count: 0
  end

  test "no reload is offered when Stripe isn't set up" do
    ENV.delete("STRIPE_PRIVATE_KEY")
    sign_in_as "examplefamily"
    get family_account_path(families(:one))
    assert_select "a", text: "Reload funds with Stripe", count: 0

    get new_online_payment_path
    assert_redirected_to root_path
  end

  test "guests are sent to sign in" do
    get new_online_payment_path
    assert_redirected_to new_family_session_path
  end

  test "a family reloads its Scout Account through Stripe" do
    sign_in_as "examplefamily"
    get new_online_payment_path
    assert_response :success
    assert_select "form[action=?][data-turbo=false][data-controller=card-fee]", online_payments_path do
      assert_select "input[name=amount][data-card-fee-target=amount]"
      assert_select "[data-card-fee-target=summary][hidden]"
    end
    assert_select "form[data-card-fee-rate-value='5'][data-card-fee-min-fee-cents-value='100']"
    assert_select "p", text: "Card payments add a processing fee of 5% or $1.00, whichever is greater."
    assert_select "p.fee-note", "To avoid this fee, pay by cash or check in person to the pack treasurer."

    post online_payments_path, params: { amount: "40" }
    assert_redirected_to "https://checkout.stripe.test/1"
    payment = OnlinePayment.last
    assert_equal families(:one), payment.family
    assert_equal Money.new(42_00), payment.charge
    assert_equal online_payment_url(payment), FakeStripeGateway.created.last[:success_url]

    return_from_stripe
    assert_redirected_to family_account_url(families(:one))
    follow_redirect!
    assert_match "Paid $42.00 with Stripe. $40.00 went into our Scout Account (after the $2.00 processing fee).", response.body
    assert_equal Money.new(40_00), families(:one).balance
    assert_select "td", text: /Online payment from Online Payments/
  end

  # --- receipt email ---

  def second_adult
    Person.create!(family: families(:one), first_name: "Pat", last_name: "Smith", den: "adult", email: "pat@example.com")
  end

  test "with one family address, Stripe uses it without asking" do
    sign_in_as "examplefamily"
    get new_online_payment_path
    assert_select "select[name=email]", count: 0
    assert_select "input[type=hidden][name=email][value=?]", "sam@example.com"
    assert_select "p", text: "Stripe will send the receipt to sam@example.com."

    post online_payments_path, params: { amount: "10", email: "sam@example.com" }
    assert_equal "sam@example.com", OnlinePayment.last.email
    assert_equal "sam@example.com", FakeStripeGateway.created.last[:email]
  end

  test "a family with several adults chooses which address Stripe uses" do
    second_adult
    sign_in_as "examplefamily"
    get new_online_payment_path
    assert_select "label", "Send the Stripe receipt to"
    assert_select "select[name=email]" do
      assert_select "option", count: 2
      assert_select "option[value=?]", "sam@example.com"
      assert_select "option[value=?]", "pat@example.com"
    end

    post online_payments_path, params: { amount: "10", email: "pat@example.com" }
    assert_equal "pat@example.com", OnlinePayment.last.email
    assert_equal "pat@example.com", FakeStripeGateway.created.last[:email]
  end

  test "an address that isn't the family's falls back to the family's first" do
    sign_in_as "examplefamily"
    post online_payments_path, params: { amount: "10", email: "someone@elsewhere.test" }
    assert_equal "sam@example.com", FakeStripeGateway.created.last[:email]
  end

  test "the event's Stripe payment offers the same choice" do
    second_adult
    sam_attends
    Rsvp.create!(event: trip, person: Person.find_by!(email: "pat@example.com"), status: "not_attending")
    sign_in_as "examplefamily"

    get event_path(trip)
    assert_select "#stripe-payment form[action=?]", online_payments_path do
      assert_select "select[name=email] option", count: 2
    end

    post online_payments_path, params: { event_id: trip.id, amount_cents: 6000, email: "pat@example.com" }
    assert_equal "pat@example.com", FakeStripeGateway.created.last[:email]
  end

  test "a bad reload amount shows the form again" do
    sign_in_as "examplefamily"
    [ "", "abc", "0", "999999" ].each do |amount|
      assert_no_difference "OnlinePayment.count" do
        post online_payments_path, params: { amount: amount }
      end
      assert_response :unprocessable_content
      assert_select "#error_explanation"
    end
  end

  test "returning twice, or after the webhook, credits only once" do
    sign_in_as "examplefamily"
    post online_payments_path, params: { amount: "10" }
    return_from_stripe
    return_from_stripe
    assert_equal Money.new(10_00), families(:one).balance
    follow_redirect!
    assert_match "Paid $11.00 with Stripe.", response.body
  end

  test "returning before Checkout is complete credits nothing" do
    sign_in_as "examplefamily"
    post online_payments_path, params: { amount: "10" }
    payment = OnlinePayment.last
    FakeStripeGateway.will_retrieve(FakeStripeGateway.paid_session(payment, status: "open", payment_status: "unpaid"))

    get online_payment_path(payment, stripe_checkout_session_id: payment.stripe_checkout_session_id)
    follow_redirect!
    assert_match "We haven&#39;t heard from Stripe", response.body
    assert_equal Money.new(0), families(:one).balance
  end

  test "returning to a payment that failed says so" do
    sign_in_as "examplefamily"
    post online_payments_path, params: { amount: "10" }
    payment = OnlinePayment.last
    session = FakeStripeGateway.paid_session(payment, payment_status: "unpaid")
    payment.reverse_failed(session)
    FakeStripeGateway.will_retrieve(session)

    get online_payment_path(payment, stripe_checkout_session_id: payment.stripe_checkout_session_id)
    follow_redirect!
    assert_match "This Stripe payment failed, so nothing was added to our Scout Account.", response.body
    assert_equal Money.new(0), families(:one).balance
  end

  test "a family can't see another family's online payment" do
    sign_in_as "examplefamily"
    post online_payments_path, params: { amount: "10" }
    delete destroy_family_session_path
    sign_in_as "joneses"
    return_from_stripe
    assert_redirected_to root_path
    assert_equal Money.new(0), families(:one).balance
  end

  # --- paying for events ---

  test "with an empty Scout Account the Costs panel offers Pay with Stripe" do
    sam_attends
    sign_in_as "examplefamily"
    get event_path(trip)
    assert_select "#stripe-payment" do
      assert_select "p", text: /Pay with Stripe: \$63\.00, including a \$3\.00 processing fee\./
      assert_select "p.fee-note", "To avoid this fee, pay by cash or check in person to the pack treasurer."
      assert_select "form[action=?][data-turbo=false]", online_payments_path do
        assert_select "input[name=event_id][value=?]", trip.id.to_s
        assert_select "input[name=amount_cents][value=?]", "6000"
        assert_select "button", "Pay with Stripe"
      end
    end
    assert_select "button", text: /from our Scout Account/, count: 0
  end

  test "with part of the cost in the Scout Account the panel offers Pay remainder with Stripe" do
    sam_attends
    transact from: :outside, to: families(:one), dollars: 25
    sign_in_as "examplefamily"
    get event_path(trip)
    assert_select "#stripe-payment p", text: /remaining \$35\.00 with Stripe:\s*\$36\.75, including a \$1\.75 processing fee/
    assert_select "#stripe-payment button", "Pay remainder with Stripe"
    assert_select "button", text: /from our Scout Account/, count: 0
  end

  test "no Stripe option when the Scout Account covers the cost" do
    sam_attends
    transact from: :outside, to: families(:one), dollars: 60
    sign_in_as "examplefamily"
    get event_path(trip)
    assert_select "#stripe-payment", count: 0
    assert_select "button", "Pay $60.00 from our Scout Account"
  end

  test "paying the remainder with Stripe pays the event in full" do
    sam_attends
    transact from: :outside, to: families(:one), dollars: 25
    sign_in_as "examplefamily"

    post online_payments_path, params: { event_id: trip.id, amount_cents: 6000 }
    assert_redirected_to "https://checkout.stripe.test/1"
    assert_equal event_url(trip), FakeStripeGateway.created.last[:cancel_url]

    return_from_stripe
    assert_redirected_to event_url(trip)
    follow_redirect!
    assert_match "Paid $36.75 with Stripe. $35.00 went into our Scout Account (after the $1.75 processing fee) and $60.00 paid for Weekend Trip.", response.body
    assert_select "p", text: "Paid in full."
    assert_equal Money.new(0), families(:one).balance
    assert_equal Money.new(60_00), trip.balance
    assert_equal Money.new(-35_00), Fund.online_payments.balance
  end

  test "a stale event amount isn't sent to Stripe" do
    sam_attends
    sign_in_as "examplefamily"
    assert_no_difference "OnlinePayment.count" do
      post online_payments_path, params: { event_id: trip.id, amount_cents: 5000 }
    end
    assert_redirected_to event_path(trip)
    assert_empty FakeStripeGateway.created
  end
end
