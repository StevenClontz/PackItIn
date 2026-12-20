module ReceiptsHelper
  STATUS_CLASSES = {
    "Pending" => "bg-yellow-100 text-yellow-800",
    "Accepted" => "bg-blue-100 text-blue-800",
    "Reimbursed" => "bg-green-100 text-green-800",
    "Declined" => "bg-gray-100 text-gray-700"
  }.freeze

  # Where a family's receipts are listed: the review queue for admins, otherwise the family's page.
  def receipts_home_path(family)
    current_family.admin? ? receipts_path : family_path(family, anchor: "receipts")
  end

  def receipts_home_link(family)
    label = current_family.admin? ? "Back to receipts" : "View my family's receipts"
    link_to label, receipts_home_path(family), class: "text-scout-blue hover:underline"
  end

  # A receipt's status as a small pill, e.g. "Reimbursed". `status` saves a query when the caller already knows it.
  def receipt_status_badge(receipt, status: receipt.display_status)
    tag.span(status, class: "receipt-status rounded-full px-2 py-0.5 text-xs font-medium #{STATUS_CLASSES.fetch(status)}")
  end
end
