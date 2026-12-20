require "test_helper"

class ReceiptsTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def assert_denied
    assert_redirected_to root_path
    follow_redirect!
    assert_match "not authorized", response.body
  end

  def photo
    fixture_file_upload("receipt.png", "image/png")
  end

  # --- guests and families ---

  test "guests are sent to sign in" do
    get receipts_path
    assert_redirected_to new_family_session_path
    get new_receipt_path
    assert_redirected_to new_family_session_path
  end

  test "a family submits a receipt with a photo" do
    sign_in_as "examplefamily"
    get family_account_path(families(:one))
    assert_select "a[href=?]", new_receipt_path, text: "Submit a receipt"

    get new_receipt_path
    assert_response :success
    assert_select "form[enctype='multipart/form-data'] input[type=file][name='receipt[files][]'][multiple]"
    assert_select "select[name='receipt[family_id]']", count: 0

    assert_difference "Receipt.count", 1 do
      post receipts_path, params: { receipt: { purpose: "Pinewood derby wheels", amount_dollars: "18.75", spent_on: "2026-12-01",
                                               files: [ photo ], family_id: families(:two).id } }
    end
    receipt = Receipt.last
    assert_redirected_to receipt_path(receipt)
    assert_equal families(:one), receipt.family, "a family's receipts are always its own"
    assert_equal Money.new(18_75), receipt.amount
    assert receipt.pending?
    assert_equal 1, receipt.files.count

    follow_redirect!
    assert_select "h2", text: /Pinewood derby wheels/
    assert_select ".receipt-status", text: "Pending"
    assert_select "img[src=?]", file_receipt_path(receipt, receipt.files.first.id)
    assert_select "#review", count: 0
    assert_select "#reimburse", count: 0
    assert_select "a[href=?]", family_path(families(:one), anchor: "receipts"), text: "View my family's receipts"

    get family_path(families(:one))
    assert_select "#receipts a[href=?]", new_receipt_path, text: "Submit a receipt"
    assert_select "#receipts li##{dom_id(receipt)}", text: /Pinewood derby wheels/ do
      assert_select ".receipt-status", text: "Pending"
    end
    assert_select "#receipts a", text: "Open in receipts queue", count: 0
  end

  test "families submit receipts from the nav, not the admins' receipts index" do
    sign_in_as "examplefamily"
    get family_path(families(:one))
    assert_select "header a[href=?]", new_receipt_path, text: "Submit a receipt"
    assert_select "header a[href=?]", receipts_path, count: 0

    get receipts_path
    assert_denied
  end

  test "a receipt without a file isn't saved" do
    sign_in_as "examplefamily"
    assert_no_difference "Receipt.count" do
      post receipts_path, params: { receipt: { purpose: "Snacks", amount_dollars: "10" } }
    end
    assert_response :unprocessable_content
    assert_select "#error_explanation", text: /photo or scan/
  end

  test "a family edits its pending receipt, adding and removing files, then withdraws it" do
    sign_in_as "examplefamily"
    receipt = create_receipt(families(:one))
    first = receipt.files.first

    patch receipt_path(receipt), params: { receipt: { purpose: "Campout firewood", files: [ fixture_file_upload("receipt.pdf", "application/pdf") ],
                                                      remove_file_ids: [ first.id ] } }
    assert_redirected_to receipt_path(receipt)
    receipt.reload
    assert_equal "Campout firewood", receipt.purpose
    assert_equal [ "receipt.pdf" ], receipt.files.map { |file| file.filename.to_s }

    patch receipt_path(receipt), params: { receipt: { purpose: "Campout firewood and kindling" } }
    assert_equal 1, receipt.reload.files.count, "files are kept when none are added or removed"

    assert_difference "Receipt.count", -1 do
      delete receipt_path(receipt)
    end
    assert_redirected_to family_path(families(:one), anchor: "receipts")
  end

  test "a family can't change a receipt once decided" do
    sign_in_as "examplefamily"
    receipt = create_receipt(families(:one))
    receipt.accept(families(:admin))

    get edit_receipt_path(receipt)
    assert_denied
    delete receipt_path(receipt)
    assert_denied
    assert Receipt.exists?(receipt.id)
  end

  test "a family can't see another family's receipts or files, or review its own" do
    sign_in_as "examplefamily"
    other = create_receipt(families(:two), purpose: "Joneses' tent")
    own = create_receipt(families(:one))

    get receipt_path(other)
    assert_denied
    get file_receipt_path(other, other.files.first.id)
    assert_denied

    get family_path(families(:one))
    assert_select "#receipts li", count: 1
    assert_no_match "Joneses' tent", response.body

    patch accept_receipt_path(own)
    assert_denied
    post reimburse_receipt_path(own), params: { reimbursement: { from: "fund:#{funds(:general).id}", method: "account" } }
    assert_denied
    assert own.reload.pending?
  end

  test "files are served to the family and admins" do
    receipt = create_receipt(families(:one))
    file = receipt.files.first

    sign_in_as "examplefamily"
    get file_receipt_path(receipt, file.id)
    assert_response :success
    assert_equal "image/png", response.media_type
    assert_match "inline", response.headers["Content-Disposition"]
    assert_equal file_fixture("receipt.png").binread, response.body
    assert_equal SandboxedFiles::POLICY, response.headers["Content-Security-Policy"]

    delete destroy_family_session_path
    sign_in_as "adminfamily"
    get file_receipt_path(receipt, file.id)
    assert_response :success
  end

  test "PDF files download instead of opening inline" do
    receipt = create_receipt(families(:one))
    receipt.files.attach(io: file_fixture("receipt.pdf").open, filename: "receipt.pdf", content_type: "application/pdf")
    pdf = receipt.files.find { |file| file.content_type == "application/pdf" }

    sign_in_as "examplefamily"
    get file_receipt_path(receipt, pdf.id)
    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert_match(/\Aattachment/, response.headers["Content-Disposition"])
    assert_equal file_fixture("receipt.pdf").binread, response.body
  end

  # --- admins ---

  test "admins see pending receipts in the menu and on the receipts page" do
    create_receipt(families(:one))
    create_receipt(families(:two))

    sign_in_as "adminfamily"
    get receipts_path
    assert_select ".receipts-badge", text: /2/
    assert_select "#pending_receipts li", count: 2

    assert_select "select[name=family_id] option[selected]", count: 0

    get receipts_path(family_id: families(:two).id)
    assert_select "#pending_receipts li", count: 1
    assert_select "select[name=family_id] option[selected][value=?]", families(:two).id.to_s
  end

  test "admins see a family's receipts on its page" do
    receipt = create_receipt(families(:two), purpose: "Joneses' tent")
    sign_in_as "adminfamily"
    get family_path(families(:two))
    assert_select "#receipts li##{dom_id(receipt)}", text: /Joneses' tent/
    assert_select "#receipts a[href=?]", new_receipt_path(family_id: families(:two).id), text: "Submit a receipt"
    assert_select "#receipts a[href=?]", receipts_path(family_id: families(:two).id), text: "Open in receipts queue"
  end

  test "an admin submits a receipt for a family" do
    sign_in_as "adminfamily"
    get new_receipt_path(family_id: families(:two).id)
    assert_select "select[name='receipt[family_id]'] option[selected][value=?]", families(:two).id.to_s

    post receipts_path, params: { receipt: { purpose: "Den flag", amount_dollars: "30", files: [ photo ], family_id: families(:two).id } }
    assert_equal families(:two), Receipt.last.family
  end

  test "an admin declines a receipt with a reason the family sees" do
    receipt = create_receipt(families(:one))
    sign_in_as "adminfamily"
    patch decline_receipt_path(receipt), params: { decision_note: "Personal purchase" }
    assert_redirected_to receipt_path(receipt)
    assert receipt.reload.declined?

    delete destroy_family_session_path
    sign_in_as "examplefamily"
    get receipt_path(receipt)
    assert_select ".receipt-status", text: "Declined"
    assert_select "#decision_note", text: "Personal purchase"
  end

  test "an admin accepts a receipt and reimburses it into the Scout Account" do
    transact from: :outside, to: funds(:general), dollars: 100
    receipt = create_receipt(families(:one))
    sign_in_as "adminfamily"

    get receipt_path(receipt)
    assert_select "#review button", text: "Accept"
    assert_select "#reimburse", count: 0

    patch accept_receipt_path(receipt)
    assert_redirected_to receipt_path(receipt)
    follow_redirect!
    assert_select "#reimburse select[name='reimbursement[from]'] option[value=?]", "fund:#{funds(:general).id}"

    post reimburse_receipt_path(receipt), params: { reimbursement: { from: "fund:#{funds(:general).id}", method: "account", date: Date.current.iso8601 } }
    assert_redirected_to receipt_path(receipt)
    assert_equal Money.new(42_50), families(:one).balance
    follow_redirect!
    assert_select ".receipt-status", text: "Reimbursed"
    assert_select "#reimbursement", text: /Into the Scout Account/
    assert_select "#reimburse", count: 0

    get family_account_path(families(:one))
    assert_match "Reimbursement", response.body
    assert_match "from General", response.body

    get ledger_transaction_path(receipt.reimbursement_entry)
    assert_select "a[href=?]", receipt_path(receipt), text: "Campout snacks"
  end

  test "an admin reimburses by check" do
    receipt = create_receipt(families(:one))
    receipt.accept(families(:admin))
    sign_in_as "adminfamily"

    post reimburse_receipt_path(receipt), params: { reimbursement: { from: "fund:#{funds(:general).id}", method: "check" } }
    assert_response :unprocessable_content
    assert_select "#error_explanation", text: /check number/
    assert_select "input[name='reimbursement[method]'][value=check][checked]"

    post reimburse_receipt_path(receipt), params: { reimbursement: { from: "fund:#{funds(:general).id}", method: "check", check_number: "2001" } }
    assert_redirected_to receipt_path(receipt)
    follow_redirect!
    assert_select "#reimbursement", text: /By check #2001/
    assert_equal Money.new(0), families(:one).balance
    assert_equal Money.new(-42_50), funds(:general).balance
  end

  # --- admins changing decided receipts ---

  test "a family can't change its declined receipt" do
    receipt = create_receipt(families(:one))
    receipt.decline(families(:admin))
    sign_in_as "examplefamily"

    get edit_receipt_path(receipt)
    assert_denied
    delete receipt_path(receipt)
    assert_denied
    assert Receipt.exists?(receipt.id)
  end

  test "an admin edits and deletes a declined receipt" do
    receipt = create_receipt(families(:one))
    receipt.decline(families(:admin), note: "Wrong amount")
    sign_in_as "adminfamily"

    get receipt_path(receipt)
    assert_select "button", text: "Delete"
    get edit_receipt_path(receipt)
    assert_response :success
    patch receipt_path(receipt), params: { receipt: { purpose: "Corrected purpose" } }
    assert_redirected_to receipt_path(receipt)
    assert_equal "Corrected purpose", receipt.reload.purpose
    assert receipt.declined?

    assert_difference -> { Receipt.count }, -1 do
      delete receipt_path(receipt)
    end
    assert_redirected_to receipts_path
    follow_redirect!
    assert_match "Receipt deleted.", response.body
  end

  test "an admin edits and deletes an accepted receipt not yet reimbursed" do
    receipt = create_receipt(families(:one))
    receipt.accept(families(:admin))
    sign_in_as "adminfamily"

    patch receipt_path(receipt), params: { receipt: { amount_dollars: "12.34" } }
    assert_redirected_to receipt_path(receipt)
    assert_equal Money.new(12_34), receipt.reload.amount
    assert receipt.accepted?

    assert_difference -> { Receipt.count }, -1 do
      delete receipt_path(receipt)
    end
  end

  test "an admin can't change a reimbursed receipt" do
    transact from: :outside, to: funds(:general), dollars: 100
    receipt = create_receipt(families(:one))
    receipt.accept(families(:admin))
    assert receipt.reimburse(admin: families(:admin), from: "fund:#{funds(:general).id}", method: "account")
    sign_in_as "adminfamily"

    get receipt_path(receipt)
    assert_select "a", text: "Edit", count: 0
    assert_select "#review", count: 0
    get edit_receipt_path(receipt)
    assert_denied
    delete receipt_path(receipt)
    assert_denied
    assert Receipt.exists?(receipt.id)
    patch reopen_receipt_path(receipt)
    assert_denied
    patch decline_receipt_path(receipt)
    assert_denied
    assert receipt.reload.accepted?
  end

  test "an admin changes a declined receipt's status" do
    receipt = create_receipt(families(:one))
    receipt.decline(families(:admin), note: "Blurry photo")
    sign_in_as "adminfamily"

    get receipt_path(receipt)
    assert_select "#review h3", text: "Change status"
    assert_select "#review button", text: "Accept"
    assert_select "#review button", text: "Move back to pending"
    assert_select "#review input[value=Decline]", count: 0

    patch reopen_receipt_path(receipt)
    assert_redirected_to receipt_path(receipt)
    assert receipt.reload.pending?

    patch decline_receipt_path(receipt)
    patch accept_receipt_path(receipt)
    assert receipt.reload.accepted?
  end

  test "a family can't change its receipt's status" do
    receipt = create_receipt(families(:one))
    receipt.decline(families(:admin))
    sign_in_as "examplefamily"
    patch reopen_receipt_path(receipt)
    assert_denied
    patch accept_receipt_path(receipt)
    assert_denied
    assert receipt.reload.declined?
  end
end
