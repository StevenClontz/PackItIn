class AddLocationAndMapsLinkToEvents < ActiveRecord::Migration[8.1]
  def change
    add_column :events, :location, :string
    add_column :events, :maps_link, :string
  end
end
