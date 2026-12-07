import { Controller } from "@hotwired/stimulus"

// Multipart upload with App Bridge ID token (Bearer). Avoids third-party cookie dependency.
export default class extends Controller {
  static targets = ["file", "submit", "error"]

  connect() {
    this.element.addEventListener("submit", this.submit)
  }

  disconnect() {
    this.element.removeEventListener("submit", this.submit)
  }

  submit = async (event) => {
    event.preventDefault()
    this.clearError()

    const fileInput = this.hasFileTarget ? this.fileTarget : this.element.querySelector('input[type="file"]')
    if (!fileInput?.files?.length) {
      this.showError("Please choose a CSV or TXT file.")
      return
    }

    if (this.hasSubmitTarget) this.submitTarget.disabled = true

    try {
      const token = await this.idToken()
      const body = new FormData(this.element)
      const response = await fetch(this.element.action, {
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

      if (response.redirected) {
        window.location.assign(response.url)
        return
      }

      if (!response.ok) {
        const html = await response.text()
        this.replaceDocument(html)
        return
      }

      window.location.assign(response.url || this.element.action)
    } catch (error) {
      this.showError(error?.message || "Upload failed. Refresh and try again.")
      if (this.hasSubmitTarget) this.submitTarget.disabled = false
    }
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
