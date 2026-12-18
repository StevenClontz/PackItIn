import { Controller } from "@hotwired/stimulus"

// The volunteer-needs <dialog>: opens on page load unless this set of needs (keyValue) was already dismissed.
const STORAGE_KEY = "volunteerModalDismissed"

export default class extends Controller {
  static values = { key: String }

  connect() {
    if (this.element.open) this.element.close() // restored open from a Turbo snapshot
    if (this.dismissedKey() !== this.keyValue) this.element.showModal()
  }

  // Close it before Turbo snapshots the page (turbo:before-cache), so back/forward doesn't restore it open.
  close() {
    if (this.element.open) this.element.close()
  }

  disconnect() {
    this.close()
  }

  dismiss(event) {
    event?.preventDefault()
    this.remember()
    this.element.close()
  }

  remember() {
    try {
      localStorage.setItem(STORAGE_KEY, this.keyValue)
    } catch {
      // Storage unavailable (private mode, etc.): it'll just show again next page.
    }
  }

  dismissedKey() {
    try {
      return localStorage.getItem(STORAGE_KEY)
    } catch {
      return null
    }
  }
}
