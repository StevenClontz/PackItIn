# Marks funds the app itself relies on (the Online Payments fund), so they can be found after a rename and
# can't be archived or deleted.
class AddSystemKeyToFunds < ActiveRecord::Migration[8.1]
  def change
    add_column :funds, :system_key, :string
    add_index :funds, :system_key, unique: true
  end
end
