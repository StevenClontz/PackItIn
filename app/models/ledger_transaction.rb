# One credit, debit or transfer, as entered by an admin. Accounts are chosen as "outside", "family:<id>",
# "fund:<id>" or "event:<id>": from outside is a deposit (credit), to outside is a withdrawal (debit), anything else a transfer.
class LedgerTransaction
  include ActiveModel::Model

  OUTSIDE = "outside".freeze

  attr_accessor :from, :to, :amount, :memo, :admin, :date, :payee, :check_number, :tender_type, :reconciled

  # The transaction it recorded (see #save).
  attr_reader :entry

  validates :memo, length: { maximum: 200 }
  validate :accounts_are_valid, :accounts_differ, :amount_is_valid, :date_is_valid

  # [[label, value], ...] for the From and To selects, each account with its balance. `include` is the account
  # references already chosen (see .event_options).
  def self.account_options(include: [])
    [ [ "Outside the pack (money in or out)", OUTSIDE ] ] + family_options + fund_options + event_options(include: include)
  end

  # Inactive families' Scout Accounts come after the active ones (a <select> can't tuck them away).
  def self.family_options
    balances = Ledger.balances(:family)
    active, inactive = Family.partition_by_active(Family.order(:name))
    label = ->(family, suffix = nil) { Ledger.option_label("Scout Account: #{family.name}#{suffix}", balances.fetch(family.id, Money.new(0))) }
    active.map { |family| [ label.call(family), "family:#{family.id}" ] } +
      inactive.map { |family| [ label.call(family, " (inactive)"), "family:#{family.id}" ] }
  end
  private_class_method :family_options

  # Active funds, with their balances (also where a Receipt can be reimbursed from).
  def self.fund_options
    balances = Ledger.balances(:fund)
    Fund.active.includes(:program_year).order(:name).map do |fund|
      [ Ledger.option_label("Fund: #{fund.display_name}", balances.fetch(fund.id, Money.new(0))), "fund:#{fund.id}" ]
    end
  end

  # Event Accounts with a non-zero balance; the rest are kept out of the way. An account in `include` (references
  # already chosen, e.g. "event:3" from an Event Account's "New transaction" link) is listed whatever its balance,
  # as long as it has an Event Account (isn't recurring).
  def self.event_options(include: [])
    balances = Ledger.balances(:event)
    included_ids = Array(include).filter_map { |reference| reference.to_s[/\Aevent:(\d+)\z/, 1]&.to_i }
    Event.where(id: balances.reject { |_id, balance| balance.zero? }.keys)
         .or(Event.where(id: included_ids, event_series_id: nil)).order(:starts_at).map do |event|
      [ Ledger.option_label("Event Account: #{event.title}", balances.fetch(event.id, Money.new(0))), "event:#{event.id}" ]
    end
  end

  # The gem's error messages are for developers; every expected failure is validated for up front.
  def save
    return false unless valid?

    from_account = account_for(from_record)
    to_account = account_for(to_record)
    DoubleEntry.lock_accounts(from_account, to_account) do
      @entry = LedgerEntry.record(money, from: from_account, to: to_account, code: code, metadata: metadata, at: recorded_at)
    end
    true
  rescue DoubleEntry::DoubleEntryError => error
    errors.add(:base, "The transaction couldn't be recorded (#{error.class.name.demodulize})")
    false
  end

  def code
    if from_record == :outside then :deposit
    elsif to_record == :outside then :withdrawal
    else :transfer
    end
  end

  def money
    Ledger.parse_dollars(amount)
  end

  # The family, fund or event whose statement is most relevant afterwards: where the money went, or came from.
  def subject
    to_record == :outside ? from_record : to_record
  end

  private

  def from_record
    resolve(from)
  end

  def to_record
    resolve(to)
  end

  def resolve(reference)
    case reference.to_s
    when OUTSIDE then :outside
    when /\Afamily:(\d+)\z/ then Family.find_by(id: $1)
    when /\Afund:(\d+)\z/ then Fund.find_by(id: $1)
    when /\Aevent:(\d+)\z/ then Event.find_by(id: $1)
    end
  end

  def metadata
    {
      "memo" => memo.to_s.strip.presence, "payee" => payee.to_s.strip.presence, "check_number" => check_number.to_s.strip.presence,
      "tender_type" => tender_type.to_s.strip.presence, "admin_id" => admin&.id,
      # Only money in or out of the pack is reconciled (see LedgerEntry::RECONCILABLE_CODES).
      "reconciled" => (true if ActiveModel::Type::Boolean.new.cast(reconciled) && OUTSIDE.in?([ from, to ]))
    }
  end

  # A past date backdates the transaction to the start of that day; today (or blank) means now.
  def recorded_at
    day = parsed_date
    day.beginning_of_day.in_time_zone if day && day != Time.zone.today
  end

  def parsed_date
    date.is_a?(Date) ? date : Date.iso8601(date.to_s) if date.present?
  rescue Date::Error
    nil
  end

  def date_is_valid
    errors.add(:date, "must be a date") if date.present? && parsed_date.nil?
  end

  def account_for(record)
    record == :outside ? Ledger.external : record.ledger_account
  end

  def accounts_are_valid
    errors.add(:from, "must be an account") if from_record.nil?
    errors.add(:to, "must be an account") if to_record.nil?
    # Archived funds are read-only.
    errors.add(:from, "is an archived fund") if from_record.is_a?(Fund) && from_record.archived?
    errors.add(:to, "is an archived fund") if to_record.is_a?(Fund) && to_record.archived?
    # Recurring events have no Event Account.
    errors.add(:from, "is a recurring event, which has no Event Account") if from_record.is_a?(Event) && !from_record.event_account?
    errors.add(:to, "is a recurring event, which has no Event Account") if to_record.is_a?(Event) && !to_record.event_account?
  end

  def accounts_differ
    return if from_record.nil? || to_record.nil?

    if from_record == :outside && to_record == :outside
      errors.add(:base, "Choose at least one account inside the pack")
    elsif from_record == to_record
      errors.add(:to, "must be different from the From account")
    end
  end

  def amount_is_valid
    if amount.to_s.strip.blank?
      errors.add(:amount, "can't be blank")
    elsif money.nil?
      errors.add(:amount, "must be a dollar amount such as 25 or 25.50")
    elsif money.zero?
      errors.add(:amount, "must be greater than zero")
    end
  end
end
