// The Receiver: the <audio> element behind the wireless set.
//
// The server (PlayerLive) decides *what* plays; this hook only does it and
// reports back. Every command carries a `tune` number, and every report we
// send echoes the number we are currently working on – so the server can
// drop late reports that belong to a stream we have already left.

import { id3Title } from "./id3"
import * as store from "./storage"

const MAX_RETRIES = 3
const STALL_GRACE_MS = 1500

let hlsModule = null
const loadHls = () => (hlsModule ||= import("../../vendor/hls.light.mjs").then((m) => m.default))

const isTyping = (el) =>
  el && (el.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName))

const isHls = (station) => station.hls || /\.m3u8(\?|$)/i.test(station.stream_url)

export const Receiver = {
  mounted() {
    this.audio = this.el.querySelector("audio")
    this.tune = 0
    this.wantPlay = false
    this.station = null
    this.hls = null
    this.retries = 0
    this.retryTimer = null
    this.stallTimer = null
    this.quietUntil = 0
    this.lastTrack = null
    this.volume = store.loadVolume()
    this.muted = store.loadMuted()

    this.bindAudio()
    this.bindVolume()
    this.bindKeys()
    this.bindMediaSession()
    this.applyVolume()

    // Remember the last station in standby only – never autoplay.
    const last = store.loadStation()
    if (last) {
      this.station = last
      this.pushEvent("restore", { station: last })
    }

    this.handleEvent("radio:play", ({ tune, station }) => this.play(tune, station))
    this.handleEvent("radio:stop", ({ tune }) => this.stop(tune))
  },

  destroyed() {
    this.clearTimers()
    this.detach()
    window.removeEventListener("keydown", this.onKeydown)
    window.removeEventListener("ham:finder", this.onFinder)
  },

  // ── Commands ──────────────────────────────────────────────────────────

  play(tune, station) {
    this.tune = tune
    this.station = station
    this.wantPlay = true
    this.retries = 0
    this.lastTrack = null
    store.saveStation(station)
    this.connect()
  },

  stop(tune) {
    this.tune = tune
    this.wantPlay = false
    this.clearTimers()
    this.detach()
    this.report("stopped")
    this.setPlaybackState("paused")
  },

  // ── Connecting ────────────────────────────────────────────────────────

  connect() {
    const tune = this.tune
    this.clearTimers()
    this.detach()
    // Tearing down the old source fires a late "pause"; don't mistake it
    // for the listener pausing from the OS or headphones.
    this.quietUntil = performance.now() + 1500
    this.audio.volume = this.volume
    this.audio.muted = this.muted
    this.updateMetadata()

    const nativeHls = this.audio.canPlayType("application/vnd.apple.mpegurl") !== ""

    if (isHls(this.station) && !nativeHls) {
      loadHls()
        .then((Hls) => {
          if (tune !== this.tune || !this.wantPlay) return
          if (!Hls.isSupported()) return this.fail("This browser can't play HLS streams.")

          const hls = new Hls({ maxBufferLength: 30, backBufferLength: 30 })
          this.hls = hls
          hls.on(Hls.Events.MANIFEST_PARSED, () => tune === this.tune && this.start())
          hls.on(Hls.Events.FRAG_PARSING_METADATA, (_event, data) => {
            if (tune !== this.tune) return
            for (const sample of data.samples || []) {
              const title = id3Title(sample.data)
              if (title) return this.track(title)
            }
          })
          hls.on(Hls.Events.ERROR, (_event, data) => {
            if (data.fatal && tune === this.tune) this.retry()
          })
          hls.loadSource(this.station.stream_url)
          hls.attachMedia(this.audio)
        })
        .catch(() => tune === this.tune && this.fail("Couldn't load the HLS decoder."))
    } else {
      this.audio.src = this.station.stream_url
      this.start()
    }
  },

  start() {
    const tune = this.tune
    const attempt = this.audio.play()
    if (!attempt || !attempt.catch) return

    attempt.catch((err) => {
      if (tune !== this.tune || !this.wantPlay || err.name === "AbortError") return
      if (err.name === "NotAllowedError") return this.fail("The browser wants a click first — press play.")
      this.retry()
    })
  },

  retry() {
    // Both the "error" event and a rejected play() can land here for the
    // same failure; a pending retry already covers it.
    if (!this.wantPlay || this.retryTimer) return
    if (this.retries >= MAX_RETRIES) {
      return this.fail("Couldn't hold the signal. Try again, or choose another station.")
    }

    this.retries += 1
    this.report("tuning")
    this.detach()

    const tune = this.tune
    this.retryTimer = setTimeout(() => {
      this.retryTimer = null
      if (tune === this.tune && this.wantPlay) this.connect()
    }, 1200 * this.retries)
  },

  fail(message) {
    this.wantPlay = false
    this.clearTimers()
    this.detach()
    this.report("error", message)
    this.setPlaybackState("none")
  },

  detach() {
    if (this.hls) {
      try { this.hls.destroy() } catch (_e) { /* already gone */ }
      this.hls = null
    }
    if (this.audio.getAttribute("src")) {
      this.audio.pause()
      this.audio.removeAttribute("src")
      this.audio.load()
    }
  },

  clearTimers() {
    clearTimeout(this.retryTimer)
    clearTimeout(this.stallTimer)
    this.retryTimer = null
    this.stallTimer = null
  },

  // ── Reporting ─────────────────────────────────────────────────────────

  report(status, error = null) {
    this.pushEvent("status", { tune: this.tune, status, error })
  },

  track(title) {
    if (title === this.lastTrack) return
    this.lastTrack = title
    this.pushEvent("track", { tune: this.tune, title })
    this.updateMetadata()
  },

  // ── Wiring ────────────────────────────────────────────────────────────

  bindAudio() {
    const a = this.audio

    a.addEventListener("playing", () => {
      clearTimeout(this.stallTimer)
      this.stallTimer = null
      this.retries = 0
      this.report("playing")
      this.setPlaybackState("playing")
    })

    const onStall = () => {
      if (!this.wantPlay || this.stallTimer) return
      // Brief hiccups are normal for live radio; only say so if it lingers.
      this.stallTimer = setTimeout(() => {
        this.stallTimer = null
        if (this.wantPlay && (a.paused || a.readyState < 3)) this.report("tuning")
      }, STALL_GRACE_MS)
    }
    a.addEventListener("waiting", onStall)
    a.addEventListener("stalled", onStall)

    a.addEventListener("error", () => {
      if (!this.wantPlay || (!a.getAttribute("src") && !this.hls)) return
      this.retry()
    })

    // Live streams shouldn't end; when one does, the connection dropped.
    a.addEventListener("ended", () => this.wantPlay && this.retry())

    // Paused from outside (OS media keys, headphones unplugged…): let the
    // server decide, so the whole UI stays consistent.
    a.addEventListener("pause", () => {
      if (!this.wantPlay || a.ended || performance.now() < this.quietUntil) return
      this.pushEvent("stop", {})
    })
  },

  bindVolume() {
    this.slider = document.getElementById("volume-slider")
    this.muteBtn = document.getElementById("volume-mute")

    this.slider?.addEventListener("input", (e) => {
      this.volume = Math.min(1, Math.max(0, parseFloat(e.target.value) || 0))
      this.muted = this.volume === 0
      this.applyVolume()
    })

    this.muteBtn?.addEventListener("click", () => {
      this.muted = !this.muted
      if (!this.muted && this.volume === 0) this.volume = 0.6
      this.applyVolume()
    })
  },

  applyVolume() {
    this.audio.volume = this.volume
    this.audio.muted = this.muted
    store.saveVolume(this.volume)
    store.saveMuted(this.muted)

    const level = this.muted ? 0 : this.volume
    if (this.slider) {
      this.slider.value = String(level)
      this.slider.style.setProperty("--fill", `${Math.round(level * 100)}%`)
      this.slider.setAttribute("aria-valuetext", `${Math.round(level * 100)}%`)
    }
    if (this.muteBtn) {
      this.muteBtn.dataset.muted = String(this.muted)
      this.muteBtn.setAttribute("aria-pressed", String(this.muted))
    }
  },

  bindKeys() {
    this.onKeydown = (e) => {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") {
        e.preventDefault()
        this.pushEvent("finder:toggle", {})
        return
      }

      const dialogOpen = document.querySelector("[role=dialog]")
      if (
        e.code === "Space" && !e.metaKey && !e.ctrlKey && !e.altKey && !dialogOpen &&
        !isTyping(e.target) && !e.target.closest("button, a, [role=button]")
      ) {
        e.preventDefault()
        this.pushEvent("toggle", {})
      }
    }

    this.onFinder = () => this.pushEvent("finder:open", {})

    window.addEventListener("keydown", this.onKeydown)
    window.addEventListener("ham:finder", this.onFinder)
  },

  bindMediaSession() {
    if (!("mediaSession" in navigator)) return
    const set = (action, fn) => {
      try { navigator.mediaSession.setActionHandler(action, fn) } catch (_e) { /* unsupported */ }
    }
    set("play", () => this.pushEvent("play", {}))
    set("pause", () => this.pushEvent("stop", {}))
    set("stop", () => this.pushEvent("stop", {}))
    set("previoustrack", () => this.pushEvent("step", { dir: "prev" }))
    set("nexttrack", () => this.pushEvent("step", { dir: "next" }))
  },

  updateMetadata() {
    if (!("mediaSession" in navigator) || !this.station || !window.MediaMetadata) return
    const s = this.station
    navigator.mediaSession.metadata = new MediaMetadata({
      title: this.lastTrack || s.name,
      artist: this.lastTrack ? s.name : s.country || "Ham",
      album: "Ham · the slow wireless",
      artwork: s.favicon ? [{ src: s.favicon }] : [],
    })
  },

  setPlaybackState(state) {
    if ("mediaSession" in navigator) navigator.mediaSession.playbackState = state
  },
}
