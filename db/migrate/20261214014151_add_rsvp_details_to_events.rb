class AddRsvpDetailsToEvents < ActiveRecord::Migration[8.1]
  def up
    add_column :events, :rsvp_ready, :boolean, default: false, null: false
    add_column :events, :packing_list_url, :string
    add_reference :events, :contact, foreign_key: { to_table: :people, on_delete: :nullify }
    # Events that already exist were taking RSVPs; keep them open. Only new events start not ready.
    execute "UPDATE events SET rsvp_ready = TRUE"
  end

  def down
    remove_reference :events, :contact, foreign_key: { to_table: :people }
    remove_column :events, :packing_list_url
    remove_column :events, :rsvp_ready
  end
end
