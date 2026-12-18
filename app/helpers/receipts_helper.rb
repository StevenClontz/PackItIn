module ReceiptsHelper
  STATUS_CLASSES = {
    "Pending" => "bg-yellow-100 text-yellow-800",
    "Accepted" => "bg-blue-100 text-blue-800",
    "Reimbursed" => "bg-green-100 text-green-800",
    "Declined" => "bg-gray-100 text-gray-700"
  }.freeze

  # A receipt's status as a small pill, e.g. "Reimbursed". `status` saves a query when the caller already knows it.
  def receipt_status_badge(receipt, status: receipt.display_status)
    tag.span(status, class: "receipt-status rounded-full px-2 py-0.5 text-xs font-medium #{STATUS_CLASSES.fetch(status)}")
  end
end
