require "test_helper"

class MassTransactionsTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def details(**overrides)
    { direction: "charge", basis: "youth", rate_dollars: "200", counterparty: ledger_ref(funds(:general)),
      recorded_on: Time.zone.today.iso8601, memo: "Dues" }.merge(overrides)
  end

  test "guests and families can't use mass transactions" do
    get new_mass_transaction_path
    assert_redirected_to new_family_session_path

    sign_in_as "examplefamily"
    get mass_transactions_path
    assert_redirected_to root_path
    assert_no_difference "DoubleEntry::Line.count" do
      post mass_transactions_path, params: { confirm: "1", mass_transaction: details, family_ids: [ families(:one).id ] }
    end
    assert_redirected_to root_path
  end

  test "an admin previews, then records for the families left ticked" do
    sign_in_as "adminfamily"

    get new_mass_transaction_path
    assert_response :success

    assert_no_difference "DoubleEntry::Line.count" do
      post mass_transactions_path, params: { mass_transaction: details }
    end
    assert_response :success
    assert_select "tr#family_#{families(:one).id}" do
      assert_select "input[type=checkbox][name='family_ids[]'][checked]"
      assert_select "td", text: "$200.00"
    end
    assert_select "tr#family_#{families(:admin).id}", count: 0
    assert_select "input[type=hidden][name='mass_transaction[rate_dollars]'][value='200']"

    assert_difference "MassTransaction.count", 1 do
      post mass_transactions_path, params: { confirm: "1", mass_transaction: details, family_ids: [ families(:one).id, families(:two).id ] }
    end
    batch = MassTransaction.last
    assert_redirected_to mass_transaction_path(batch)
    assert_equal Money.new(-200_00), families(:one).balance
    assert_equal Money.new(400_00), funds(:general).balance

    follow_redirect!
    assert_select "tr[id^=ledger_entry_]", count: 2

    get ledger_transaction_path(batch.entries.first)
    assert_select "a[href=?]", mass_transaction_path(batch)

    get mass_transactions_path
    assert_select "tr#mass_transaction_#{batch.id}"
  end

  test "invalid details go back to the form, and confirming with no family ticked shows the preview again" do
    sign_in_as "adminfamily"

    post mass_transactions_path, params: { mass_transaction: details(rate_dollars: "") }
    assert_response :unprocessable_content
    assert_select "form[action=?]", mass_transactions_path

    assert_no_difference "MassTransaction.count" do
      post mass_transactions_path, params: { confirm: "1", mass_transaction: details }
    end
    assert_response :unprocessable_content
    assert_match "Choose at least one family", response.body
  end

  test "an admin voids a whole batch" do
    sign_in_as "adminfamily"
    post mass_transactions_path, params: { confirm: "1", mass_transaction: details, family_ids: [ families(:one).id, families(:two).id ] }
    batch = MassTransaction.last

    delete mass_transaction_path(batch)
    assert_redirected_to mass_transaction_path(batch)
    assert batch.reload.voided?
    assert_equal Money.new(0), families(:one).balance
    assert_equal Money.new(0), funds(:general).balance
  end
end
