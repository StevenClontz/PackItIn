class AddArchivedAtToFunds < ActiveRecord::Migration[8.1]
  def change
    add_column :funds, :archived_at, :datetime
  end
end
