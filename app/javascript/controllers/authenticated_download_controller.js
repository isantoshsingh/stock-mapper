import { Controller } from "@hotwired/stimulus"

// Token-authenticated blob download (no bare unauthenticated link reliance).
export default class extends Controller {
  async download(event) {
    event.preventDefault()
    const url = this.element.getAttribute("href")
    if (!url) return

    try {
      const token = await this.idToken()
      const response = await fetch(url, {
        headers: {
          Authorization: `Bearer ${token}`,
          Accept: "text/csv"
        },
        credentials: "same-origin"
      })
      if (!response.ok) throw new Error(`Download failed (${response.status})`)

      const blob = await response.blob()
      const objectUrl = URL.createObjectURL(blob)
      const anchor = document.createElement("a")
      const disposition = response.headers.get("Content-Disposition")
      const match = disposition && disposition.match(/filename="?([^"]+)"?/)
      anchor.href = objectUrl
      anchor.download = match ? match[1] : "exceptions.csv"
      document.body.appendChild(anchor)
      anchor.click()
      anchor.remove()
      URL.revokeObjectURL(objectUrl)
    } catch (error) {
      window.alert(error?.message || "Download failed.")
    }
  }

  async idToken() {
    if (window.shopify?.idToken) return window.shopify.idToken()
    throw new Error("App Bridge is unavailable. Open the app inside Shopify Admin.")
  }
}
