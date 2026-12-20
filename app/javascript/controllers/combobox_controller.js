import { Controller } from "@hotwired/stimulus"

// Turns a <select> into a filterable combobox: focusing or clicking the input lists every choice, and typing
// narrows them. The <select> stays in the form (hidden) as the source of truth, so what's submitted is unchanged.
let uid = 0

export default class extends Controller {
  connect() {
    const select = this.element
    // A page restored from Turbo's cache could still hold an earlier, now unwired copy: start over.
    this.restoreSelect()
    select.dataset.comboboxEnhanced = select.required ? "required" : "true"
    this.teardownBeforeCache = () => this.restoreSelect()
    document.addEventListener("turbo:before-cache", this.teardownBeforeCache)

    const listId = `combobox-list-${++uid}`

    this.input = document.createElement("input")
    this.input.type = "text"
    this.input.className = select.className
    this.input.autocomplete = "off"
    this.input.setAttribute("role", "combobox")
    this.input.setAttribute("aria-autocomplete", "list")
    this.input.setAttribute("aria-expanded", "false")
    this.input.setAttribute("aria-controls", listId)
    if (select.id) {
      select.dataset.comboboxId = select.id
      this.input.id = select.id
      select.id = `${select.id}_select`
    }
    // A hidden required <select> can't show the browser's "please fill in" message, so the input carries it.
    this.input.required = select.required
    select.required = false
    this.input.disabled = select.disabled
    if (select.hasAttribute("aria-label")) this.input.setAttribute("aria-label", select.getAttribute("aria-label"))
    const blank = Array.from(select.options).find((option) => option.value === "")
    this.input.placeholder = blank ? blank.text : ""

    this.list = document.createElement("ul")
    this.list.id = listId
    this.list.setAttribute("role", "listbox")
    this.list.className =
      "absolute left-0 right-0 z-20 mt-1 hidden max-h-64 min-w-48 overflow-auto rounded-md border border-gray-300 bg-white py-1 text-sm shadow-lg"

    this.wrapper = document.createElement("div")
    this.wrapper.dataset.comboboxWrapper = ""
    this.wrapper.className = select.classList.contains("w-full") || select.classList.contains("block") ? "relative" : "relative inline-block"
    this.wrapper.append(this.input, this.list)
    select.after(this.wrapper)
    select.style.display = "none" // not the `hidden` class: a `block` class on the select could win
    select.tabIndex = -1

    this.input.addEventListener("focus", () => this.open())
    this.input.addEventListener("click", () => this.open())
    this.input.addEventListener("input", () => this.filter(this.input.value, true))
    this.input.addEventListener("keydown", (event) => this.keydown(event))
    this.input.addEventListener("blur", () => this.close())
    // Keep the input in step if something else changes the select (e.g. a form reset).
    this.syncFromSelect = () => this.showSelected()
    select.addEventListener("change", this.syncFromSelect)
    this.syncAfterReset = () => setTimeout(this.syncFromSelect)
    this.form = select.form
    this.form?.addEventListener("reset", this.syncAfterReset)

    this.showSelected()
    if (select.autofocus) {
      select.autofocus = false
      this.input.autofocus = true
      if (document.activeElement === select || document.activeElement === document.body) this.input.focus({ preventScroll: true })
    }
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.teardownBeforeCache)
    this.element.removeEventListener("change", this.syncFromSelect)
    this.form?.removeEventListener("reset", this.syncAfterReset)
    this.restoreSelect()
  }

  // Puts the <select> back as it was rendered, working from the DOM alone (so it also cleans up a cached copy).
  restoreSelect() {
    const select = this.element
    const state = select.dataset.comboboxEnhanced
    if (!state) return
    const wrapper = select.nextElementSibling
    if (wrapper?.hasAttribute("data-combobox-wrapper")) wrapper.remove()
    select.style.display = ""
    select.removeAttribute("tabindex")
    select.required = state === "required"
    if (select.dataset.comboboxId) select.id = select.dataset.comboboxId
    delete select.dataset.comboboxId
    delete select.dataset.comboboxEnhanced
  }

  // --- state ---

  options() {
    return Array.from(this.element.options).filter((option) => !option.disabled || option.selected)
  }

  showSelected() {
    const option = this.element.selectedOptions[0]
    this.input.value = option && option.value !== "" ? option.text : ""
  }

  open() {
    if (this.input.disabled || this.isOpen) return
    this.isOpen = true
    this.input.setAttribute("aria-expanded", "true")
    this.list.classList.remove("hidden")
    this.typed = false
    this.filter("", false)
    this.input.select()
  }

  close() {
    if (!this.isOpen) return
    this.isOpen = false
    this.input.setAttribute("aria-expanded", "false")
    this.list.classList.add("hidden")
    this.input.removeAttribute("aria-activedescendant")
    this.showSelected()
  }

  // Renders the options whose text contains the query (all of them for an empty query).
  filter(query, typed) {
    if (!this.isOpen) this.open()
    this.typed = typed
    const needle = query.trim().toLowerCase()
    this.list.replaceChildren()
    this.items = []
    let group = null

    this.options().forEach((option) => {
      if (needle && (option.value === "" || !option.text.toLowerCase().includes(needle))) return
      const optgroup = option.parentElement.tagName === "OPTGROUP" ? option.parentElement : null
      if (optgroup && optgroup !== group) {
        const header = document.createElement("li")
        header.className = "px-3 pt-2 pb-1 text-xs font-semibold uppercase text-gray-500"
        header.textContent = optgroup.label
        header.setAttribute("role", "presentation")
        this.list.append(header)
      }
      group = optgroup

      const item = document.createElement("li")
      item.id = `${this.list.id}-${this.items.length}`
      item.setAttribute("role", "option")
      item.setAttribute("aria-selected", option.selected ? "true" : "false")
      item.className = `cursor-pointer px-3 py-1.5 ${option.value === "" ? "italic text-gray-500" : ""} ${option.selected ? "font-semibold" : ""}`
      item.textContent = option.text
      // mousedown (not click) so the input doesn't blur and close the list first.
      item.addEventListener("mousedown", (event) => {
        event.preventDefault()
        this.pick(option)
      })
      item.addEventListener("mousemove", () => this.highlight(this.items.findIndex((entry) => entry.item === item), false))
      this.list.append(item)
      this.items.push({ item, option })
    })

    if (this.items.length === 0) {
      const empty = document.createElement("li")
      empty.className = "px-3 py-1.5 text-gray-500"
      empty.textContent = "No matches"
      this.list.append(empty)
    }

    const selectedIndex = this.items.findIndex((entry) => entry.option.selected)
    this.highlight(needle || selectedIndex < 0 ? 0 : selectedIndex, true)
  }

  highlight(index, scroll) {
    this.active = this.items.length ? Math.max(0, Math.min(index, this.items.length - 1)) : -1
    this.items.forEach(({ item }, i) => item.classList.toggle("bg-scout-blue/10", i === this.active))
    const current = this.items[this.active]
    if (current) {
      this.input.setAttribute("aria-activedescendant", current.item.id)
      if (scroll) current.item.scrollIntoView({ block: "nearest" })
    } else {
      this.input.removeAttribute("aria-activedescendant")
    }
  }

  pick(option) {
    const changed = this.element.value !== option.value
    this.element.value = option.value
    this.close()
    if (changed) this.element.dispatchEvent(new Event("change", { bubbles: true }))
  }

  keydown(event) {
    switch (event.key) {
      case "ArrowDown":
      case "ArrowUp":
        event.preventDefault()
        if (!this.isOpen) return this.open()
        this.highlight(this.active + (event.key === "ArrowDown" ? 1 : -1), true)
        break
      case "Enter":
        if (!this.isOpen) return
        event.preventDefault()
        if (this.items[this.active]) this.pick(this.items[this.active].option)
        break
      case "Escape":
        if (!this.isOpen) return
        event.preventDefault()
        this.close()
        this.input.select()
        break
      case "Tab":
        if (this.isOpen && this.typed && this.items[this.active]) this.pick(this.items[this.active].option)
        break
    }
  }
}
