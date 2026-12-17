// Tiny, failure-tolerant wrappers around localStorage for the wireless set.

const KEYS = {
  volume: "ham:volume",
  muted: "ham:muted",
  station: "ham:last-station",
}

function read(key) {
  try { return localStorage.getItem(key) } catch (_e) { return null }
}

function write(key, value) {
  try { localStorage.setItem(key, value) } catch (_e) { /* private mode, quota… */ }
}

export function loadVolume() {
  const v = parseFloat(read(KEYS.volume))
  return Number.isFinite(v) ? Math.min(1, Math.max(0, v)) : 0.8
}

export const saveVolume = (v) => write(KEYS.volume, String(v))
export const loadMuted = () => read(KEYS.muted) === "1"
export const saveMuted = (m) => write(KEYS.muted, m ? "1" : "0")

export function loadStation() {
  try {
    const s = JSON.parse(read(KEYS.station) || "null")
    return s && typeof s.stream_url === "string" ? s : null
  } catch (_e) {
    return null
  }
}

export const saveStation = (station) => write(KEYS.station, JSON.stringify(station))
