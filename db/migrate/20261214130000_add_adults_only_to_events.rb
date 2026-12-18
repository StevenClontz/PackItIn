class AddAdultsOnlyToEvents < ActiveRecord::Migration[8.1]
  def change
    add_column :events, :adults_only, :boolean, default: false, null: false
  end
end
