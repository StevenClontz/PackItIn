require "test_helper"

class ProgramYearTest < ActiveSupport::TestCase
  test "program years start August 1, Central Time" do
    assert_equal 2025, ProgramYear.start_year_for(Time.zone.local(2026, 7, 31, 23, 59))
    assert_equal 2026, ProgramYear.start_year_for(Time.zone.local(2026, 8, 1, 0, 0))
    assert_equal 2026, ProgramYear.start_year_for(Time.zone.local(2027, 1, 15))
    # 4:30 UTC on Aug 1 is still July 31 in Central Time.
    assert_equal 2025, ProgramYear.start_year_for(Time.utc(2026, 8, 1, 4, 30))
  end

  test "named for both calendar years, with its date range" do
    year = ProgramYear.new(start_year: 2026)
    assert_equal "2026-2027", year.name
    assert_equal "2026-2027", year.to_s
    assert_equal "Aug 1, 2026 to Jul 31, 2027", year.date_range
  end

  test "covers August 1 through July 31" do
    year = ProgramYear.new(start_year: 2026)
    assert year.covers?(Time.zone.local(2026, 8, 1))
    assert year.covers?(Time.zone.local(2027, 7, 31, 23, 59))
    assert_not year.covers?(Time.zone.local(2026, 7, 31, 23, 59))
    assert_not year.covers?(Time.zone.local(2027, 8, 1))
  end

  test "for and current find or create the year" do
    travel_to Time.zone.local(2031, 9, 1) do
      assert_difference "ProgramYear.count", 1 do
        assert_equal 2031, ProgramYear.current.start_year
        assert_equal ProgramYear.current, ProgramYear.for(Time.zone.local(2032, 7, 1))
      end
      assert ProgramYear.current.current?
    end
  end

  test "selectable offers this year and next, newest first, without creating them" do
    travel_to Time.zone.local(2031, 9, 1) do
      assert_no_difference "ProgramYear.count" do
        years = ProgramYear.selectable
        assert_equal [ 2032, 2031 ], years.first(2).map(&:start_year)
        assert years.first(2).all?(&:new_record?)
        assert_equal years.map(&:start_year).sort.reverse, years.map(&:start_year)
        assert_equal [ "2032-2033", 2032 ], ProgramYear.select_options.first
      end
    end
  end

  test "start years are unique and sensible" do
    assert_not ProgramYear.new(start_year: program_years(:"y#{ProgramYear.start_year_for(Time.current)}").start_year).valid?
    assert_not ProgramYear.new(start_year: nil).valid?
    assert_not ProgramYear.new(start_year: 1999).valid?
  end

  test "a year with events or funds can't be deleted" do
    year = events(:pack_meeting).program_year
    assert_not year.destroy
    assert_match "Cannot delete record because dependent events exist", year.errors.full_messages.to_sentence
  end
end
