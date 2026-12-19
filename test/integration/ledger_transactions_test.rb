require "test_helper"

class LedgerTransactionsTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def assert_denied
    assert_redirected_to root_path
    follow_redirect!
    assert_match "not authorized", response.body
  end

  def post_transaction(from:, to:, amount:, memo: nil)
    post ledger_transactions_path, params: { ledger_transaction: { from: ledger_ref(from), to: ledger_ref(to), amount: amount, memo: memo } }
  end

  # --- guests and families ---

  test "guests are sent to sign in" do
    get new_ledger_transaction_path
    assert_redirected_to new_family_session_path

    assert_no_difference "DoubleEntry::Line.count" do
      post_transaction from: :outside, to: families(:one), amount: "10"
    end
    assert_redirected_to new_family_session_path
  end

  test "families can't record transactions, even for themselves" do
    sign_in_as "examplefamily"

    get new_ledger_transaction_path
    assert_denied

    assert_no_difference "DoubleEntry::Line.count" do
      post_transaction from: :outside, to: families(:one), amount: "10"
      assert_denied
      post_transaction from: families(:two), to: families(:one), amount: "10"
      assert_denied
    end
    assert_equal Money.new(0), families(:one).balance
  end

  # --- admin ---

  test "the form offers outside, every family and every fund for both From and To" do
    sign_in_as "adminfamily"

    get new_ledger_transaction_path
    assert_response :success
    %w[from to].each do |field|
      assert_select "select[name=?]", "ledger_transaction[#{field}]" do
        assert_select "option", text: /Outside the pack/
        assert_select "option[value=?]", ledger_ref(families(:one)), text: "Scout Account: The Example Family — $0.00"
        assert_select "option[value=?]", ledger_ref(families(:two)), text: "Scout Account: The Joneses — $0.00"
        assert_select "option[value=?]", ledger_ref(funds(:general)), text: "Fund: General — $0.00"
        assert_select "option[value=?]", ledger_ref(funds(:campout)), text: "Fund: Campout Fund (#{funds(:campout).program_year.name}) — $0.00"
      end
    end
    assert_select "input[name=?]", "ledger_transaction[amount]"
    assert_select "input[name=?]", "ledger_transaction[memo]"
  end

  test "admin credits a family and lands on its statement" do
    sign_in_as "adminfamily"

    assert_difference "DoubleEntry::Line.count", 2 do
      post_transaction from: :outside, to: families(:one), amount: "$60.00", memo: "Popcorn money"
    end
    assert_redirected_to family_account_path(families(:one))
    follow_redirect!
    assert_match "Transaction recorded.", response.body
    assert_match "Popcorn money", response.body
    assert_match "$60.00", response.body
    assert_equal Money.new(60_00), families(:one).balance
    assert_equal families(:admin).id, families(:one).ledger_lines.first.metadata["admin_id"], "records who did it"
  end

  test "admin debits a fund and lands on its page" do
    transact from: :outside, to: funds(:general), dollars: 100
    sign_in_as "adminfamily"

    post_transaction from: funds(:general), to: :outside, amount: "35.25", memo: "Supplies"
    assert_redirected_to fund_path(funds(:general))
    follow_redirect!
    assert_match "Withdrawal", response.body
    assert_match "Supplies", response.body
    assert_equal Money.new(64_75), funds(:general).balance
  end

  test "admin transfers between a family and a fund" do
    transact from: :outside, to: families(:two), dollars: 50
    sign_in_as "adminfamily"

    post_transaction from: families(:two), to: funds(:campout), amount: "20"
    assert_redirected_to fund_path(funds(:campout))
    assert_equal Money.new(30_00), families(:two).balance
    assert_equal Money.new(20_00), funds(:campout).balance
  end

  test "a family can be taken negative and it shows in red on its statement" do
    sign_in_as "adminfamily"

    post_transaction from: families(:one), to: :outside, amount: "15"
    assert_equal Money.new(-15_00), families(:one).balance

    get family_account_path(families(:one))
    assert_select "span.text-red-600", text: "(-$15.00)", minimum: 1
  end

  test "invalid input re-renders the form and records nothing" do
    sign_in_as "adminfamily"

    assert_no_difference "DoubleEntry::Line.count" do
      post_transaction from: :outside, to: families(:one), amount: "abc"
      assert_response :unprocessable_entity
      assert_select "#error_explanation", /Amount must be a dollar amount/

      post_transaction from: :outside, to: :outside, amount: "5"
      assert_response :unprocessable_entity
      assert_select "#error_explanation", /Choose at least one account inside the pack/

      post_transaction from: families(:one), to: families(:one), amount: "5"
      assert_response :unprocessable_entity
      assert_select "#error_explanation", /To must be different/

      post_transaction from: "family:0", to: families(:one), amount: "5"
      assert_response :unprocessable_entity
      assert_select "#error_explanation", /From must be an account/

      post_transaction from: :outside, to: families(:one), amount: "0"
      assert_response :unprocessable_entity
      assert_select "#error_explanation", /greater than zero/
    end
  end

  test "the form keeps what was typed after an error" do
    sign_in_as "adminfamily"

    post_transaction from: :outside, to: families(:one), amount: "12.345", memo: "Keep me"
    assert_response :unprocessable_entity
    assert_select "select[name=?] option[selected][value=?]", "ledger_transaction[to]", ledger_ref(families(:one))
    assert_select "input[name=?][value=?]", "ledger_transaction[memo]", "Keep me"
  end

  test "the acting admin can't be spoofed through parameters" do
    sign_in_as "adminfamily"

    post ledger_transactions_path, params: { ledger_transaction: { from: "outside", to: ledger_ref(families(:one)), amount: "5", admin: families(:two).id } }
    assert_equal families(:admin).id, families(:one).ledger_lines.first.metadata["admin_id"]
  end

  # --- event accounts ---

  test "the form lists Event Accounts with a balance, and a $0 one only when chosen" do
    transact from: :outside, to: events(:weekend_trip), dollars: 5
    sign_in_as "adminfamily"

    get new_ledger_transaction_path
    %w[from to].each do |field|
      assert_select "select[name=?] option[value=?]", "ledger_transaction[#{field}]", ledger_ref(events(:weekend_trip))
      assert_select "select[name=?] option[value=?]", "ledger_transaction[#{field}]", ledger_ref(events(:campout)), count: 0
    end

    get new_ledger_transaction_path(to: ledger_ref(events(:campout)))
    assert_select "select[name=?] option[value=?][selected]", "ledger_transaction[to]", ledger_ref(events(:campout)),
                  text: "Event Account: Fall Campout — $0.00"
  end

  test "admin deposits into an event's account and lands on its account page" do
    sign_in_as "adminfamily"

    post_transaction from: :outside, to: events(:campout), amount: "75", memo: "Sponsor gift"
    assert_redirected_to event_account_path(events(:campout))
    follow_redirect!
    assert_match "Transaction recorded.", response.body
    assert_select "p", text: /Balance:\s*\$75\.00/
    assert_select "td", text: /Deposit\s*Sponsor gift/
  end

  test "admin refunds a family from an event's account" do
    transact from: families(:one), to: events(:campout), dollars: 40
    sign_in_as "adminfamily"

    post_transaction from: events(:campout), to: families(:one), amount: "40", memo: "refund"
    assert_redirected_to family_account_path(families(:one))
    assert_equal Money.new(0), events(:campout).balance
    assert_equal Money.new(0), families(:one).balance
  end

  # --- browsing, editing and voiding recorded transactions ---

  test "families can't list, view, edit or void transactions" do
    entry = transact(from: :outside, to: families(:one), dollars: 10).entry
    sign_in_as "examplefamily"

    get ledger_transactions_path
    assert_denied
    get ledger_transaction_path(entry)
    assert_denied
    patch ledger_transaction_path(entry), params: { ledger_entry: { memo: "hacked" } }
    assert_denied
    delete ledger_transaction_path(entry)
    assert_denied
    assert_not LedgerEntry.find(entry.id).voided?

    get family_account_path(families(:one))
    assert_select "a[href=?]", ledger_transaction_path(entry.credit.id), count: 0
  end

  test "admin records a transaction with its details" do
    sign_in_as "adminfamily"

    get new_ledger_transaction_path
    assert_select "input[name=?][value=?]", "ledger_transaction[date]", Time.zone.today.iso8601
    post ledger_transactions_path, params: { ledger_transaction: {
      from: "outside", to: ledger_ref(funds(:general)), amount: "50", memo: "Popcorn", date: "2026-10-01",
      payee: "Council", check_number: "1001", tender_type: "Check", reconciled: "1"
    } }
    assert_redirected_to fund_path(funds(:general))

    entry = LedgerEntry.find(DoubleEntry::Line.maximum(:id))
    assert_equal Date.new(2026, 10, 1), entry.recorded_at.to_date
    assert_equal [ "Popcorn", "Council", "1001", "Check" ], [ entry.memo, entry.payee, entry.check_number, entry.tender_type ]
    assert entry.reconciled?
  end

  test "admin lists transactions, filters by account and pages through them" do
    transact(from: :outside, to: funds(:general), dollars: 5, memo: "general deposit")
    transact(from: :outside, to: families(:one), dollars: 7, memo: "family deposit")
    sign_in_as "adminfamily"

    get ledger_transactions_path
    assert_response :success
    assert_select "tbody tr", 2
    assert_select "td", "general deposit"

    get ledger_transactions_path(account: ledger_ref(funds(:general)))
    assert_select "tbody tr", 1
    assert_select "td", { text: "family deposit", count: 0 }

    get ledger_transactions_path(page: 99)
    assert_response :success
    assert_select "nav[aria-label=Pages]", /page 1 of 1/
  end

  test "admin views and edits a transaction's details" do
    entry = transact(from: :outside, to: funds(:general), dollars: 20, memo: "Old memo", admin: families(:admin)).entry
    sign_in_as "adminfamily"

    get fund_path(funds(:general))
    assert_select "a[href=?]", ledger_transaction_path(entry.debit.id)

    get ledger_transaction_path(entry)
    assert_select "dd", "Old memo"
    assert_select "dd", "Pack Administrators"

    get edit_ledger_transaction_path(entry)
    assert_select "input[name=?]", "ledger_entry[payee]"

    patch ledger_transaction_path(entry), params: { ledger_entry: { date: "2026-03-04", amount: "20.00", memo: "New memo", payee: "Bob", reconciled: "1" } }
    assert_redirected_to ledger_transaction_path(entry)
    follow_redirect!
    assert_select "dd", "New memo"
    assert_select "dd", "Bob"
    assert_equal Money.new(20_00), funds(:general).balance
  end

  test "changing the amount voids the original and redirects to the replacement" do
    entry = transact(from: :outside, to: funds(:general), dollars: 20).entry
    sign_in_as "adminfamily"

    patch ledger_transaction_path(entry), params: { ledger_entry: { date: entry.date.to_s, amount: "25" } }
    replacement_id = DoubleEntry::Line.where("amount < 0").maximum(:id)
    assert_redirected_to ledger_transaction_path(replacement_id)
    assert LedgerEntry.find(entry.id).voided?
    assert_equal Money.new(25_00), funds(:general).balance
  end

  test "invalid edits re-render the form" do
    entry = transact(from: :outside, to: funds(:general), dollars: 20).entry
    sign_in_as "adminfamily"

    patch ledger_transaction_path(entry), params: { ledger_entry: { date: entry.date.to_s, amount: "abc" } }
    assert_response :unprocessable_content
    assert_select "li", /must be a dollar amount/
  end

  test "admin voids a transaction, which then is read-only" do
    entry = transact(from: :outside, to: families(:one), dollars: 15, memo: "Dues").entry
    sign_in_as "adminfamily"

    delete ledger_transaction_path(entry)
    assert_redirected_to ledger_transaction_path(entry)
    follow_redirect!
    assert_select "#voided"
    assert_select "a", { text: "Edit", count: 0 }
    assert_equal Money.new(0), families(:one).balance

    get family_account_path(families(:one))
    assert_select "span", "Voided"
    assert_select "span", /Void: Dues/

    get ledger_transactions_path
    assert_select "tr.line-through", 1
  end
end
