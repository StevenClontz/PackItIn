# The few app-level helpers that reach into the double_entry gem directly.
class Ledger
  # A dollar amount as typed: up to nine digits, optionally with one or two decimals (25, 25.5, 25.50).
  DOLLARS = /\A\d{1,9}(\.\d{1,2})?\z/

  # "Outside the pack": the other side of every deposit and withdrawal.
  def self.external
    DoubleEntry.account(:external)
  end

  # All the money the pack holds: what should be in its bank account. Deposits make :external more negative,
  # so this is its opposite.
  def self.total_held
    -external.balance
  end

  # How much of the bank balance isn't committed to Scout Accounts. Only positive Scout Account balances are
  # committed; a negative one (a family owing the pack) isn't counted, since it may never be paid back.
  def self.uncommitted_balance
    total_held - balances(:family).values.select(&:positive?).sum(Money.new(0))
  end

  # The balance of every `kind` account (:family, :fund or :event) that has activity, by record id, in one query:
  # each account's newest line carries its running balance (how DoubleEntry::Account#balance reads it too).
  def self.balances(kind)
    newest = DoubleEntry::Line.where(account: kind.to_s).group(:scope).select("MAX(id)")
    DoubleEntry::Line.where(id: newest).pluck(:scope, :balance).to_h { |scope, cents| [ scope.to_i, Money.new(cents) ] }
  end

  # "$5.00", or "(-$5.00)" when negative: how the app writes every amount of money. (Money itself would write "$-5.00".)
  def self.format(amount)
    amount.negative? ? "(-#{amount.abs.format})" : amount.format
  end

  # "Fund: General — $457.50": an account as account selects list it, with its balance ("(-$5.00)" when negative).
  def self.option_label(label, balance)
    "#{label} — #{format(balance)}"
  end

  # Typed dollars ("25", "$1,250.50") as Money, or nil when blank or not a dollar amount.
  def self.parse_dollars(input)
    cleaned = input.to_s.strip.delete("$,")
    Money.from_amount(BigDecimal(cleaned)) if cleaned.match?(DOLLARS)
  end

  # A lambda that names the other side of a ledger line ("The Joneses", "General", "Fall Campout",
  # "Outside the pack"). Names are loaded in three queries up front so a statement doesn't query per line.
  def self.counterparty_namer(lines)
    partner_ids = ->(kind) { lines.select { |line| line[:partner_account] == kind }.map { |line| line.partner_scope.to_i }.uniq }
    families = Family.where(id: partner_ids.call("family")).pluck(:id, :name).to_h
    funds = Fund.where(id: partner_ids.call("fund")).includes(:program_year).to_h { |fund| [ fund.id, fund.display_name ] }
    events = Event.where(id: partner_ids.call("event")).pluck(:id, :title).to_h

    lambda do |line|
      case line[:partner_account]
      when "family" then families.fetch(line.partner_scope.to_i, "Unknown family")
      when "fund" then funds.fetch(line.partner_scope.to_i, "Unknown fund")
      when "event" then events.fetch(line.partner_scope.to_i, "Unknown event")
      else "Outside the pack"
      end
    end
  end
end
