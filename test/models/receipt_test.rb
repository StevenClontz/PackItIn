require "test_helper"

class ReceiptTest < ActiveSupport::TestCase
  setup do
    transact from: :outside, to: funds(:general), dollars: 500
  end

  def admin
    families(:admin)
  end

  def accepted_receipt(dollars: "42.50")
    create_receipt(families(:one), dollars: dollars).tap { |receipt| assert receipt.accept(admin) }
  end

  test "a receipt needs an amount, a purpose and a photo or scan" do
    receipt = Receipt.new(family: families(:one))
    assert_not receipt.valid?
    assert receipt.errors[:purpose].any?
    assert receipt.errors[:amount_dollars].any?
    assert_includes receipt.errors[:files], "must include at least one photo or scan of the receipt"
  end

  test "the amount must be a positive dollar amount" do
    receipt = create_receipt(families(:one))
    receipt.amount_dollars = "abc"
    assert_not receipt.valid?
    assert receipt.errors[:amount_dollars].any?

    receipt.amount_dollars = "0"
    assert_not receipt.valid?
    assert receipt.errors[:amount_cents].any?

    receipt.amount_dollars = "$1,250.50"
    assert receipt.valid?
    assert_equal Money.new(1250_50), receipt.amount
  end

  test "files must be photos or PDFs" do
    receipt = create_receipt(families(:one))
    receipt.files.attach(io: file_fixture("receipt.pdf").open, filename: "receipt.pdf", content_type: "application/pdf")
    assert receipt.valid?

    receipt.files.attach(io: file_fixture("notes.txt").open, filename: "notes.txt", content_type: "text/plain")
    assert_not receipt.valid?
    assert_match(/notes.txt/, receipt.errors[:files].to_sentence)
  end

  test "accepting and declining record who decided and when" do
    receipt = create_receipt(families(:one))
    assert_equal "Pending", receipt.display_status

    assert receipt.accept(admin)
    assert receipt.accepted?
    assert_equal admin, receipt.decided_by
    assert receipt.decided_at
    assert_equal "Accepted", receipt.display_status
    assert_not receipt.accept(admin), "an accepted receipt can't be accepted again"

    assert receipt.decline(admin, note: "  Not a pack expense  ")
    assert receipt.declined?
    assert_equal "Not a pack expense", receipt.decision_note
    assert_not receipt.decline(admin)
  end

  test "an admin can change a decided receipt's status until it's reimbursed" do
    receipt = create_receipt(families(:one))
    assert_not receipt.reopen, "a pending receipt is already pending"

    assert receipt.decline(admin, note: "Missing receipt")
    assert receipt.accept(admin), "a declined receipt can be accepted"
    assert_nil receipt.decision_note

    assert receipt.reopen
    assert receipt.pending?
    assert_nil receipt.decided_by
    assert_nil receipt.decided_at
  end

  test "reimbursing into the Scout Account transfers from the chosen fund" do
    receipt = accepted_receipt

    assert receipt.reimburse(admin: admin, from: "fund:#{funds(:general).id}", method: "account")
    assert_equal Money.new(42_50), families(:one).balance
    assert_equal Money.new(457_50), funds(:general).balance

    entry = receipt.reimbursement_entry
    assert_equal :reimbursement, entry.code
    assert_equal funds(:general), entry.from_owner
    assert_equal families(:one), entry.to_owner
    assert_equal "Reimbursement: Campout snacks", entry.memo
    assert_equal admin, entry.recorded_by
    assert receipt.reimbursed?
    assert_equal "Reimbursed", receipt.display_status
  end

  test "reimbursing by check is a withdrawal from the fund, leaving the Scout Account alone" do
    receipt = accepted_receipt

    assert receipt.reimburse(admin: admin, from: "fund:#{funds(:general).id}", method: "check", check_number: "1042",
                             date: 3.days.ago.to_date.iso8601)
    assert_equal Money.new(0), families(:one).balance
    assert_equal Money.new(457_50), funds(:general).balance

    entry = receipt.reimbursement_entry
    assert_equal :withdrawal, entry.code
    assert_equal :outside, entry.to_owner
    assert_equal "1042", entry.check_number
    assert_equal "Check", entry.tender_type
    assert_equal "The Example Family", entry.payee
    assert_equal 3.days.ago.to_date, entry.recorded_at.to_date
  end

  test "a check needs its number" do
    receipt = accepted_receipt
    assert_not receipt.reimburse(admin: admin, from: "fund:#{funds(:general).id}", method: "check")
    assert_includes receipt.errors[:base], "Enter the check number"
    assert_not receipt.reimbursed?
  end

  test "an Event Account can pay a receipt back" do
    receipt = accepted_receipt
    assert receipt.reimburse(admin: admin, from: "event:#{events(:weekend_trip).id}", method: "account")
    assert_equal Money.new(-42_50), events(:weekend_trip).balance
  end

  test "only an accepted, unpaid receipt is reimbursed, from an active fund or event" do
    pending = create_receipt(families(:one))
    assert_not pending.reimburse(admin: admin, from: "fund:#{funds(:general).id}", method: "account")
    assert_includes pending.errors[:base], "Only an accepted receipt can be reimbursed"

    receipt = accepted_receipt
    assert_not receipt.reimburse(admin: admin, from: "family:#{families(:two).id}", method: "account")
    assert_not receipt.reimburse(admin: admin, from: "outside", method: "account")
    assert_not receipt.reimburse(admin: admin, from: "fund:#{funds(:general).id}", method: "cash")

    funds(:campout).archive
    assert_not receipt.reimburse(admin: admin, from: "fund:#{funds(:campout).id}", method: "account")
    assert_includes receipt.errors[:base].to_sentence, "archived"

    assert receipt.reimburse(admin: admin, from: "fund:#{funds(:general).id}", method: "account")
    assert_not receipt.reimburse(admin: admin, from: "fund:#{funds(:general).id}", method: "account")
    assert_includes receipt.errors[:base], "This receipt was already reimbursed"
    assert_equal Money.new(42_50), families(:one).balance

    assert_not receipt.decline(admin), "a reimbursed receipt can't be declined"
    assert_not receipt.reopen, "a reimbursed receipt can't be reopened"
  end

  test "voiding the reimbursement makes the receipt payable again" do
    receipt = accepted_receipt
    receipt.reimburse(admin: admin, from: "fund:#{funds(:general).id}", method: "account")
    assert receipt.reimbursement_entry.void(admin: admin)

    assert_not receipt.reimbursed?
    assert_equal "Accepted", receipt.display_status
    assert_includes Receipt.awaiting_reimbursement, receipt
    assert receipt.reimburse(admin: admin, from: "fund:#{funds(:general).id}", method: "check", check_number: "7")
    assert_equal Money.new(0), families(:one).balance
  end

  test "changing a reimbursement's amount keeps it tied to the receipt" do
    receipt = accepted_receipt
    receipt.reimburse(admin: admin, from: "fund:#{funds(:general).id}", method: "account")
    entry = receipt.reimbursement_entry
    assert entry.update(date: entry.date.iso8601, amount: "40")

    assert_equal entry.replacement.id, receipt.reimbursement_entry.id
    assert_equal Money.new(40_00), receipt.reimbursement_entry.money
  end

  test "awaiting_reimbursement lists accepted receipts not yet paid back" do
    paid = accepted_receipt
    paid.reimburse(admin: admin, from: "fund:#{funds(:general).id}", method: "account")
    unpaid = accepted_receipt
    create_receipt(families(:one))

    assert_equal [ unpaid ], Receipt.awaiting_reimbursement.to_a
  end

  test "a family with receipts can't be deleted" do
    family = Family.create!(username: "receiptless", password: "password123", **profile_params)
    create_receipt(family)
    assert_not family.destroy
    assert family.reload
  end

  test "a receipt can't be reimbursed from a recurring event" do
    receipt = accepted_receipt
    event = make_recurring(events(:campout))
    assert_not receipt.reimburse(admin: admin, from: "event:#{event.id}", method: "account")
    assert_includes receipt.errors[:base], "#{event.title} is a recurring event, which has no Event Account"
  end
end
