class AddHiddenFromLoginListToFamilies < ActiveRecord::Migration[8.1]
  # Families that opt out of the login page's family list (and so of emailed-code sign-in).
  def change
    add_column :families, :hidden_from_login_list, :boolean, default: false, null: false
  end
end
