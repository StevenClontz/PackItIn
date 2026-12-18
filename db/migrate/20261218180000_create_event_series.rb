# A recurring event is a series of ordinary events, one per date, every `interval_weeks` until `until_on`.
class CreateEventSeries < ActiveRecord::Migration[8.1]
  def change
    create_table :event_series do |t|
      t.integer :interval_weeks, null: false
      t.date :until_on, null: false
      t.timestamps
    end
    add_reference :events, :event_series, foreign_key: true
  end
end
