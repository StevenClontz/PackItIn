class AddEffectiveDateToDoubleEntryLines < ActiveRecord::Migration[8.1]
  # The day a ledger line counts on, so backdating no longer rewrites created_at (whose running balances are
  # only valid in insertion order). Existing backdated lines already hold the backdated day in created_at.
  class Line < ActiveRecord::Base
    self.table_name = "double_entry_lines"
  end

  def up
    add_column :double_entry_lines, :effective_date, :date
    Line.reset_column_information
    Line.find_each { |line| line.update_column(:effective_date, line.created_at.in_time_zone.to_date) }
    change_column_null :double_entry_lines, :effective_date, false
  end

  def down
    remove_column :double_entry_lines, :effective_date
  end
end
