class CreateVolunteerRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :volunteer_requests do |t|
      t.references :event, null: false, foreign_key: true
      t.string :name, null: false
      t.text :description
      # nil means any number of volunteers.
      t.integer :slots

      t.timestamps
    end
    add_index :volunteer_requests, %i[event_id name], unique: true

    create_table :volunteer_signups do |t|
      t.references :volunteer_request, null: false, foreign_key: true
      t.references :person, null: false, foreign_key: true
      t.text :notes

      t.timestamps
    end
    add_index :volunteer_signups, %i[volunteer_request_id person_id], unique: true
  end
end
