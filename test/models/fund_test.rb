require "test_helper"

class FundTest < ActiveSupport::TestCase
  test "valid with a name" do
    assert Fund.new(name: "Popcorn").valid?
  end

  test "requires a name" do
    fund = Fund.new(name: "")
    assert_not fund.valid?
    assert_includes fund.errors[:name], "can't be blank"
  end

  test "name must be unique, ignoring case" do
    fund = Fund.new(name: funds(:general).name.upcase)
    assert_not fund.valid?
    assert_includes fund.errors[:name], "has already been taken"
  end

  test "a fund may belong to a program year, or none (pack-wide)" do
    assert_nil funds(:general).program_year
    assert_equal ProgramYear.current, funds(:campout).program_year
    assert Fund.new(name: "Popcorn", program_year: ProgramYear.current).valid?
  end

  test "names are unique within a program year, or among pack-wide funds" do
    this_year = funds(:campout).program_year
    next_year = ProgramYear.find_or_create_by!(start_year: this_year.start_year + 1)

    assert_not Fund.new(name: "campout fund", program_year: this_year).valid?
    assert Fund.new(name: "Campout Fund", program_year: next_year).valid?, "a new year can reuse the name"
    assert Fund.new(name: "Campout Fund").valid?, "so can a pack-wide fund"
    assert_not Fund.new(name: "General", program_year: nil).valid?
    assert Fund.new(name: "General", program_year: this_year).valid?
  end

  test "display name includes the program year, if any" do
    assert_equal "General", funds(:general).display_name
    assert_equal "Campout Fund (#{funds(:campout).program_year.name})", funds(:campout).display_name
  end

  test "description is optional" do
    assert Fund.new(name: "Popcorn", description: nil).valid?
  end

  test "a new fund has a zero balance and no activity" do
    assert_equal Money.new(0), funds(:general).balance
    assert_not funds(:general).ledger_activity?
    assert_empty funds(:general).ledger_lines
  end

  test "balance follows the ledger" do
    transact from: :outside, to: funds(:general), dollars: "125.50"
    assert_equal Money.new(125_50), funds(:general).balance
  end

  test "a fund with no activity can be destroyed" do
    assert_difference "Fund.count", -1 do
      assert funds(:general).destroy
    end
  end

  test "a fund with activity can't be destroyed" do
    transact from: :outside, to: funds(:general), dollars: 10

    assert_no_difference "Fund.count" do
      assert_not funds(:general).destroy
    end
    assert_includes funds(:general).errors.full_messages, "General has account activity and can't be deleted"
    assert_equal Money.new(10_00), funds(:general).reload.balance
  end

  test "an unsaved fund has a zero balance" do
    assert_equal Money.new(0), Fund.new(name: "Popcorn").balance
  end

  test "a fund with a $0 balance can be archived and unarchived" do
    fund = funds(:general)
    transact from: :outside, to: fund, dollars: 10
    transact from: fund, to: :outside, dollars: 10

    assert fund.archive
    assert fund.archived?
    assert_includes Fund.archived, fund
    assert_not_includes Fund.active, fund

    assert fund.unarchive
    assert_not fund.reload.archived?
  end

  test "a fund with money in it can't be archived" do
    fund = funds(:general)
    transact from: :outside, to: fund, dollars: 10

    assert_not fund.archive
    assert_includes fund.errors.full_messages, "General can only be archived with a $0.00 balance"
    assert_not fund.reload.archived?
  end

  test "an archived fund is read-only" do
    fund = funds(:general)
    fund.archive

    assert_not fund.update(name: "Renamed")
    assert_includes fund.errors.full_messages, "General is archived and can't be changed"

    assert_no_difference "Fund.count" do
      assert_not fund.reload.destroy
    end
    assert_includes fund.errors.full_messages, "General is archived and can't be deleted"
  end

  test "an archived fund can't be used in a transaction" do
    fund = funds(:general)
    fund.archive

    deposit = LedgerTransaction.new(from: "outside", to: ledger_ref(fund), amount: "5")
    assert_not deposit.save
    assert_includes deposit.errors[:to], "is an archived fund"

    withdrawal = LedgerTransaction.new(from: ledger_ref(fund), to: "outside", amount: "5")
    assert_not withdrawal.valid?
    assert_includes withdrawal.errors[:from], "is an archived fund"
    assert_equal Money.new(0), fund.balance
  end
end
