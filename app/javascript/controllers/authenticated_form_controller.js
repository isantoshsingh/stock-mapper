import { Controller } from "@hotwired/stimulus"

// Non-multipart form posts with App Bridge Bearer token for cookieless embedded auth.
export default class extends Controller {
  connect() {
    this.element.addEventListener("submit", this.submit)
  }

  disconnect() {
    this.element.removeEventListener("submit", this.submit)
  }

  submit = async (event) => {
    event.preventDefault()

    const submitter = event.submitter
    const methodInput = this.element.querySelector('input[name="_method"]')
    const method = (methodInput?.value || this.element.method || "post").toUpperCase()

    try {
      const token = await this.idToken()
      const body = new FormData(this.element)
      if (submitter?.name) {
        body.set(submitter.name, submitter.value)
      }

      const response = await fetch(this.element.action, {
        method: method === "GET" ? "GET" : "POST",
        headers: {
          Authorization: `Bearer ${token}`,
          Accept: "text/html,application/xhtml+xml",
          "X-Requested-With": "XMLHttpRequest"
        },
        body: method === "GET" ? undefined : body,
        redirect: "follow",
        credentials: "same-origin"
      })

      if (response.redirected) {
        window.location.assign(response.url)
        return
      }

      const html = await response.text()
      this.replaceBody(html)
    } catch (error) {
      window.alert(error?.message || "Request failed. Refresh and try again.")
    }
  }

  async idToken() {
    if (window.shopify?.idToken) {
      return window.shopify.idToken()
    }
    throw new Error("App Bridge is unavailable. Open the app inside Shopify Admin.")
  }

  // Replace body only so Stimulus's observer on documentElement can reconnect controllers.
  replaceBody(html) {
    const doc = new DOMParser().parseFromString(html, "text/html")
    if (doc.title) document.title = doc.title
    document.body.replaceWith(doc.body)
  }
}
