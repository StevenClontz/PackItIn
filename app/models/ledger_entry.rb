require "csv"

# One recorded transaction: a double_entry transfer's two lines, the credit (money leaving the From
# account, a negative amount) and its partner debit (money arriving in the To account).
#
# Lines carry running balances, so a past amount or account is never rewritten. Details (date, memo,
# payee, check number, ...) live in both lines' metadata and are edited in place. Voiding records a
# reversing transfer; changing the amount voids the original and records the new amount.
class LedgerEntry
  include ActiveModel::Model

  DETAILS = %w[memo payee check_number tender_type categories stripe_charge reconciled].freeze
  TENDER_TYPES = [ "Cash", "Check", "Credit Card", "Stripe" ].freeze
  # Only money in or out of the pack (to or from :external) shows on the bank statement, so only it is reconciled.
  RECONCILABLE_CODES = %i[deposit withdrawal].freeze

  # The code of the transfer that undoes one with this code (see config/initializers/double_entry.rb).
  REVERSE_CODES = {
    deposit: :withdrawal, withdrawal: :deposit, transfer: :transfer, payment: :transfer, online_payment: :transfer, reimbursement: :transfer
  }.freeze

  attr_reader :credit, :debit, :replacement
  attr_accessor :date, :amount, *DETAILS

  validates :memo, length: { maximum: 200 }
  validate :date_is_valid, :amount_is_valid, :editable

  # By either line's id.
  def self.find(id)
    line = DoubleEntry::Line.find(id)
    partner = DoubleEntry::Line.find(line.partner_id)
    line.amount.negative? ? new(line, partner) : new(partner, line)
  end

  # One line per transaction (the credit), optionally only those touching an account ("fund:12", "outside").
  def self.credit_lines(account: nil)
    lines = DoubleEntry::Line.where("amount < 0")
    return lines if account.nil?

    identifier = account.identifier.to_s
    lines.where(account: identifier, scope: account.scope_identity)
         .or(lines.where(partner_account: identifier, partner_scope: account.scope_identity))
  end

  RECONCILED_SQL = "COALESCE(json_extract(metadata, '$.reconciled'), 0)".freeze

  # Narrows credit lines to reconcilable ones that are (true) or aren't (false) reconciled.
  def self.reconciled_lines(lines, reconciled)
    lines.where(code: RECONCILABLE_CODES).where("#{RECONCILED_SQL} = ?", reconciled ? 1 : 0)
  end

  # Unreconciled money in or out still to check against the bank: not voided, and not itself a void.
  def self.to_reconcile(lines)
    reconciled_lines(lines, false)
      .where("json_extract(metadata, '$.voided_at') IS NULL AND json_extract(metadata, '$.voids_id') IS NULL")
  end

  # Marks the entries with these ids reconciled, skipping any that can't be. Returns how many were marked.
  def self.mark_reconciled(ids)
    load(DoubleEntry::Line.where(id: Array(ids)).where("amount < 0")).count(&:mark_reconciled)
  end

  CSV_HEADERS = [ "Date", "From", "To", "Amount", "Memo", "Payee", "Check number", "Tender type", "Reconciled", "Voided", "ID" ].freeze

  # Spreadsheets run a cell starting with one of these as a formula. Families write some of the exported text
  # (their name, a receipt's purpose), so such cells get a leading apostrophe, which makes them plain text.
  CSV_FORMULA_START = /\A[=+\-@\t\r\n]/
  CSV_ESCAPE_FORMULAS = ->(field) { field.is_a?(String) && field.match?(CSV_FORMULA_START) ? "'#{field}" : field }

  def self.to_csv(entries)
    CSV.generate(write_converters: CSV_ESCAPE_FORMULAS) do |csv|
      csv << CSV_HEADERS
      entries.each do |entry|
        csv << [ entry.effective_date.iso8601, owner_name(entry.from_owner), owner_name(entry.to_owner), entry.amount,
                 entry.memo, entry.payee, entry.check_number, entry.tender_type,
                 (entry.reconciled? ? "Yes" : "No" if entry.reconcilable?), ("Yes" if entry.voided?), entry.id ]
      end
    end
  end

  # A Family, Fund, Event or :outside as statements name it.
  def self.owner_name(owner)
    case owner
    when :outside, nil then "Outside the pack"
    when Family then "Scout Account: #{owner.name}"
    when Fund then "Fund: #{owner.name}"
    when Event then "Event Account: #{owner.title}"
    end
  end

  # Entries for a page of credit lines, loading partners and account owners in a few queries.
  def self.load(credits)
    credits = credits.to_a
    debits = DoubleEntry::Line.where(id: credits.map(&:partner_id)).index_by(&:id)
    entries = credits.map { |credit| new(credit, debits.fetch(credit.partner_id)) }
    owners = OwnerCache.new(entries.flat_map { |entry| [ entry.credit, entry.debit ] })
    entries.each { |entry| entry.owners = owners }
  end

  # A ledger account for an account reference as LedgerTransaction uses them: "outside", "family:1", "fund:2", "event:3".
  def self.account_for(reference)
    case reference.to_s
    when LedgerTransaction::OUTSIDE then Ledger.external
    when /\A(family|fund|event):(\d+)\z/ then Regexp.last_match(1).classify.constantize.find_by(id: Regexp.last_match(2))&.ledger_account
    end
  end

  def initialize(credit, debit)
    @credit = credit
    @debit = debit
    @date = credit.effective_date
    @amount = format("%.2f", credit.amount.abs.to_d)
    DETAILS.each { |field| public_send(:"#{field}=", metadata[field]) }
  end

  attr_writer :owners

  def id
    credit.id
  end

  def to_param
    id.to_s
  end

  def persisted?
    true
  end

  def self.model_name
    ActiveModel::Name.new(self, nil, "LedgerEntry")
  end

  # The day the money counts on: when it was recorded, unless backdated. Ledger lines keep their insertion
  # created_at, so the gem's running balances stay correct in id order.
  def effective_date
    credit.effective_date
  end

  # When the transfer was actually written to the ledger.
  def recorded_at
    credit.created_at
  end

  def money
    credit.amount.abs
  end

  def code
    credit.code
  end

  def metadata
    credit.metadata || {}
  end

  # A Family, Fund or Event, or :outside.
  def from_owner
    owners.owner(credit)
  end

  def to_owner
    owners.owner(debit)
  end

  def recorded_by
    Family.find_by(id: metadata["admin_id"]) if metadata["admin_id"]
  end

  def reconciled?
    reconcilable? && (ActiveModel::Type::Boolean.new.cast(reconciled) || false)
  end

  def reconcilable?
    RECONCILABLE_CODES.include?(code.to_sym)
  end

  # Marks this entry reconciled without touching its other details. False if it can't be.
  def mark_reconciled
    return false if read_only? || !reconcilable?
    return true if reconciled?

    write_metadata(metadata.merge("reconciled" => true))
    self.reconciled = true
  end

  def voided?
    metadata["voided_at"].present?
  end

  def voided_at
    Time.zone.parse(metadata["voided_at"]) if voided?
  end

  # The reversing entry that voided this one.
  def voided_by_id
    metadata["voided_by_id"]
  end

  # The entry this one reverses, when it is a void.
  def voids_id
    metadata["voids_id"]
  end

  def reversal?
    voids_id.present?
  end

  def read_only?
    voided? || reversal?
  end

  # Details and date change in place; a new amount voids this entry and records a replacement (see #replacement).
  def update(attributes)
    attributes = attributes.to_h.stringify_keys
    assign_attributes(attributes.slice("date", "amount", *DETAILS))
    return false unless valid?

    if new_money == money
      write_details
    else
      lock do
        void_in_lock(admin: nil, note: "Amount changed to #{new_money.format}")
        @replacement = self.class.record(new_money, from: credit.account, to: debit.account, code: code,
                                                    metadata: details_metadata.merge("admin_id" => metadata["admin_id"]),
                                                    effective_date: parsed_date || effective_date,
                                                    detail: credit.detail)
      end
    end
    true
  end

  # Records a reversing transfer and marks this entry voided. Returns false (with errors) if it can't be.
  # `note` (e.g. why it was voided) goes into the reversing entry's memo.
  def void(admin:, note: nil)
    errors.clear
    errors.add(:base, "This transaction is already voided") if voided?
    errors.add(:base, "This transaction is a void and can't be voided") if reversal?
    archived = [ from_owner, to_owner ].grep(Fund).select(&:archived?)
    archived.each { |fund| errors.add(:base, "#{fund.display_name} is archived: unarchive the fund first") }
    return false if errors.any?

    lock { void_in_lock(admin: admin, note: note) }
    true
  end

  # Records a transfer and returns its LedgerEntry, counting on `effective_date` when given (backdated), else today.
  # Call it with both accounts locked. `detail` (a record, e.g. a Receipt) is kept on both lines, so the record
  # can find its entries again.
  def self.record(money, from:, to:, code:, metadata:, effective_date: nil, detail: nil)
    # The gem returns the two lines it just wrote, so concurrent writers can't be mistaken for this transfer.
    credit, debit = DoubleEntry.transfer(money, from: from, to: to, code: code, metadata: metadata.compact, detail: detail)
    if effective_date && effective_date != credit.effective_date
      DoubleEntry::Line.where(id: [ credit.id, debit.id ]).update_all(effective_date: effective_date)
      credit.effective_date = debit.effective_date = effective_date
    end
    new(credit, debit)
  end

  private

  def owners
    @owners ||= OwnerCache.new([ credit, debit ])
  end

  def lock(&)
    DoubleEntry.lock_accounts(credit.account, debit.account, &)
  end

  def void_in_lock(admin:, note: nil)
    reversal = self.class.record(money, from: debit.account, to: credit.account, code: REVERSE_CODES.fetch(code),
                                        metadata: { "memo" => [ "Void", note, metadata["memo"] ].compact.join(": "),
                                                    "voids_id" => id, "admin_id" => admin&.id })
    write_metadata(metadata.merge("voided_at" => Time.current.iso8601, "voided_by_id" => reversal.id))
    reversal
  end

  def write_details
    write_metadata(metadata.except(*DETAILS).merge(details_metadata))
    new_date = parsed_date
    return if new_date.nil? || new_date == effective_date

    DoubleEntry::Line.where(id: [ credit.id, debit.id ]).update_all(effective_date: new_date)
    credit.effective_date = debit.effective_date = new_date
  end

  def write_metadata(new_metadata)
    DoubleEntry::Line.where(id: [ credit.id, debit.id ]).update_all(metadata: new_metadata)
    credit.metadata = debit.metadata = new_metadata
  end

  def details_metadata
    DETAILS.index_with { |field| public_send(field).presence }
           .merge("reconciled" => (true if reconciled?), "memo" => memo.to_s.strip.presence)
           .compact
  end

  def new_money
    Ledger.parse_dollars(amount)
  end

  def parsed_date
    date.is_a?(Date) ? date : Date.iso8601(date.to_s)
  rescue Date::Error
    nil
  end

  def date_is_valid
    errors.add(:date, "must be a date") if parsed_date.nil?
  end

  def amount_is_valid
    if new_money.nil?
      errors.add(:amount, "must be a dollar amount such as 25 or 25.50")
    elsif new_money.zero?
      errors.add(:amount, "must be greater than zero")
    end
  end

  def editable
    errors.add(:base, "A voided transaction can't be changed") if voided?
    errors.add(:base, "A void can't be changed") if reversal?
    return unless new_money && new_money != money

    [ from_owner, to_owner ].grep(Fund).select(&:archived?).each do |fund|
      errors.add(:amount, "can't change while #{fund.display_name} is archived")
    end
  end

  # Resolves lines' accounts to their Family, Fund or Event (or :outside) in one query per kind.
  class OwnerCache
    MODELS = { "family" => "Family", "fund" => "Fund", "event" => "Event" }.freeze

    def initialize(lines)
      ids = lines.group_by { |line| line[:account] }.transform_values { |group| group.map { |line| line.scope.to_i }.uniq }
      @records = ids.slice(*MODELS.keys).to_h do |kind, kind_ids|
        [ kind, MODELS.fetch(kind).constantize.where(id: kind_ids).index_by(&:id) ]
      end
    end

    def owner(line)
      return :outside unless MODELS.key?(line[:account])

      @records.dig(line[:account], line.scope.to_i)
    end
  end
end
