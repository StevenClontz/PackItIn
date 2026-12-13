class AddRosterFieldsToPeople < ActiveRecord::Migration[8.1]
  def change
    change_table :people, bulk: true do |t|
      t.string :prefix
      t.string :middle_name
      t.string :suffix
      t.string :nickname
      t.integer :gender
      t.integer :age
      t.integer :grade
      # Scouting America records, as of the roster report they came from.
      t.string :syt_status
      t.date :syt_completed_on
      t.date :syt_expires_on
      t.string :registration_status
      t.date :registration_expires_on
      t.date :scouting_america_synced_on
    end
  end
end
