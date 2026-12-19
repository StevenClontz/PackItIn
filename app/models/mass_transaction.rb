# One charge or credit applied to many Scout Accounts at once, e.g. dues of $200 per active youth.
#
# A charge moves money from each chosen family's Scout Account into a fund or Event Account (the counterparty);
# a credit moves it the other way. Each family's amount is the rate times its count on the basis: 1 per family,
# its active members (active den scouts and active unit leaders, Person.active_members), or its active youth
# (active den scouts). Every transfer is recorded with this record as its ledger `detail`, so the batch can find
# its entries again and void them together; each entry can also be voided or edited on its own.
class MassTransaction < ApplicationRecord
  include CentsAttribute

  DIRECTIONS = %w[charge credit].freeze
  BASES = %w[family member youth].freeze

  # A family's share of the batch: how many it counts on the basis, and what that comes to.
  Line = Data.define(:family, :count, :amount)

  belongs_to :admin, class_name: "Family", optional: true

  cents_attribute :rate

  validates :direction, inclusion: { in: DIRECTIONS, message: "must be charge or credit" }
  validates :basis, inclusion: { in: BASES, message: "must be per family, per active member or per active youth" }
  validates :rate_dollars, presence: true, if: -> { rate_cents.nil? }
  validates :rate_cents, numericality: { greater_than: 0, message: "must be greater than zero" }, allow_nil: true
  validates :recorded_on, presence: { message: "must be a date" }
  validates :memo, length: { maximum: 200 }
  validate :counterparty_is_valid

  scope :newest_first, -> { order(id: :desc) }

  # [[label, value], ...] of the accounts a batch can charge into or credit from: active funds and Event Accounts.
  def self.counterparty_options(include: [])
    LedgerTransaction.fund_options + LedgerTransaction.event_options(include: include)
  end

  # The credit line of every entry of these batches still standing (not voided); a replacement for a changed
  # amount keeps its batch, and voids carry no batch.
  def self.standing_credit_lines
    DoubleEntry::Line.where(detail_type: name).where("amount < 0").where("json_extract(metadata, '$.voided_at') IS NULL")
  end

  # { batch id => [standing entries, standing total] } for a page of batches, in one query.
  def self.standing_totals(batches)
    standing_credit_lines.where(detail_id: batches.map(&:id)).group(:detail_id).pluck(:detail_id, Arel.sql("COUNT(*)"), Arel.sql("SUM(amount)"))
                         .to_h { |id, count, cents| [ id, [ count, Money.new(-cents) ] ] }
  end

  def self.basis_label(basis)
    { "family" => "per family", "member" => "per active member", "youth" => "per active youth" }.fetch(basis.to_s, basis.to_s)
  end

  def charge?
    direction == "charge"
  end

  # The Fund or Event on the other side of every transfer, or nil.
  def counterparty_record
    case counterparty.to_s
    when /\Afund:(\d+)\z/ then Fund.find_by(id: $1)
    when /\Aevent:(\d+)\z/ then Event.find_by(id: $1)
    end
  end

  def basis_label
    self.class.basis_label(basis)
  end

  # "$200.00 per active youth".
  def rate_label
    "#{rate&.format} #{basis_label}"
  end

  # Every family the batch could apply to: active families with at least one person counted on the basis, by name.
  def eligible_lines
    lines_for(Family.active)
  end

  # The lines for the chosen families, among the eligible ones (so a family gone inactive since the preview is skipped).
  def lines_for_ids(family_ids)
    ids = Array(family_ids).map(&:to_i)
    eligible_lines.select { |line| ids.include?(line.family.id) }
  end

  # Saves the batch and records one transfer per chosen family, all or nothing. Returns false (with errors) if it can't.
  def record(family_ids:)
    lines = valid? ? lines_for_ids(family_ids) : []
    errors.add(:base, "Choose at least one family") if errors.none? && lines.empty?
    return false if errors.any?

    party = counterparty_record.ledger_account
    DoubleEntry.lock_accounts(party, *lines.map { |line| line.family.ledger_account }) do
      save!
      lines.each do |line|
        family_account = line.family.ledger_account
        from, to = charge? ? [ family_account, party ] : [ party, family_account ]
        LedgerEntry.record(line.amount, from: from, to: to, code: :transfer, metadata: line_metadata(line), at: recorded_at, detail: self)
      end
    end
    true
  rescue DoubleEntry::DoubleEntryError => error
    errors.add(:base, "The transactions couldn't be recorded (#{error.class.name.demodulize})")
    false
  end

  # Every entry the batch recorded (voided ones too), oldest first.
  def entries
    return [] unless persisted?

    LedgerEntry.load(DoubleEntry::Line.where(detail_type: self.class.name, detail_id: id).where("amount < 0").order(:id))
  end

  def standing_entries
    entries.reject(&:voided?)
  end

  def voided?
    voided_at.present?
  end

  # Voids every entry still standing, all or nothing. Returns false (with errors) if it can't.
  def void(admin:)
    standing = standing_entries
    errors.add(:base, "This batch has nothing left to void") if standing.empty?
    party = counterparty_record
    errors.add(:base, "#{party.display_name} is archived: unarchive the fund first") if party.is_a?(Fund) && party.archived?
    return false if errors.any?

    accounts = standing.flat_map { |entry| [ entry.credit.account, entry.debit.account ] }.uniq
    DoubleEntry.lock_accounts(*accounts) do
      standing.each do |entry|
        raise DoubleEntry::DoubleEntryError, entry.errors.full_messages.to_sentence unless entry.void(admin: admin, note: "batch voided")
      end
      update!(voided_at: Time.current)
    end
    true
  rescue DoubleEntry::DoubleEntryError => error
    errors.add(:base, "The batch couldn't be voided (#{error.message.presence || error.class.name.demodulize})")
    false
  end

  private

  def lines_for(families)
    families.includes(people: :leaderships).order(:name).filter_map do |family|
      count = count_for(family)
      Line.new(family, count, rate * count) if count.positive? && rate
    end
  end

  def count_for(family)
    case basis
    when "family" then 1
    when "member" then family.people.count(&:active_member?)
    when "youth" then family.people.count { |person| person.active? && person.den_scout? }
    else 0
    end
  end

  # "Dues (2 youth × $200.00)": the batch memo, with how the family's amount was worked out.
  def line_metadata(line)
    breakdown = case basis
    when "member" then "#{line.count} #{'member'.pluralize(line.count)} × #{rate.format}"
    when "youth" then "#{line.count} youth × #{rate.format}"
    end
    label = memo.to_s.strip.presence || (charge? ? "Mass charge" : "Mass credit")
    { "memo" => [ label, ("(#{breakdown})" if breakdown) ].compact.join(" "), "admin_id" => admin&.id }
  end

  # A past date backdates the transfers to the start of that day; today means now.
  def recorded_at
    recorded_on.beginning_of_day.in_time_zone if recorded_on && recorded_on != Time.zone.today
  end

  def counterparty_is_valid
    party = counterparty_record
    if party.nil?
      errors.add(:counterparty, "must be a fund or an Event Account")
    elsif party.is_a?(Fund) && party.archived?
      errors.add(:counterparty, "is an archived fund")
    elsif party.is_a?(Event) && !party.event_account?
      errors.add(:counterparty, "is a recurring event, which has no Event Account")
    end
  end
end
