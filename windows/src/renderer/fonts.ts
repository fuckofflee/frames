import { boardTextHTML, hasMarks } from '../shared/boardText'
import { useEffect, useState } from 'react'
import type { CanvasItem, FontSpecimen } from '../shared/model'
import { textSizeOf } from '../shared/model'

const loaded = new Map<string, Promise<void>>()
export const fontKey = (s: FontSpecimen) => `frames-${s.postScript.replace(/[^a-z0-9]/gi, '_')}`

/** Makes the typeface of a specimen usable: loads its file, or relies on it being installed. */
export function ensureFont(s: FontSpecimen): Promise<void> {
  if (!s.path) return Promise.resolve()
  const key = fontKey(s)
  let p = loaded.get(key)
  if (!p) {
    p = window.studio.readFont(s.path).then(async buffer => {
      const face = new FontFace(key, buffer)
      await face.load()
      document.fonts.add(face)
    }).catch(() => undefined)
    loaded.set(key, p)
  }
  return p
}
export function useFont(s: FontSpecimen): string {
  const [, tick] = useState(0)
  useEffect(() => { void ensureFont(s).then(() => tick(n => n + 1)) }, [s.path, s.postScript])
  return s.path ? `'${fontKey(s)}', '${s.family}', sans-serif` : `'${s.family}', sans-serif`
}

/** The CSS font family of a text element: its own typeface, else the app's. */
export const textFamily = (font?: string) => (font ? `'${font.replace(/'/g, '')}', var(--font)` : 'var(--font)')

/** The height a text element needs at its own width, in its own typeface. */
export function measureItem(i: CanvasItem): number {
  if (!('text' in i.content)) return i.frame[1][1]
  return measureText(i.content.text._0, textSizeOf(i), i.frame[1][0], { font: i.font, bold: i.bold, italic: i.italic })
}

/** The height a block of text needs at a given width, measured the way it is shown. */
let probe: HTMLDivElement | undefined
export function measureText(text: string, points: number, width: number, look: { font?: string; bold?: boolean; italic?: boolean } = {}): number {
  if (!probe) {
    probe = document.createElement('div')
    Object.assign(probe.style, { position: 'fixed', left: '-9999px', top: '0', visibility: 'hidden', whiteSpace: 'pre-wrap', overflowWrap: 'anywhere', lineHeight: '1.25', padding: '4px', fontFamily: 'var(--font)' })
    document.body.appendChild(probe)
  }
  probe.style.fontSize = `${points}px`
  probe.style.fontFamily = textFamily(look.font)
  probe.style.fontWeight = look.bold ? '700' : ''
  probe.style.fontStyle = look.italic ? 'italic' : ''
  probe.style.width = `${Math.max(width, 20)}px`
  const shown = text.endsWith('\n') || text === '' ? text + ' ' : text
  if (hasMarks(shown)) probe.innerHTML = boardTextHTML(shown); else probe.textContent = shown
  return Math.ceil(probe.getBoundingClientRect().height)
}

/** A mind map idea is as wide as its text on one line, within limits, as on the Mac. */
let ruler: CanvasRenderingContext2D | undefined
export function nodeWidth(text: string, points: number): number {
  if (!ruler) ruler = document.createElement('canvas').getContext('2d') ?? undefined
  let longest = 0
  if (ruler) {
    const family = getComputedStyle(document.documentElement).getPropertyValue('--font').trim() || 'system-ui, sans-serif'
    ruler.font = `${points}px ${family}`
    for (const line of text.split('\n')) longest = Math.max(longest, ruler.measureText(line).width)
  }
  return Math.min(Math.max(Math.ceil(longest) + 14, points * 4), 280)
}
