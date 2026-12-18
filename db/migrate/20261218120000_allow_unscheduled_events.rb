# An event with neither a start nor an end time is unscheduled: listed, but not yet taking RSVPs.
class AllowUnscheduledEvents < ActiveRecord::Migration[8.1]
  def change
    change_column_null :events, :starts_at, true
    change_column_null :events, :ends_at, true
  end
end
