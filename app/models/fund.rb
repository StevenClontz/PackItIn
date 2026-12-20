# A pack account (e.g. "General", "Campout Fund") that admins create as needed. A fund can belong to a
# program year ("Campout Fund" for 2026-2027), or to none, for pack-wide funds like "General".
class Fund < ApplicationRecord
  include HasLedgerAccount
  include HasProgramYear

  belongs_to :program_year, optional: true

  # Unique within a program year, or among pack-wide funds. A program year not saved yet (chosen in the form, saved
  # with the fund) has no funds to clash with.
  validates :name, presence: true
  validates :name, uniqueness: { scope: :program_year_id, case_sensitive: false }, unless: -> { program_year&.new_record? }
  validate :archivable, if: -> { archived_at_changed? && archived? }
  validate :read_only_while_archived, on: :update

  # An archived fund is read-only: it keeps its history but can't be edited, deleted or used in a
  # transaction (see LedgerTransaction). Only a fund with a $0 balance can be archived.
  scope :active, -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }

  ONLINE_PAYMENTS = "online_payments".freeze

  # Where Stripe payments come from: a Scout Account paid by Stripe is credited from this fund, which goes negative
  # until an admin records the money Stripe actually pays out as a deposit into it (see OnlinePayment).
  # Created on first use; admins may rename it, but it can't be archived or deleted.
  def self.online_payments
    find_or_create_by!(system_key: ONLINE_PAYMENTS) do |fund|
      fund.name = "Online Payments"
      fund.description = "Card payments families make through Stripe. Record Stripe payouts as deposits into this fund."
    end
  end

  before_destroy :ensure_deletable, prepend: true

  # "Campout Fund (2026-2027)", or just the name for a pack-wide fund: how funds are named outside their own pages.
  def display_name
    program_year ? "#{name} (#{program_year.name})" : name
  end

  def ledger_account_name
    display_name
  end

  def archived?
    archived_at.present?
  end

  # A fund the app itself uses (the Online Payments fund).
  def system?
    system_key.present?
  end

  def archive
    update(archived_at: Time.current)
  end

  def unarchive
    update(archived_at: nil)
  end

  private

  def archivable
    errors.add(:base, "#{name} is used by the app and can't be archived") if system?
    errors.add(:base, "#{name} can only be archived with a $0.00 balance") unless balance.zero?
  end

  # Archiving or unarchiving is the only change allowed while archived.
  def read_only_while_archived
    return unless archived_at_was.present? && archived? && (changed - %w[archived_at updated_at]).any?

    errors.add(:base, "#{name_was} is archived and can't be changed")
  end

  def ensure_deletable
    if archived?
      errors.add(:base, "#{name} is archived and can't be deleted")
    elsif system?
      errors.add(:base, "#{name} is used by the app and can't be deleted")
    else
      return
    end
    throw :abort
  end
end
