# The pack's program year, August 1 through July 31, named for its two calendar years ("2026-2027").
# Every event belongs to one; a fund may (pack-wide funds don't). Years are created as they're needed.
class ProgramYear < ApplicationRecord
  START_MONTH = 8 # August

  has_many :events, dependent: :restrict_with_error
  has_many :funds, dependent: :restrict_with_error

  validates :start_year, presence: true, uniqueness: true, numericality: { only_integer: true, in: 2000..2100 }

  scope :by_newest, -> { order(start_year: :desc) }

  # The calendar year in which the program year containing `time` began (2026 for any time in 2026-2027).
  def self.start_year_for(time)
    time = time.in_time_zone
    time.month >= START_MONTH ? time.year : time.year - 1
  end

  def self.for(time)
    find_or_create_by!(start_year: start_year_for(time))
  end

  def self.current
    self.for(Time.current)
  end

  # For the program year <select>s: every year on file, plus the current and next years, newest first. Years not
  # on file yet are unsaved, so showing a form never creates one; saving a record into one does (HasProgramYear).
  def self.selectable
    years = by_newest.to_a
    this_year = start_year_for(Time.current)
    missing = [ this_year, this_year + 1 ] - years.map(&:start_year)
    (years + missing.map { |start_year| new(start_year: start_year) }).sort_by { |year| -year.start_year }
  end

  def self.selectable_start_years
    selectable.map(&:start_year).to_set
  end

  # [[name, start_year], ...] for a <select> of :program_year_start_year (see HasProgramYear).
  def self.select_options
    selectable.map { |year| [ year.name, year.start_year ] }
  end

  # Midnight August 1, Central Time.
  def starts_at
    Time.zone.local(start_year, START_MONTH, 1)
  end

  # Midnight the following August 1 (exclusive).
  def ends_at
    starts_at + 1.year
  end

  # July 31 of the following year.
  def last_day
    (ends_at - 1.day).to_date
  end

  def covers?(time)
    time.in_time_zone >= starts_at && time.in_time_zone < ends_at
  end

  def current?
    start_year == self.class.start_year_for(Time.current)
  end

  # "Aug 1, 2026 to Jul 31, 2027"
  def date_range
    "#{starts_at.strftime('%b %-d, %Y')} to #{last_day.strftime('%b %-d, %Y')}"
  end

  def name
    "#{start_year}-#{start_year + 1}"
  end
  alias_method :to_s, :name
end
