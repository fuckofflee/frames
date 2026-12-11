import { toHex } from '../shared/model'

/** The dominant colours of a picture, most common first, skipping near-duplicates. */
export async function dominantColours(url: string, count = 6): Promise<string[]> {
  const img = new Image()
  img.crossOrigin = 'anonymous'
  img.src = url
  await img.decode()
  const side = 96
  const canvas = document.createElement('canvas')
  canvas.width = canvas.height = side
  const ctx = canvas.getContext('2d', { willReadFrequently: true })!
  ctx.drawImage(img, 0, 0, side, side)
  const data = ctx.getImageData(0, 0, side, side).data
  const buckets = new Map<number, { n: number; r: number; g: number; b: number }>()
  for (let i = 0; i < data.length; i += 4) {
    if (data[i + 3] < 128) continue
    const key = ((data[i] >> 4) << 8) | ((data[i + 1] >> 4) << 4) | (data[i + 2] >> 4)
    const v = buckets.get(key) ?? { n: 0, r: 0, g: 0, b: 0 }
    v.n++; v.r += data[i]; v.g += data[i + 1]; v.b += data[i + 2]
    buckets.set(key, v)
  }
  const picked: { r: number; g: number; b: number }[] = []
  for (const [, v] of [...buckets].sort((a, b) => b[1].n - a[1].n)) {
    const c = { r: v.r / v.n / 255, g: v.g / v.n / 255, b: v.b / v.n / 255 }
    if (picked.every(p => Math.hypot(p.r - c.r, p.g - c.g, p.b - c.b) > 0.16)) picked.push(c)
    if (picked.length === count) break
  }
  return picked.map(toHex)
}

export async function pickFromScreen(): Promise<string | undefined> {
  if (!window.EyeDropper) return undefined
  try { return (await new window.EyeDropper().open()).sRGBHex.toUpperCase() } catch { return undefined }
}

/** Black or white, whichever reads better on `hex` (same rule as the Mac app). */
export function inkOn(hex: string): '#000' | '#fff' {
  const m = /^#?([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})/i.exec(hex.trim())
  if (!m) return '#000'
  const lin = (v: number) => { const c = v / 255; return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4 }
  const [r, g, b] = [m[1], m[2], m[3]].map(x => lin(parseInt(x, 16)))
  return 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.18 ? '#000' : '#fff'
}
