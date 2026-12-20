import { Controller } from "@hotwired/stimulus"

// Shows the new transaction form's Reconciled box only while From or To is "outside": only money in or out of
// the pack is reconciled against the bank (LedgerEntry::RECONCILABLE_CODES).
export default class extends Controller {
  static targets = ["account", "field"]

  connect() {
    this.refresh()
  }

  refresh() {
    if (!this.hasFieldTarget) return
    const outside = this.accountTargets.some((select) => select.value === "outside")
    this.fieldTarget.hidden = !outside
    if (!outside) this.fieldTarget.querySelector("input[type=checkbox]").checked = false
  }
}
