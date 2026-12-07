import { Controller } from "@hotwired/stimulus"

// Multipart upload with App Bridge ID token (Bearer). Avoids third-party cookie dependency.
export default class extends Controller {
  static targets = ["file", "submit", "error", "filename"]

  connect() {
    this.uploading = false
    this.element.addEventListener("submit", this.submit)
    if (this.hasSubmitTarget) this.submitTarget.addEventListener("click", this.submit)
    if (this.hasFileTarget) {
      this.fileTarget.addEventListener("droprejected", this.rejectFile)
      this.fileTarget.addEventListener("change", this.fileChanged)
      this.fileTarget.addEventListener("input", this.fileChanged)
    }
    this.fileChanged()
  }

  disconnect() {
    this.element.removeEventListener("submit", this.submit)
    if (this.hasSubmitTarget) this.submitTarget.removeEventListener("click", this.submit)
    if (this.hasFileTarget) {
      this.fileTarget.removeEventListener("droprejected", this.rejectFile)
      this.fileTarget.removeEventListener("change", this.fileChanged)
      this.fileTarget.removeEventListener("input", this.fileChanged)
    }
  }

  fileChanged = () => {
    this.clearError()
    this.updateFilename()
  }

  updateFilename(message) {
    if (!this.hasFilenameTarget) return
    if (message) {
      this.filenameTarget.textContent = message
      return
    }
    const file = this.selectedFile()
    this.filenameTarget.textContent = file ? file.name : "No file selected"
  }

  rejectFile = () => {
    this.showError("Only .csv or .txt files are accepted.")
  }

  selectedFile() {
    const field = this.hasFileTarget ? this.fileTarget : this.element.querySelector("s-drop-zone, input[type='file']")
    const hostFile = field?.files?.[0]
    if (hostFile) return hostFile

    const input = field?.shadowRoot?.querySelector("input[type='file']") || this.element.querySelector("input[type='file']")
    return input?.files?.[0] || null
  }

  submit = async (event) => {
    event.preventDefault()
    if (this.uploading) return

    this.clearError()

    const file = this.selectedFile()
    if (!file) {
      this.showError("Please choose a CSV or TXT file.")
      return
    }

    this.uploading = true
    this.setBusy(true)
    this.updateFilename(`Uploading ${file.name}…`)

    try {
      let response = await this.postFile(file, await this.idToken())
      if (response.status === 401) {
        response = await this.postFile(file, await this.idToken())
      }

      if (response.redirected) {
        window.location.assign(response.url)
        return
      }

      if (!response.ok) {
        await this.handleFailure(response)
        return
      }

      window.location.assign(response.url || this.element.action)
    } catch (error) {
      this.showError(error?.message || "Upload failed. Refresh and try again.")
    } finally {
      this.uploading = false
      this.setBusy(false)
      if (this.hasFilenameTarget && this.filenameTarget.textContent?.startsWith("Uploading ")) {
        this.updateFilename()
      }
    }
  }

  async postFile(file, token) {
    const body = new FormData(this.element)
    body.set("file", file)
    return fetch(this.uploadUrl(), {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`,
        Accept: "text/html,application/xhtml+xml",
        "X-Requested-With": "XMLHttpRequest"
      },
      body,
      redirect: "follow",
      credentials: "same-origin"
    })
  }

  uploadUrl() {
    const url = new URL(this.element.action, window.location.href)
    const current = new URL(window.location.href)
    for (const key of ["shop", "host", "embedded"]) {
      const value = current.searchParams.get(key)
      if (value && !url.searchParams.get(key)) url.searchParams.set(key, value)
    }
    return url.toString()
  }

  async handleFailure(response) {
    const contentType = response.headers.get("content-type") || ""
    if (contentType.includes("text/html")) {
      this.replaceDocument(await response.text())
      return
    }

    if (response.status === 401) {
      this.showError("Session expired. Refresh the app and try again.")
      return
    }

    this.showError(`Upload failed (${response.status}). Try again.`)
  }

  setBusy(busy) {
    if (this.hasSubmitTarget) this.submitTarget.disabled = busy
    if (this.hasFileTarget) this.fileTarget.disabled = busy
  }

  async idToken() {
    if (window.shopify?.idToken) {
      return window.shopify.idToken()
    }
    throw new Error("App Bridge is unavailable. Open the app inside Shopify Admin.")
  }

  showError(message) {
    if (!this.hasErrorTarget) return
    this.errorTarget.textContent = message
    this.errorTarget.hidden = false
  }

  clearError() {
    if (!this.hasErrorTarget) return
    this.errorTarget.textContent = ""
    this.errorTarget.hidden = true
  }

  // Replace body only so Stimulus's observer on documentElement can reconnect controllers.
  replaceDocument(html) {
    const doc = new DOMParser().parseFromString(html, "text/html")
    if (doc.title) document.title = doc.title
    document.body.replaceWith(doc.body)
  }
}
