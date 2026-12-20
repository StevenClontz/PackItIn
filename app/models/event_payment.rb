# What one family owes for the options its people chose at an event, and paying it from the family's
# Scout Account into the event's account.
#
# Only attending people whose option has a cost are charged. Paying is blocked until every person in the
# family is marked attending or not attending, and a Scout Account can't pay more than it holds (a family short of
# funds can pay the rest through Stripe; see OnlinePayment). What is owed is the total cost minus what the family has
# already paid this event: the net of the ledger lines between the family's account and the event's (payments,
# refunds and corrections alike), so an RSVP change after paying just changes the next amount. Receipt
# reimbursements and batch charges or credits (MassTransaction) between them aren't about RSVPs and don't count.
class EventPayment
  # Ledger lines between a family and an Event Account that aren't about its RSVPs. Neither they nor their
  # voids count toward #paid.
  NOT_RSVP_DETAILS = %w[Receipt MassTransaction].freeze

  Item = Data.define(:person, :option, :cost)

  # Someone who still needs an answer of attending or not attending; `to_s` is e.g. "Sam Smith (maybe)".
  Blocker = Data.define(:person, :status) do
    def to_s
      "#{person.full_name} (#{status})"
    end
  end

  attr_reader :event, :family

  def initialize(event:, family:)
    @event = event
    @family = family
  end

  # The options the family's attending people chose that cost them something, at each person's own price.
  def line_items
    people.filter_map do |person|
      rsvp = rsvps[person.id]
      next unless rsvp&.attending? && rsvp.rsvp_option

      cost = rsvp.rsvp_option.cost_for(person)
      Item.new(person, rsvp.rsvp_option, cost) if cost.positive?
    end
  end

  def total
    line_items.sum(Money.new(0), &:cost)
  end

  # Net money this family has put into the event's account for its RSVPs (see NOT_RSVP_DETAILS).
  def paid
    lines = family.ledger_lines.where(partner_account: "event", partner_scope: event.id.to_s)
                  .pluck(:id, :partner_id, :amount, :detail_type, Arel.sql("json_extract(metadata, '$.voids_id')"))
    # A void carries no detail, only voids_id: the voided LedgerEntry's id, which is its credit (negative) line's id.
    excluded = lines.filter_map { |id, partner_id, amount, type, _| (amount.negative? ? id : partner_id) if type.in?(NOT_RSVP_DETAILS) }.to_set
    cents = lines.sum { |_, _, amount, type, voids_id| type.in?(NOT_RSVP_DETAILS) || excluded.include?(voids_id&.to_i) ? 0 : amount }
    Money.new(-cents)
  end

  def outstanding
    total - paid
  end

  # Whether the family has paid anything toward the event (net of refunds). Once it has, only admins can change
  # its RSVPs (see Ability), so what was paid for stays what was chosen.
  def paid?
    paid.positive?
  end

  # The people who still need an answer of attending or not attending.
  def blockers
    people.filter_map do |person|
      rsvp = rsvps[person.id]
      next if rsvp&.attending? || rsvp&.not_attending?

      Blocker.new(person, rsvp ? rsvp.status_label.downcase : "no response")
    end
  end

  # Whether there is anything to show: a cost to pay, or a payment already made.
  # Never for an event without an Event Account (a recurring event: see Event#event_account?).
  def relevant?
    event.event_account? && (line_items.any? || !paid.zero?)
  end

  def payable?
    event.event_account? && blockers.empty? && outstanding.positive?
  end

  def overpaid?
    outstanding.negative?
  end

  # Whether the Scout Account holds enough to pay what is owed.
  def covered?
    family.balance >= outstanding
  end

  # Pays the outstanding amount, but only if it is still exactly `expected_cents` (what the family was
  # shown), so a stale page or a double click can't pay twice. Returns :paid, :not_ready, :nothing_due,
  # :amount_changed or :insufficient_funds. Everything is recomputed with both accounts locked.
  def pay(expected_cents:)
    result = nil
    DoubleEntry.lock_accounts(family.ledger_account, event.ledger_account) do
      result = attempt_payment(expected_cents.to_i)
    end
    result
  end

  # After a Stripe payment credited the Scout Account (OnlinePayment): pays what is outstanding now, up to `limit`
  # (what the family set out to pay; their RSVPs may have changed meanwhile) and never more than the Scout Account
  # holds. Returns the Money paid, possibly zero.
  # `detail` is recorded on the ledger lines, so the payment can be found again (OnlinePayment#reverse_failed).
  def pay_up_to(limit, detail: event)
    paid_now = Money.new(0)
    DoubleEntry.lock_accounts(family.ledger_account, event.ledger_account) do
      reset
      next if blockers.any? || !event.event_account?

      amount = [ outstanding, limit, family.balance ].min
      next unless amount.positive?

      transfer(amount, detail: detail)
      paid_now = amount
    end
    paid_now
  end

  private

  def reset
    @people = @rsvps = nil
  end

  def transfer(amount, detail: event)
    DoubleEntry.transfer(amount, from: family.ledger_account, to: event.ledger_account, code: :payment,
                                 detail: detail, metadata: { memo: "Payment for #{event.title} RSVPs" })
  end

  def attempt_payment(expected_cents)
    return :nothing_due unless event.event_account?
    return :not_ready if blockers.any?

    amount = outstanding
    return :nothing_due unless amount.positive?
    return :amount_changed unless amount.fractional == expected_cents
    return :insufficient_funds unless covered?

    transfer(amount)
    :paid
  end

  def people
    @people ||= event.eligible_people(family.people).order(:last_name, :first_name).to_a
  end

  def rsvps
    @rsvps ||= event.rsvps.where(person_id: people.map(&:id)).includes(:rsvp_option).index_by(&:person_id)
  end
end
