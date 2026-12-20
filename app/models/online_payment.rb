# A family paying through Stripe Checkout (with any payment method enabled in the Stripe Dashboard): to reload its
# Scout Account, or to pay (the rest of) what an event costs when the Scout Account can't cover it.
#
# The family is charged the amount plus a processing fee (FEE_RATE of the amount, at least MIN_FEE). As soon as
# the family completes Checkout, the Scout Account is credited the amount (the charge less the fee) from the Online Payments fund
# (Fund.online_payments), and for an event the family's payment is then made from the Scout Account as usual
# (EventPayment#pay_up_to). The Online Payments fund goes negative by what families were credited; an admin brings
# it back by recording each Stripe payout as a deposit into it.
#
# Payment methods that settle later (bank debits) are credited on completion too, before the money clears. If
# one then fails (checkout.session.async_payment_failed), #reverse_failed voids the credit and the event payment.
#
# Fulfilling happens on Stripe's checkout.session.completed webhook (config/initializers/pay.rb) and when the
# family returns to the app (OnlinePaymentsController#show), whichever comes first; #fulfill credits only once.
class OnlinePayment < ApplicationRecord
  FEE_RATE = 5 # percent
  MIN_FEE = Money.new(100)
  MAX_AMOUNT = Money.new(5_000_00)

  # A ledger entry #reverse_failed had to void refused (e.g. its fund is archived).
  class ReversalFailed < StandardError; end

  # Talks to Stripe through the Pay gem; tests swap in a fake.
  class_attribute :gateway, default: "OnlinePayment::StripeGateway"

  belongs_to :family
  belongs_to :event, optional: true

  enum :status, { pending: 0, completed: 1, failed: 2 }

  validates :amount_cents, numericality: { greater_than: 0, less_than_or_equal_to: MAX_AMOUNT.cents }
  validates :fee_cents, numericality: { greater_than: 0 }
  validates :email, inclusion: { in: ->(payment) { payment.family.email_addresses }, message: "isn't one of our family's addresses" },
                    allow_nil: true, on: :create

  # Whether Stripe is set up (a private key in ENV or credentials); without it, Stripe payments aren't offered.
  def self.enabled?
    Pay::Stripe.private_key.present?
  end

  # The processing fee for crediting `amount`: 5% of it, rounded to the cent, but never under $1.
  def self.fee_for(amount)
    [ Money.new((amount.cents * FEE_RATE / 100r).round(half: :up)), MIN_FEE ].max
  end

  # What a Stripe payment must cover for the family to pay what it owes for the event, given its Scout Account
  # balance: everything (balance at or below zero) or the remainder. Nil when the balance already covers it.
  def self.event_shortfall(payment, balance)
    shortfall = payment.outstanding - [ balance, Money.new(0) ].max
    shortfall if payment.payable? && shortfall.positive?
  end

  # A pending reload of `amount` (Money) into the family's Scout Account.
  def self.for_reload(family, amount)
    family.online_payments.build(amount: amount)
  end

  # A pending Stripe payment for what the family owes the event, or nil when there's nothing to pay that way or what
  # is owed is no longer `expected_cents` (a stale page).
  def self.for_event(family, event, expected_cents:)
    payment = EventPayment.new(event: event, family: family)
    return unless payment.payable? && payment.outstanding.cents == expected_cents.to_i

    shortfall = event_shortfall(payment, family.balance)
    family.online_payments.build(event: event, amount: shortfall, event_cents: payment.outstanding.cents) if shortfall
  end

  # Called with Stripe's checkout.session.completed webhook event.
  def self.fulfill_from_webhook(stripe_event)
    session = stripe_event.data.object
    for_session(session)&.fulfill(session)
  end

  # Called with Stripe's checkout.session.async_payment_failed webhook event.
  def self.reverse_from_webhook(stripe_event)
    session = stripe_event.data.object
    for_session(session)&.reverse_failed(session)
  end

  def self.for_session(session)
    find_by(id: session.metadata&.[]("online_payment_id"), stripe_checkout_session_id: session.id)
  end

  def self.retrieve_checkout_session(session_id)
    gateway.constantize.retrieve_session(session_id)
  end

  def amount
    Money.new(amount_cents)
  end

  # Sets the amount and the fee that goes with it.
  def amount=(money)
    self.amount_cents = money&.cents
    self.fee_cents = money && self.class.fee_for(money).cents
  end

  def fee
    Money.new(fee_cents)
  end

  # Picks which of the family's adults' addresses Stripe uses (the customer's email and the receipt): the one
  # chosen, when it is one of them, otherwise the first.
  def email_choice=(address)
    addresses = family.email_addresses
    self.email = addresses.include?(address) ? address : addresses.first
  end

  # What the card is charged.
  def charge
    amount + fee
  end

  def event_paid
    Money.new(event_paid_cents.to_i)
  end

  # What the payment is for, as Stripe's checkout page and the family's statement show it.
  def description
    event ? "Payment for #{event.title}" : "Scout Account reload"
  end

  # Saves this payment and starts a Stripe Checkout session for it; returns the URL to send the family to.
  # Stripe returns the family to `return_url` with ?stripe_checkout_session_id=... added.
  def start_checkout(return_url:, cancel_url:)
    save!
    session = gateway.constantize.create_session(
      family,
      email: email,
      line_items: [ line_item(description, amount), line_item("Processing fee", fee) ],
      metadata: { online_payment_id: id },
      payment_intent_data: { description: "#{family.name}: #{description}", metadata: { online_payment_id: id } },
      success_url: return_url,
      cancel_url: cancel_url
    )
    update!(stripe_checkout_session_id: session.id)
    session.url
  end

  # Records a completed Checkout session in the ledger: credits the Scout Account, then pays the event if this was
  # for one. Returns true when this call did it, false when the session isn't this payment's or isn't complete, or
  # this payment was already fulfilled.
  def fulfill(session)
    return false unless completed_session?(session)

    fund = Fund.online_payments
    credited = false
    DoubleEntry.lock_accounts(fund.ledger_account, family.ledger_account) do
      # Claimed inside the lock's transaction, so a webhook and the family's return can't both credit.
      claimed = self.class.where(id: id, status: :pending)
                    .update_all(status: self.class.statuses[:completed], completed_at: Time.current,
                                stripe_payment_intent_id: session.payment_intent, updated_at: Time.current)
      next unless claimed == 1

      DoubleEntry.transfer(amount, from: fund.ledger_account, to: family.ledger_account, code: :online_payment, detail: self,
                                   metadata: { memo: "#{description}: #{charge.format} charged through Stripe, less #{fee.format} processing fee",
                                               tender_type: "Stripe", stripe_charge: session.payment_intent }.compact)
      credited = true
    end
    return false unless credited

    reload
    pay_event if event
    true
  end

  # Undoes a payment whose money never arrived (a bank debit that failed after Checkout completed): voids the
  # Scout Account credit and any event payment made from it, so the event shows as owed again. One transaction,
  # with every account involved locked. A payment never credited is just marked failed, so it can't be credited
  # later. Returns true when this call did it. Raises ReversalFailed (and changes nothing, so it can be retried once
  # the cause is fixed) if a void is refused.
  def reverse_failed(session)
    return false unless session_matches?(session)

    accounts = [ Fund.online_payments.ledger_account, family.ledger_account, event&.ledger_account ].compact
    reversed = false
    DoubleEntry.lock_accounts(*accounts) do
      claimed = self.class.where(id: id, status: %i[pending completed])
                    .update_all(status: self.class.statuses[:failed], updated_at: Time.current)
      next unless claimed == 1

      ledger_entries.reject(&:voided?).each do |entry|
        next if entry.void(admin: nil, note: "Stripe payment failed")

        # Rolls back the whole transaction, the status claim included.
        raise ReversalFailed, "Couldn't void ledger entry #{entry.id} for online payment #{id}: #{entry.errors.full_messages.to_sentence}"
      end
      reversed = true
    end
    reload
    reversed
  end

  # The Scout Account credit and the event payment, newest first.
  def ledger_entries
    DoubleEntry::Line.where(detail_type: self.class.name, detail_id: id).where("amount < 0").order(id: :desc)
                     .map { |line| LedgerEntry.find(line.id) }
  end

  private

  # Complete whether paid or (for a bank debit) still clearing.
  def completed_session?(session)
    session_matches?(session) && session.status == "complete"
  end

  def session_matches?(session)
    session.id == stripe_checkout_session_id && session.amount_total == charge.cents &&
      session.metadata&.[]("online_payment_id").to_s == id.to_s
  end

  # Money not passed on (the RSVPs changed while the family was at Stripe) stays in the Scout Account.
  def pay_event
    paid = EventPayment.new(event: event, family: family).pay_up_to(Money.new(event_cents), detail: self)
    update_column(:event_paid_cents, paid.cents)
  end

  def line_item(name, money)
    { price_data: { currency: "usd", product_data: { name: name }, unit_amount: money.cents }, quantity: 1 }
  end

  # Stripe Checkout through the Pay gem, which keeps the family's Stripe customer.
  module StripeGateway
    # `email` (when given) becomes the Stripe customer's email, which Checkout shows, and the receipt address.
    def self.create_session(family, email: nil, **options)
      family.set_payment_processor(:stripe) unless family.payment_processor&.processor == "stripe"
      customer = family.payment_processor
      if email
        customer.update_api_record(email: email)
        options[:payment_intent_data] = options.fetch(:payment_intent_data, {}).merge(receipt_email: email)
      end
      customer.checkout(mode: "payment", **options)
    end

    def self.retrieve_session(session_id)
      Pay::Stripe.client.v1.checkout.sessions.retrieve(session_id)
    end
  end
end
