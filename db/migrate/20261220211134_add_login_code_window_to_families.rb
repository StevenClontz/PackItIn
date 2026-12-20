class AddLoginCodeWindowToFamilies < ActiveRecord::Migration[8.1]
  # Per-family limits on emailed sign-in that rotating IPs can't get around (see Family::LOGIN_CODE_WINDOW).
  def change
    add_column :families, :login_code_window_started_at, :datetime
    add_column :families, :login_codes_sent_in_window, :integer, default: 0, null: false
    add_column :families, :login_code_failures_in_window, :integer, default: 0, null: false
  end
end
