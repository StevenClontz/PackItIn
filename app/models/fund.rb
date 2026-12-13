# A pack account (e.g. "General", "Campout Fund") that admins create as needed.
class Fund < ApplicationRecord
  include HasLedgerAccount

  validates :name, presence: true, uniqueness: { case_sensitive: false }
  validate :archivable, if: -> { archived_at_changed? && archived? }
  validate :read_only_while_archived, on: :update

  # An archived fund is read-only: it keeps its history but can't be edited, deleted or used in a
  # transaction (see LedgerTransaction). Only a fund with a $0 balance can be archived.
  scope :active, -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }

  before_destroy :ensure_not_archived, prepend: true

  def archived?
    archived_at.present?
  end

  def archive
    update(archived_at: Time.current)
  end

  def unarchive
    update(archived_at: nil)
  end

  private

  def archivable
    errors.add(:base, "#{name} can only be archived with a $0.00 balance") unless balance.zero?
  end

  # Archiving or unarchiving is the only change allowed while archived.
  def read_only_while_archived
    return unless archived_at_was.present? && archived? && (changed - %w[archived_at updated_at]).any?

    errors.add(:base, "#{name_was} is archived and can't be changed")
  end

  def ensure_not_archived
    return unless archived?

    errors.add(:base, "#{name} is archived and can't be deleted")
    throw :abort
  end
end
