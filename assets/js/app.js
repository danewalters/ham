// Ham — the slow wireless.

import "phoenix_html"
import { Socket } from "phoenix"
import { LiveSocket } from "phoenix_live_view"
import { hooks as colocatedHooks } from "phoenix-colocated/ham"
import topbar from "../vendor/topbar"
import { Receiver } from "./hooks/receiver"

// One id per page load. The page LiveViews and the sticky wireless set all
// send it, so they can talk to each other without crossing into other tabs.
const tab = (
  window.crypto?.randomUUID?.() ||
  `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 12)}`
).replace(/[^A-Za-z0-9_-]/g, "")

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: { _csrf_token: csrfToken, tab },
  hooks: { ...colocatedHooks, Receiver },
})

// A thin vermilion thread across the top while pages change.
topbar.config({ barColors: { 0: "#b5452f" }, barThickness: 2, shadowColor: "rgba(0,0,0,0)" })
window.addEventListener("phx:page-loading-start", (_info) => topbar.show(300))
window.addEventListener("phx:page-loading-stop", (_info) => topbar.hide())

// Station logos come from all over the web. They fade in over the monogram
// once loaded; broken ones and tracking-pixel-sized ones are quietly dropped
// so the monogram shows instead.
const avatarImage = (el) => el instanceof HTMLImageElement && el.closest(".avatar")
const settleAvatar = (img) => {
  if (img.naturalWidth < 16) img.remove()
  else img.dataset.loaded = ""
}
document.addEventListener("error", (e) => avatarImage(e.target) && e.target.remove(), true)
document.addEventListener("load", (e) => avatarImage(e.target) && settleAvatar(e.target), true)
// Logos from the first paint may have finished before this script ran.
document.querySelectorAll(".avatar img").forEach((img) => {
  if (img.complete) img.naturalWidth ? settleAvatar(img) : img.remove()
})

liveSocket.connect()
window.liveSocket = liveSocket

if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({ detail: reloader }) => {
    reloader.enableServerLogs()

    // Hold "c" (caller) or "d" (definition) and click to open the HEEx source.
    let keyDown
    window.addEventListener("keydown", (e) => (keyDown = e.key))
    window.addEventListener("keyup", (_e) => (keyDown = null))
    window.addEventListener(
      "click",
      (e) => {
        if (keyDown === "c") {
          e.preventDefault()
          e.stopImmediatePropagation()
          reloader.openEditorAtCaller(e.target)
        } else if (keyDown === "d") {
          e.preventDefault()
          e.stopImmediatePropagation()
          reloader.openEditorAtDef(e.target)
        }
      },
      true
    )

    window.liveReloader = reloader
  })
}
