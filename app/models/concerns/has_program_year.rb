# Choosing a record's program year by start year, as the program year <select>s do (ProgramYear.select_options):
# an existing year, or a new one that belongs_to saves along with the record. Only the years the select offers
# are accepted; anything else clears the program year.
module HasProgramYear
  extend ActiveSupport::Concern

  def program_year_start_year
    program_year&.start_year
  end

  def program_year_start_year=(value)
    start_year = value.presence&.to_i
    self.program_year = (ProgramYear.find_or_initialize_by(start_year: start_year) if start_year && ProgramYear.selectable_start_years.include?(start_year))
  end
end
