import type { CanvasItem, Library, Moodboard, TextStyle, UUID } from './model'
import { fontScaleRange, textPoints, textSizeOf, uuid } from './model'

/** The five styles every library starts with, like a word processor's. Same ids as on the Mac. */
export const defaultTextStyles: TextStyle[] = [
  { id: '5F1E0000-0000-4000-8000-000000000001', name: 'Title', points: 56, bold: true },
  { id: '5F1E0000-0000-4000-8000-000000000002', name: 'Heading', points: 36, bold: true },
  { id: '5F1E0000-0000-4000-8000-000000000003', name: 'Subheading', points: 24, bold: true },
  { id: '5F1E0000-0000-4000-8000-000000000004', name: 'Body', points: 18 },
  { id: '5F1E0000-0000-4000-8000-000000000005', name: 'Caption', points: 13, color: '#8C8C8C', italic: true },
]

export const stylesOf = (lib: Library): TextStyle[] => lib.textStyles ?? defaultTextStyles

type Measure = (i: CanvasItem) => number
const setOrDelete = <K extends keyof CanvasItem>(i: CanvasItem, key: K, value: CanvasItem[K] | undefined) => {
  if (value === undefined || value === false) delete i[key]; else i[key] = value
}

/** Text only: takes the look of a style and remembers it. */
export function takeStyle(i: CanvasItem, style: TextStyle) {
  if (!('text' in i.content)) return
  const scale = style.points / textPoints[i.content.text._1]
  if (Math.abs(scale - 1) < 0.005) delete i.fontScale; else i.fontScale = Math.round(scale * 1000) / 1000
  setOrDelete(i, 'color', style.color)
  setOrDelete(i, 'font', style.font)
  setOrDelete(i, 'bold', style.bold)
  setOrDelete(i, 'italic', style.italic)
  setOrDelete(i, 'align', style.align && style.align !== 'left' ? style.align : undefined)
  i.textStyle = style.id
}

/** The look of a text element as a style, to save under a name. */
export function styleFromText(i: CanvasItem, name: string, id?: UUID): TextStyle | undefined {
  if (!('text' in i.content)) return undefined
  const s: TextStyle = { id: id ?? uuid(), name, points: Math.round(textSizeOf(i) * 10) / 10 }
  if (i.font) s.font = i.font
  if (i.color) s.color = i.color
  if (i.bold) s.bold = true
  if (i.italic) s.italic = true
  if (i.align && i.align !== 'left') s.align = i.align
  return s
}

/** Changes the look of the given text elements and measures them again. A direct change unhooks them from their style. */
export function restyleText(m: Moodboard, ids: Set<UUID>, change: (i: CanvasItem) => void, measure: Measure, keepsStyle = false) {
  for (const i of m.items) {
    if (!ids.has(i.id) || !('text' in i.content)) continue
    change(i)
    if (!keepsStyle) delete i.textStyle
    i.frame = [i.frame[0], [i.frame[1][0], measure(i)]]
  }
}

/** Text that takes a new size keeps its proportions, the way resizing it from a corner does. */
function grow(i: CanvasItem, before: number) {
  const after = textSizeOf(i)
  i.frame = [i.frame[0], [Math.max(i.frame[1][0] * after / Math.max(before, 1), 40), i.frame[1][1]]]
}

/** Sets text to an exact size in points. */
export function setTextPoints(m: Moodboard, ids: Set<UUID>, points: number, measure: Measure) {
  restyleText(m, ids, i => {
    if (!('text' in i.content)) return
    const before = textSizeOf(i)
    const scale = Math.min(Math.max(points / textPoints[i.content.text._1], fontScaleRange[0]), fontScaleRange[1])
    if (Math.abs(scale - 1) < 0.005) delete i.fontScale; else i.fontScale = Math.round(scale * 1000) / 1000
    grow(i, before)
  }, measure)
}

export function applyStyle(m: Moodboard, ids: Set<UUID>, style: TextStyle, measure: Measure) {
  restyleText(m, ids, i => { const before = textSizeOf(i); takeStyle(i, style); grow(i, before) }, measure, true)
}

function forEachMoodboard(lib: Library, change: (m: Moodboard) => void) {
  for (const p of lib.projects) for (const s of p.sections) if ('moodboard' in s.content) change(s.content.moodboard._0)
}

/** Adds a style, or changes one and every text element that uses it, on every board. */
export function saveStyle(lib: Library, style: TextStyle, measure: Measure) {
  const all = [...stylesOf(lib)]
  const k = all.findIndex(s => s.id === style.id)
  if (k >= 0) all[k] = style; else all.push(style)
  lib.textStyles = all
  forEachMoodboard(lib, m => {
    const ids = new Set(m.items.filter(i => i.textStyle === style.id).map(i => i.id))
    if (ids.size) applyStyle(m, ids, style, measure)
  })
}

/** Removes a style. Text that used it keeps its look. */
export function deleteStyle(lib: Library, id: UUID) {
  lib.textStyles = stylesOf(lib).filter(s => s.id !== id)
  forEachMoodboard(lib, m => { for (const i of m.items) if (i.textStyle === id) delete i.textStyle })
}
