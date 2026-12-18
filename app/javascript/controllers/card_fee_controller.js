import { Controller } from "@hotwired/stimulus"

// Shows the processing fee and card total as a reload amount is typed. Mirrors OnlinePayment.fee_for, which
// decides what is actually charged: the rate (percent) of the amount, rounded half up to the cent, but at least
// the minimum fee. Works in whole cents so the preview never differs from the server by a rounding error.
export default class extends Controller {
  static targets = ["amount", "fee", "total", "summary"]
  static values = { rate: Number, minFeeCents: Number }

  connect() {
    this.update()
  }

  update() {
    const cents = this.parseCents(this.amountTarget.value)
    if (cents === null || cents <= 0) {
      this.summaryTarget.hidden = true
      return
    }

    const fee = Math.max(Math.floor((cents * this.rateValue + 50) / 100), this.minFeeCentsValue)
    this.feeTarget.textContent = this.format(fee)
    this.totalTarget.textContent = this.format(cents + fee)
    this.summaryTarget.hidden = false
  }

  // Typed dollars ("25", "$1,250.50") as cents, or null; the same amounts Ledger.parse_dollars accepts.
  parseCents(input) {
    const cleaned = input.trim().replace(/[$,]/g, "")
    const match = cleaned.match(/^(\d{1,9})(?:\.(\d{1,2}))?$/)
    if (!match) return null

    return Number(match[1]) * 100 + Number((match[2] || "0").padEnd(2, "0"))
  }

  format(cents) {
    return new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" }).format(cents / 100)
  }
}
