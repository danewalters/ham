// Reads "Artist – Title" from an ID3v2 tag, as carried in HLS timed metadata.

const ENCODINGS = ["iso-8859-1", "utf-16", "utf-16be", "utf-8"]

function syncsafe(b, i) {
  return ((b[i] & 0x7f) << 21) | ((b[i + 1] & 0x7f) << 14) | ((b[i + 2] & 0x7f) << 7) | (b[i + 3] & 0x7f)
}

function textFrame(bytes) {
  if (bytes.length < 2) return ""
  const encoding = ENCODINGS[bytes[0]] || "utf-8"
  try {
    return new TextDecoder(encoding).decode(bytes.subarray(1)).replace(/\u0000+$/g, "").trim()
  } catch (_e) {
    return ""
  }
}

export function id3Title(data) {
  if (!(data instanceof Uint8Array) || data.length < 10) return null
  if (data[0] !== 0x49 || data[1] !== 0x44 || data[2] !== 0x33) return null // "ID3"

  const major = data[3]
  const end = Math.min(data.length, 10 + syncsafe(data, 6))
  const frames = {}
  let pos = 10

  while (pos + 10 <= end) {
    const id = String.fromCharCode(data[pos], data[pos + 1], data[pos + 2], data[pos + 3])
    if (!/^[A-Z0-9]{4}$/.test(id)) break
    const size = major >= 4
      ? syncsafe(data, pos + 4)
      : ((data[pos + 4] << 24) | (data[pos + 5] << 16) | (data[pos + 6] << 8) | data[pos + 7]) >>> 0
    pos += 10
    if (size <= 0 || pos + size > end) break
    if ((id === "TIT2" || id === "TPE1") && !frames[id]) frames[id] = textFrame(data.subarray(pos, pos + size))
    pos += size
  }

  const { TPE1: artist, TIT2: title } = frames
  if (artist && title) return `${artist} – ${title}`
  return title || artist || null
}
