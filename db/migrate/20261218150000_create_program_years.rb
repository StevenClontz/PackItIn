# Program years run August 1 through July 31. Every event belongs to one; a fund may (pack-wide funds don't).
class CreateProgramYears < ActiveRecord::Migration[8.1]
  # Lightweight models so the migration doesn't depend on the app's.
  class MigrationProgramYear < ActiveRecord::Base
    self.table_name = "program_years"
  end

  class MigrationEvent < ActiveRecord::Base
    self.table_name = "events"
  end

  def up
    create_table :program_years do |t|
      t.integer :start_year, null: false
      t.timestamps
    end
    add_index :program_years, :start_year, unique: true

    add_reference :events, :program_year, foreign_key: true
    add_reference :funds, :program_year, foreign_key: true
    remove_index :funds, :name
    add_index :funds, %i[program_year_id name], unique: true

    # A scheduled event belongs to the year its start falls in (August 1 cutoff); an unscheduled one to the current year.
    start_year_for = ->(time) { time = time.in_time_zone; time.month >= 8 ? time.year : time.year - 1 }
    MigrationEvent.reset_column_information
    MigrationEvent.find_each do |event|
      start_year = start_year_for.call(event.starts_at || Time.current)
      year = MigrationProgramYear.find_or_create_by!(start_year: start_year)
      event.update_columns(program_year_id: year.id)
    end

    change_column_null :events, :program_year_id, false
  end

  def down
    remove_index :funds, %i[program_year_id name]
    add_index :funds, :name, unique: true
    remove_reference :funds, :program_year, foreign_key: true
    remove_reference :events, :program_year, foreign_key: true
    drop_table :program_years
  end
end
