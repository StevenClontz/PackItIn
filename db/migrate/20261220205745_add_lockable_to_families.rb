class AddLockableToFamilies < ActiveRecord::Migration[8.1]
  # Devise :lockable with time-based unlocking only (no unlock_token: there is no unlock email).
  def change
    add_column :families, :failed_attempts, :integer, default: 0, null: false
    add_column :families, :locked_at, :datetime
  end
end
