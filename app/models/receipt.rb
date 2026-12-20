# A family asking to be paid back for something it bought for the pack: photos or scans of the receipt, the amount
# and what it was for. An admin accepts or declines it, then reimburses an accepted receipt from a fund or an Event
# Account, either into the family's Scout Account (a :reimbursement transfer) or by paper check (a :withdrawal to
# outside the pack, with the check number).
#
# Whether a receipt has been reimbursed comes from the ledger, not a column: its transfer is recorded with the
# receipt as its `detail`, so voiding that transfer (from the ledger pages) makes the receipt payable again.
class Receipt < ApplicationRecord
  include CentsAttribute

  MAX_FILES = 10
  MAX_FILE_SIZE = 10.megabytes
  CONTENT_TYPES = %w[image/jpeg image/png image/gif image/webp image/heic image/heif application/pdf].freeze
  # How a receipt is paid back: into the Scout Account, or by paper check.
  METHODS = %w[account check].freeze

  belongs_to :family
  belongs_to :decided_by, class_name: "Family", optional: true
  has_many_attached :files

  enum :status, { pending: 0, accepted: 1, declined: 2 }

  cents_attribute :amount

  validates :purpose, presence: true, length: { maximum: 200 }
  validates :decision_note, length: { maximum: 500 }
  validates :amount_cents, numericality: { greater_than: 0, message: "must be greater than zero" }, allow_nil: true
  validates :amount_dollars, presence: true, if: -> { amount_cents.nil? }
  validate :files_are_acceptable

  scope :newest_first, -> { order(created_at: :desc, id: :desc) }

  # Accepted receipts not yet paid back (that is, with no unvoided reimbursement in the ledger).
  def self.awaiting_reimbursement
    accepted.where.not(id: reimbursement_credit_lines.select(:detail_id))
  end

  # The ids, as a set, of those of `receipts` that have been paid back, in one query.
  def self.reimbursed_ids(receipts)
    reimbursement_credit_lines.where(detail_id: receipts.map(&:id)).pluck(:detail_id).to_set
  end

  # The credit line of every reimbursement still standing (not voided).
  def self.reimbursement_credit_lines
    DoubleEntry::Line.where(detail_type: name).where("amount < 0")
                     .where("json_extract(metadata, '$.voided_at') IS NULL")
  end

  # [[label, value], ...] of the accounts a reimbursement can come from: active funds and Event Accounts, with balances.
  def self.source_options(include: [])
    LedgerTransaction.fund_options + LedgerTransaction.event_options(include: include)
  end

  # The transfer that paid this receipt back, or nil (also when it was voided).
  def reimbursement_entry
    return unless persisted?

    line = self.class.reimbursement_credit_lines.where(detail_id: id).order(id: :desc).first
    LedgerEntry.find(line.id) if line
  end

  def reimbursed?
    reimbursement_entry.present?
  end

  # Pending, Declined, Accepted (not yet paid back) or Reimbursed.
  def display_status
    if accepted? && reimbursed? then "Reimbursed"
    else status.humanize
    end
  end

  # A receipt can be changed or deleted (by an admin; families only while pending) until it's reimbursed.
  # Its ledger transfer points at it, so void that transfer first.
  def editable?
    !reimbursed?
  end

  # Admins can change their minds: a declined receipt can be accepted, and any receipt not yet reimbursed can be
  # declined or reopened (back to pending, which also lets its family edit it again).
  def accept(admin)
    return fail_with("This receipt is already accepted") if accepted?

    update(status: :accepted, decided_by: admin, decided_at: Time.current, decision_note: nil)
  end

  def decline(admin, note: nil)
    return fail_with("A reimbursed receipt can't be declined") if reimbursed?
    return fail_with("This receipt is already declined") if declined?

    update(status: :declined, decided_by: admin, decided_at: Time.current, decision_note: note.to_s.strip.presence)
  end

  def reopen
    return fail_with("A reimbursed receipt can't be reopened") if reimbursed?
    return fail_with("This receipt is already pending") if pending?

    update(status: :pending, decided_by: nil, decided_at: nil, decision_note: nil)
  end

  # Pays back an accepted receipt from `from` ("fund:<id>" or "event:<id>"): `method` "account" credits the Scout
  # Account; "check" records a check written to the family. Returns false (with errors) when it can't.
  def reimburse(admin:, from:, method:, check_number: nil, date: nil)
    errors.clear
    source = reimbursement_source(from)
    errors.add(:base, "Only an accepted receipt can be reimbursed") unless accepted?
    errors.add(:base, "Choose how to reimburse") unless METHODS.include?(method.to_s)
    errors.add(:base, "Enter the check number") if method.to_s == "check" && check_number.to_s.strip.blank?
    errors.add(:base, "Enter a valid date") if date.present? && parse_date(date).nil?
    return false if errors.any?

    from_account = source.ledger_account
    to_account = method.to_s == "check" ? Ledger.external : family.ledger_account
    recorded = false
    DoubleEntry.lock_accounts(from_account, to_account) do
      # Checked inside the lock, so a double submit can't pay twice.
      next if reimbursed?

      LedgerEntry.record(amount, from: from_account, to: to_account, code: method.to_s == "check" ? :withdrawal : :reimbursement,
                                 metadata: reimbursement_metadata(admin, method.to_s, check_number), at: recorded_at(date), detail: self)
      recorded = true
    end
    fail_with("This receipt was already reimbursed") unless recorded
    recorded
  rescue DoubleEntry::DoubleEntryError => error
    fail_with("The reimbursement couldn't be recorded (#{error.class.name.demodulize})")
  end

  private

  def fail_with(message)
    errors.add(:base, message)
    false
  end

  # An active fund or an event, or nil (with an error).
  def reimbursement_source(reference)
    source = case reference.to_s
    when /\Afund:(\d+)\z/ then Fund.find_by(id: $1)
    when /\Aevent:(\d+)\z/ then Event.find_by(id: $1)
    end
    if source.nil?
      errors.add(:base, "Choose a fund or Event Account to reimburse from")
    elsif source.is_a?(Fund) && source.archived?
      errors.add(:base, "#{source.display_name} is archived")
    elsif source.is_a?(Event) && !source.event_account?
      errors.add(:base, "#{source.title} is a recurring event, which has no Event Account")
    end
    source
  end

  def reimbursement_metadata(admin, method, check_number)
    metadata = { "memo" => "Reimbursement: #{purpose}".truncate(200), "admin_id" => admin&.id }
    return metadata unless method == "check"

    metadata.merge("tender_type" => "Check", "payee" => family.name, "check_number" => check_number.to_s.strip)
  end

  # Like LedgerTransaction: a past date backdates to the start of that day; today (or blank) means now.
  def recorded_at(date)
    day = parse_date(date)
    day.beginning_of_day.in_time_zone if day && day != Time.zone.today
  end

  def parse_date(date)
    return date if date.is_a?(Date)

    Date.iso8601(date.to_s) if date.present?
  rescue Date::Error
    nil
  end

  def files_are_acceptable
    errors.add(:files, "must include at least one photo or scan of the receipt") unless files.attached?
    errors.add(:files, "can't be more than #{MAX_FILES}") if files.size > MAX_FILES
    files.each do |file|
      next unless file.blob

      unless CONTENT_TYPES.include?(file.blob.content_type)
        errors.add(:files, "must be photos or PDFs (#{file.blob.filename} isn't)")
      end
      if file.blob.byte_size > MAX_FILE_SIZE
        errors.add(:files, "must each be under #{MAX_FILE_SIZE / 1.megabyte} MB (#{file.blob.filename} is too big)")
      end
    end
  end
end
