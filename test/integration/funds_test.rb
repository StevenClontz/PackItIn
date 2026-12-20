require "test_helper"

class FundsTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def assert_denied
    assert_redirected_to root_path
    follow_redirect!
    assert_match "not authorized", response.body
  end

  # --- guests ---

  test "guests are sent to sign in" do
    [ funds_path, fund_path(funds(:general)), new_fund_path, edit_fund_path(funds(:general)) ].each do |path|
      get path
      assert_redirected_to new_family_session_path, "GET #{path}"
    end

    assert_no_difference "Fund.count" do
      post funds_path, params: { fund: { name: "Sneaky" } }
      delete fund_path(funds(:general))
    end
  end

  # --- non-admins can't read funds at all ---

  test "a non-admin family can't see the funds index or a fund's page" do
    transact from: :outside, to: funds(:general), dollars: "250.00"
    sign_in_as "examplefamily"

    get funds_path
    assert_denied

    get fund_path(funds(:general))
    assert_denied
  end

  test "non-admin families can't create, edit or delete funds" do
    sign_in_as "examplefamily"

    get new_fund_path
    assert_denied
    get edit_fund_path(funds(:general))
    assert_denied

    assert_no_difference "Fund.count" do
      post funds_path, params: { fund: { name: "Sneaky" } }
      assert_denied
      delete fund_path(funds(:general))
      assert_response :not_found
    end

    patch fund_path(funds(:general)), params: { fund: { name: "Hijacked" } }
    assert_denied
    assert_equal "General", funds(:general).reload.name
  end

  # --- admin ---

  test "admin sees every control" do
    sign_in_as "adminfamily"

    get funds_path
    assert_select "a", text: "New fund", count: 1
    assert_select "a", text: "New transaction", count: 1
    assert_select "a[href=?]", edit_fund_path(funds(:general)), text: "Edit"
    assert_select "button", text: "Delete", count: 0
  end

  test "a fund page offers a New transaction button into that fund, unless archived" do
    sign_in_as "adminfamily"

    get fund_path(funds(:general))
    assert_select "a[href=?]", new_ledger_transaction_path(to: ledger_ref(funds(:general))), text: "New transaction", count: 1

    funds(:general).update_column(:archived_at, Time.current)
    get fund_path(funds(:general))
    assert_select "a", text: "New transaction", count: 0
  end

  test "admin creates a fund" do
    sign_in_as "adminfamily"

    get new_fund_path
    assert_response :success

    assert_difference "Fund.count", 1 do
      post funds_path, params: { fund: { name: "Popcorn", description: "Sale proceeds" } }
    end
    fund = Fund.find_by!(name: "Popcorn")
    assert_redirected_to fund_path(fund)
    assert_equal "Sale proceeds", fund.description
    assert_equal Money.new(0), fund.balance
  end

  test "admin creates a fund for a program year" do
    sign_in_as "adminfamily"
    next_year = ProgramYear.find_or_create_by!(start_year: ProgramYear.current.start_year + 1)

    get new_fund_path
    assert_select "select[name=?]", "fund[program_year_start_year]" do
      assert_select "option[selected]", count: 0
      assert_select "option[value='']", "None (pack-wide)"
      assert_select "option[value=?]", next_year.start_year.to_s, next_year.name
    end

    post funds_path, params: { fund: { name: "Campout Fund", program_year_id: next_year.id } }
    fund = Fund.find_by!(name: "Campout Fund", program_year: next_year)
    follow_redirect!
    assert_match "#{next_year.name} program year", response.body

    get fund_path(funds(:general))
    assert_match "Pack-wide fund", response.body
  end

  test "fund forms don't create program years; saving a fund into a new one does" do
    next_start = ProgramYear.start_year_for(Time.current) + 1
    ProgramYear.where(start_year: next_start).destroy_all
    sign_in_as "adminfamily"

    assert_no_difference "ProgramYear.count" do
      get new_fund_path
      assert_select "option[value=?]", next_start.to_s
      get edit_fund_path(funds(:general))
    end

    assert_difference "ProgramYear.count", 1 do
      post funds_path, params: { fund: { name: "General", program_year_start_year: next_start } }
    end
    assert_equal next_start, Fund.find_by!(name: "General", program_year: ProgramYear.find_by!(start_year: next_start)).program_year.start_year

    post funds_path, params: { fund: { name: "Odd Year", program_year_start_year: 1990 } }
    assert_nil Fund.find_by!(name: "Odd Year").program_year, "a year the form doesn't offer makes it pack-wide"
  end

  test "the index lists pack-wide funds, then this and later years' funds, with earlier years tucked away" do
    this_year = ProgramYear.current
    last_year = ProgramYear.find_or_create_by!(start_year: this_year.start_year - 1)
    Fund.create!(name: "Old Popcorn", program_year: last_year)
    sign_in_as "adminfamily"

    get funds_path
    assert_select "details#funds_pack[open] summary h3", "Pack-wide funds"
    assert_select "details.program-year[open]#funds_#{this_year.name} summary h3", "#{this_year.name} funds"
    assert_select "details.program-year:not([open])#funds_#{last_year.name}" do
      assert_select "summary", /#{last_year.name} funds\s*\(1\)/
      assert_select "a", "Old Popcorn"
    end
    assert_select "details#scout_accounts[open] summary h3", "Scout Accounts"
    assert_select "details#event_accounts[open] summary h3", "Event Accounts"
    body = response.body
    assert body.index("Pack-wide funds") < body.index("#{this_year.name} funds")
    assert body.index("#{this_year.name} funds") < body.index("#{last_year.name} funds")
  end

  test "creating a fund with invalid data re-renders the form" do
    sign_in_as "adminfamily"

    assert_no_difference "Fund.count" do
      post funds_path, params: { fund: { name: "" } }
    end
    assert_response :unprocessable_entity
    assert_select "#error_explanation"

    assert_no_difference "Fund.count" do
      post funds_path, params: { fund: { name: "general" } }
    end
    assert_response :unprocessable_entity
  end

  test "admin renames a fund without disturbing its balance" do
    transact from: :outside, to: funds(:general), dollars: 75
    sign_in_as "adminfamily"

    get edit_fund_path(funds(:general))
    assert_response :success
    assert_select "input[name=?][value=?]", "fund[name]", "General"

    patch fund_path(funds(:general)), params: { fund: { name: "Pack General" } }
    assert_redirected_to fund_path(funds(:general))
    assert_equal "Pack General", funds(:general).reload.name
    assert_equal Money.new(75_00), funds(:general).balance
  end

  test "updating with invalid data re-renders the form" do
    sign_in_as "adminfamily"

    patch fund_path(funds(:general)), params: { fund: { name: "" } }
    assert_response :unprocessable_entity
    assert_equal "General", funds(:general).reload.name
  end

  test "admin can't delete a fund, only archive it" do
    sign_in_as "adminfamily"

    get fund_path(funds(:general))
    assert_select "button", text: "Delete", count: 0
    assert_select "form[action=?] button", archive_fund_path(funds(:general)), text: "Archive"

    assert_no_difference "Fund.count" do
      delete fund_path(funds(:general))
    end
    assert_response :not_found
  end

  # --- the three lists: funds, Scout Accounts, Event Accounts (admin-only) ---

  test "the index has Funds, Scout Accounts and Event Accounts lists" do
    sign_in_as "adminfamily"

    get funds_path
    assert_select "h2", "Funds"
    assert_select "h3", "Scout Accounts"
    assert_select "h3", "Event Accounts"
    assert_select "a[href=?]", fund_path(funds(:general)), text: "General"
  end

  test "an admin sees every family's Scout Account" do
    transact from: :outside, to: families(:two), dollars: 25
    sign_in_as "adminfamily"

    get funds_path
    Family.find_each do |family|
      assert_select "a[href=?]", family_account_path(family), text: family.name
    end
    assert_select "li", text: /The Joneses\s*\$25\.00/
  end

  test "an admin sees Event Accounts with a non-zero balance, with date and balance" do
    transact from: :outside, to: events(:campout), dollars: 60
    transact from: events(:past_hike), to: :outside, dollars: 5
    sign_in_as "adminfamily"

    get funds_path
    assert_select "li", text: /Fall Campout.*\$60\.00/m
    assert_select "li", text: /Trail Hike.*\(-\$5\.00\)/m
    assert_select "a[href=?]", event_account_path(events(:pack_meeting)), count: 0
  end

  test "events are listed newest first" do
    Event.find_each { |event| transact from: :outside, to: event, dollars: 1 unless event.event_series_id }
    sign_in_as "adminfamily"

    get funds_path
    titles = css_select("a[href*='/account']").map(&:text) & Event.pluck(:title)
    assert_equal Event.where(event_series_id: nil).order(starts_at: :desc).pluck(:title), titles
  end

  test "the bank balance covers every kind of account, and what isn't in Scout Accounts is uncommitted" do
    transact from: :outside, to: families(:one), dollars: 10
    transact from: :outside, to: funds(:general), dollars: 20
    transact from: :outside, to: events(:campout), dollars: 30
    sign_in_as "adminfamily"

    get funds_path
    assert_select "#bank_balance", text: /Estimated bank balance\s*\$60\.00/
    assert_select "#uncommitted_balance", text: /Available funds\s*\$50\.00/
  end

  test "the totals come before the fund lists" do
    sign_in_as "adminfamily"

    get funds_path
    assert_operator response.body.index("bank_balance"), :<, response.body.index("Pack-wide funds")
  end

  test "funds that belong to a program year carry its badge" do
    sign_in_as "adminfamily"

    get funds_path
    assert_select "li", text: /Campout Fund/ do
      assert_select "span.fund-year", text: funds(:campout).program_year.name
    end
    assert_select "li", text: /General/ do
      assert_select "span.fund-year", count: 0
    end
  end

  test "the lists show a message when empty" do
    Event.destroy_all
    Fund.destroy_all
    sign_in_as "adminfamily"

    get funds_path
    assert_match "No funds yet.", response.body
    assert_match "No Event Accounts with a balance.", response.body
  end

  test "admin archives a $0 fund, which becomes read-only and tucked away" do
    sign_in_as "adminfamily"
    fund = funds(:general)

    get fund_path(fund)
    assert_select "form[action=?] button", archive_fund_path(fund), text: "Archive"

    patch archive_fund_path(fund)
    assert_redirected_to fund_path(fund)
    assert fund.reload.archived?

    follow_redirect!
    assert_select "#archived_fund"
    assert_select "a", { text: "Edit", count: 0 }
    assert_select "form[action=?]", fund_path(fund), count: 0 # no Delete
    assert_select "form[action=?] button", unarchive_fund_path(fund), text: "Unarchive"

    get funds_path
    assert_select "details.inactive summary", "Archived funds (1)"
    assert_select "details.inactive a", "General"

    get new_ledger_transaction_path
    assert_select "option[value=?]", ledger_ref(fund), count: 0

    get edit_fund_path(fund)
    assert_redirected_to root_path
    patch fund_path(fund), params: { fund: { name: "Renamed" } }
    assert_equal "General", fund.reload.name
  end

  test "a fund with money in it offers no Archive button and can't be archived" do
    sign_in_as "adminfamily"
    fund = funds(:general)
    transact from: :outside, to: fund, dollars: 25

    get fund_path(fund)
    assert_select "form[action=?]", archive_fund_path(fund), count: 0
    assert_match "can be archived once its balance is $0.00", response.body

    patch archive_fund_path(fund)
    assert_denied
    assert_not fund.reload.archived?
  end

  test "admin unarchives a fund" do
    sign_in_as "adminfamily"
    fund = funds(:general)
    fund.archive

    patch unarchive_fund_path(fund)
    assert_redirected_to fund_path(fund)
    assert_not fund.reload.archived?
  end

  test "non-admin families can't archive or unarchive funds" do
    sign_in_as "examplefamily"

    patch archive_fund_path(funds(:general))
    assert_denied
    assert_not funds(:general).reload.archived?
  end
end
