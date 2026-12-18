import { Controller } from "@hotwired/stimulus"

// A drop area around a multiple file <input>: files can be dropped on it or chosen by clicking (or with the keyboard,
// since the input itself stays focusable). Choices add up rather than replacing each other, each chosen file is
// previewed with a button to take it out again, and the input always holds exactly the listed files, so the form
// submits as usual. Without JavaScript the plain input still works.
export default class extends Controller {
  static targets = ["input", "zone", "list", "message"]
  static values = { maxFiles: Number, maxBytes: Number, types: Array }

  connect() {
    this.files = Array.from(this.inputTarget.files)
    this.depth = 0
    this.render()
  }

  disconnect() {
    this.revokePreviews()
  }

  // The input's own picker replaces its files; add the new ones to what was already chosen instead.
  choose() {
    this.add(Array.from(this.inputTarget.files))
  }

  // dragenter/dragleave fire for every child element, so count them to know when the drag really leaves.
  enter(event) {
    if (!this.dragsFiles(event)) return
    event.preventDefault()
    this.depth++
    this.zoneTarget.dataset.dragging = ""
  }

  over(event) {
    if (!this.dragsFiles(event)) return
    event.preventDefault()
    event.dataTransfer.dropEffect = "copy"
  }

  leave() {
    this.depth = Math.max(this.depth - 1, 0)
    if (this.depth === 0) delete this.zoneTarget.dataset.dragging
  }

  drop(event) {
    if (!this.dragsFiles(event)) return
    event.preventDefault()
    this.depth = 0
    delete this.zoneTarget.dataset.dragging
    this.add(Array.from(event.dataTransfer.files))
  }

  remove(event) {
    this.files.splice(Number(event.params.index), 1)
    this.showMessage("")
    this.sync()
  }

  // private

  add(newFiles) {
    const problems = []
    for (const file of newFiles) {
      if (this.files.some((chosen) => this.sameFile(chosen, file))) continue
      if (!this.acceptable(file)) {
        problems.push(`${file.name} isn't a photo or PDF`)
      } else if (file.size > this.maxBytesValue) {
        problems.push(`${file.name} is over ${this.formatSize(this.maxBytesValue)}`)
      } else if (this.files.length >= this.maxFilesValue) {
        problems.push(`only ${this.maxFilesValue} files can be added`)
        break
      } else {
        this.files.push(file)
      }
    }
    this.showMessage(problems.length ? `Not added: ${problems.join("; ")}.` : "")
    this.sync()
  }

  // Puts this.files into the input (DataTransfer is the only way to set an input's FileList) and redraws.
  sync() {
    const transfer = new DataTransfer()
    this.files.forEach((file) => transfer.items.add(file))
    this.inputTarget.files = transfer.files
    this.render()
  }

  render() {
    this.revokePreviews()
    this.listTarget.replaceChildren(...this.files.map((file, index) => this.item(file, index)))
    this.listTarget.hidden = this.files.length === 0
  }

  item(file, index) {
    const li = document.createElement("li")
    li.className = "relative flex items-center gap-3 rounded-md border border-gray-200 bg-white p-2 text-sm"

    if (file.type.startsWith("image/") && file.type !== "image/heic" && file.type !== "image/heif") {
      const img = document.createElement("img")
      img.src = this.preview(file)
      img.alt = ""
      img.className = "h-12 w-12 shrink-0 rounded object-cover"
      li.append(img)
    } else {
      const badge = document.createElement("span")
      badge.className = "flex h-12 w-12 shrink-0 items-center justify-center rounded bg-gray-100 text-xs font-semibold text-gray-600"
      badge.textContent = (file.name.split(".").pop() || "file").toUpperCase().slice(0, 4)
      li.append(badge)
    }

    const text = document.createElement("span")
    text.className = "min-w-0 flex-1"
    const name = document.createElement("span")
    name.className = "block truncate font-medium"
    name.textContent = file.name
    const size = document.createElement("span")
    size.className = "block text-gray-500"
    size.textContent = this.formatSize(file.size)
    text.append(name, size)
    li.append(text)

    const button = document.createElement("button")
    button.type = "button"
    button.className = "shrink-0 rounded-md px-2 py-1 text-red-600 hover:bg-red-50 cursor-pointer"
    button.textContent = "Remove"
    button.setAttribute("aria-label", `Remove ${file.name}`)
    button.dataset.action = "dropzone#remove"
    button.dataset.dropzoneIndexParam = index
    li.append(button)
    return li
  }

  preview(file) {
    const url = URL.createObjectURL(file)
    this.previews = [...(this.previews || []), url]
    return url
  }

  revokePreviews() {
    (this.previews || []).forEach((url) => URL.revokeObjectURL(url))
    this.previews = []
  }

  showMessage(text) {
    this.messageTarget.textContent = text
    this.messageTarget.hidden = text === ""
  }

  dragsFiles(event) {
    return Array.from(event.dataTransfer?.types || []).includes("Files")
  }

  // Some browsers leave a type blank (HEIC photos on Windows); the server checks the actual content anyway.
  acceptable(file) {
    if (file.type === "") return /\.(heic|heif|jpe?g|png|gif|webp|pdf)$/i.test(file.name)
    return this.typesValue.includes(file.type)
  }

  sameFile(a, b) {
    return a.name === b.name && a.size === b.size && a.lastModified === b.lastModified
  }

  formatSize(bytes) {
    if (bytes >= 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1).replace(/\.0$/, "")} MB`
    return `${Math.max(Math.round(bytes / 1024), 1)} KB`
  }
}
