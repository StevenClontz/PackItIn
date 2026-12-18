# Featured events get a full card in event listings; the rest get a single line.
class AddFeaturedToEvents < ActiveRecord::Migration[8.1]
  def up
    add_column :events, :featured, :boolean, default: false, null: false
    # Every event had a card until now; keep it that way, except for recurring ones (den meetings and the like).
    execute "UPDATE events SET featured = TRUE WHERE event_series_id IS NULL"
  end

  def down
    remove_column :events, :featured
  end
end
