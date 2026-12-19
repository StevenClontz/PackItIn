import { Controller } from "@hotwired/stimulus"

// A checkbox that ticks or clears a list of checkboxes, and shows whether all, some or none are ticked.
export default class extends Controller {
  static targets = ["all", "item"]

  connect() {
    this.refresh()
  }

  toggle() {
    this.itemTargets.forEach((item) => { item.checked = this.allTarget.checked })
  }

  refresh() {
    const ticked = this.itemTargets.filter((item) => item.checked).length
    this.allTarget.checked = ticked === this.itemTargets.length
    this.allTarget.indeterminate = ticked > 0 && ticked < this.itemTargets.length
  }
}
