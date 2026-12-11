// YouTube videos can't be saved as files: a board keeps the thumbnail and plays the video in its
// place. Mirrors FramesCore/YouTube.swift.

const host = (u: URL) => u.hostname.toLowerCase()
const parse = (text: string) => { try { return new URL(text) } catch { return undefined } }

export function isYouTubeSite(text: string): boolean {
  const u = parse(text)
  if (!u) return false
  const h = host(u)
  return h === 'youtu.be' || h === 'youtube.com' || h.endsWith('.youtube.com') || h === 'youtube-nocookie.com' || h.endsWith('.youtube-nocookie.com')
}

/** The video an address shows: a watch page, a short, an embed, a short link, or one of the video's thumbnails. */
export function youTubeID(text: string): string | undefined {
  const u = parse(text)
  if (!u) return undefined
  const h = host(u)
  const parts = u.pathname.split('/').filter(Boolean)
  let found: string | null | undefined
  if (h === 'youtu.be') found = parts[0]
  else if (h === 'i.ytimg.com' || h.endsWith('.ytimg.com')) {
    const i = parts.findIndex(p => p === 'vi' || p === 'vi_webp')
    if (i >= 0) found = parts[i + 1]
  } else if (isYouTubeSite(text)) {
    if (parts[0] === 'watch') found = u.searchParams.get('v')
    else if (['shorts', 'embed', 'live', 'v'].includes(parts[0]) && parts.length > 1) found = parts[1]
  }
  return found && /^[A-Za-z0-9_-]{11}$/.test(found) ? found : undefined
}

/** Thumbnails to try, largest first. Not every video has the largest one. */
export const thumbnailCandidates = (id: string) => ['maxresdefault', 'sddefault', 'hqdefault'].map(n => `https://i.ytimg.com/vi/${id}/${n}.jpg`)

/** The video's page, starting at a moment when one is given. */
export function watchURL(id: string, seconds?: number): string {
  const u = new URL('https://www.youtube.com/watch')
  u.searchParams.set('v', id)
  if (seconds !== undefined && seconds >= 1) u.searchParams.set('t', `${Math.floor(seconds)}s`)
  return u.toString()
}

/** Where an address asks the video to start, from "t=83", "t=83s" or "t=1m23s". */
export function startSeconds(text: string): number {
  const u = parse(text)
  const value = (u?.searchParams.get('t') ?? u?.searchParams.get('start'))?.toLowerCase()
  if (!value) return 0
  const plain = /^\d+s?$/.test(value) ? parseInt(value, 10) : NaN
  if (!Number.isNaN(plain)) return Math.max(plain, 0)
  let total = 0, number = 0
  for (const c of value) {
    if (/\d/.test(c)) { number = number * 10 + Number(c); continue }
    if (c === 'h') total += number * 3600
    else if (c === 'm') total += number * 60
    else if (c === 's') total += number
    else return 0
    number = 0
  }
  return total + number
}

/** A page title without the " - YouTube" YouTube adds to it. */
export function videoTitle(pageTitle: string): string | undefined {
  let text = pageTitle.trim()
  if (text.endsWith(' - YouTube')) text = text.slice(0, -' - YouTube'.length)
  text = text.replace(/^\(\d+\+?\) /, '').trim()
  return !text || text === 'YouTube' ? undefined : text
}

/** The player shown on a board: YouTube's own embed, without its controls. */
export function embedURL(id: string, start: number): string {
  const q = new URLSearchParams({
    autoplay: '1', controls: '0', disablekb: '1', fs: '0', rel: '0', iv_load_policy: '3', playsinline: '1', start: String(start),
    origin: embedReferrer, widget_referrer: embedReferrer,
  })
  return `https://www.youtube-nocookie.com/embed/${id}?${q}`
}
/** Where the player says it is embedded: YouTube refuses to play for a page that doesn't say (errors 152 and 153). */
export const embedReferrer = 'https://github.com/fuckofflee/frames'
