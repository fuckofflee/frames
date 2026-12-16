import {
  AssetRef, CanvasItem, FontSpecimen, Moodboard, Point, Rect, Size, Storyboard, Stroke, UUID, Viewport,
  Library, aspectRatio, aspectValue, boardRemove, fontScaleRange, moodboardOf, parseHex, storyboardOf, textPoints, uuid, StoryboardFrame, BoardSection, MindLink,
} from './model'
import { isMindMap, layoutMindMap, link, parentOf, place as placeUnder, pruneMindMap } from './mindmap'

// MARK: Rectangles

export const rect = (x: number, y: number, w: number, h: number): Rect => [[x, y], [w, h]]
export const rx = (r: Rect) => r[0][0]
export const ry = (r: Rect) => r[0][1]
export const rw = (r: Rect) => r[1][0]
export const rh = (r: Rect) => r[1][1]
export const maxX = (r: Rect) => rx(r) + rw(r)
export const maxY = (r: Rect) => ry(r) + rh(r)
export const midX = (r: Rect) => rx(r) + rw(r) / 2
export const midY = (r: Rect) => ry(r) + rh(r) / 2
export const offsetRect = (r: Rect, dx: number, dy: number): Rect => rect(rx(r) + dx, ry(r) + dy, rw(r), rh(r))
export function unionRects(rs: Rect[]): Rect {
  if (!rs.length) return rect(0, 0, 0, 0)
  const x0 = Math.min(...rs.map(rx)), y0 = Math.min(...rs.map(ry))
  return rect(x0, y0, Math.max(...rs.map(maxX)) - x0, Math.max(...rs.map(maxY)) - y0)
}
export const intersects = (a: Rect, b: Rect) => rx(a) < maxX(b) && maxX(a) > rx(b) && ry(a) < maxY(b) && maxY(a) > ry(b)

/** Rotates a vector clockwise on a y-down canvas. */
export function rotateVector(v: [number, number], degrees: number): [number, number] {
  const a = (degrees * Math.PI) / 180
  return [v[0] * Math.cos(a) - v[1] * Math.sin(a), v[0] * Math.sin(a) + v[1] * Math.cos(a)]
}
/** The upright box around a rectangle turned about its centre. */
export function turnedBounds(r: Rect, degrees: number): Rect {
  if (!degrees) return r
  const a = (degrees * Math.PI) / 180
  const w = Math.abs(rw(r) * Math.cos(a)) + Math.abs(rh(r) * Math.sin(a))
  const h = Math.abs(rw(r) * Math.sin(a)) + Math.abs(rh(r) * Math.cos(a))
  return rect(midX(r) - w / 2, midY(r) - h / 2, w, h)
}

export type Corner = 'topLeft' | 'topRight' | 'bottomLeft' | 'bottomRight'
export const corners: Corner[] = ['topLeft', 'topRight', 'bottomLeft', 'bottomRight']
const isLeft = (c: Corner) => c === 'topLeft' || c === 'bottomLeft'
const isTop = (c: Corner) => c === 'topLeft' || c === 'topRight'
export const minimumSide = 40

/** Resizes from a corner, keeping proportions and the opposite corner. */
export function resizeFromCorner(r: Rect, corner: Corner, delta: [number, number]): Rect {
  const w = rw(r), h = rh(r)
  if (w <= 0 || h <= 0) return r
  const dx = isLeft(corner) ? -delta[0] : delta[0]
  const dy = isTop(corner) ? -delta[1] : delta[1]
  const change = (dx * w + dy * h) / (w * w + h * h)
  const factor = Math.max(1 + change, minimumSide / Math.min(w, h))
  const nw = w * factor, nh = h * factor
  return rect(isLeft(corner) ? maxX(r) - nw : rx(r), isTop(corner) ? maxY(r) - nh : ry(r), nw, nh)
}
/** Resizing a turned item: the opposite corner stays where it appears. `free` (Shift) lets width and height change apart. */
export function resizeTurned(r: Rect, corner: Corner, delta: [number, number], degrees: number, free = false): Rect {
  const local = rotateVector(delta, -degrees)
  return keepingCorner(r, corner, free ? resizeFreely(r, corner, local) : resizeFromCorner(r, corner, local), degrees)
}
/** Moves the dragged corner wherever the pointer goes; the opposite corner stays. */
export function resizeFreely(r: Rect, corner: Corner, delta: [number, number]): Rect {
  const w = Math.max(rw(r) + (isLeft(corner) ? -delta[0] : delta[0]), Math.min(minimumSide, rw(r)))
  const h = Math.max(rh(r) + (isTop(corner) ? -delta[1] : delta[1]), Math.min(minimumSide, rh(r)))
  return rect(isLeft(corner) ? maxX(r) - w : rx(r), isTop(corner) ? maxY(r) - h : ry(r), w, h)
}
/** Cropping by dragging a corner (Alt): the picture stays where it is and the frame shows more or less
 *  of it, never past its edges. Gives the new frame and the part shown, undefined for all of it. */
export function cropResize(r: Rect, corner: Corner, delta: [number, number], degrees: number, crop?: Rect): { frame: Rect; crop?: Rect } {
  const c = crop && rw(crop) > 0 && rh(crop) > 0 ? crop : rect(0, 0, 1, 1)
  const fw = rw(r) / rw(c), fh = rh(r) / rh(c)
  const fx = rx(r) - rx(c) * fw, fy = ry(r) - ry(c) * fh
  const [dx, dy] = rotateVector(delta, -degrees)
  const minW = Math.min(minimumSide, rw(r)), minH = Math.min(minimumSide, rh(r))
  let x0 = rx(r), x1 = maxX(r), y0 = ry(r), y1 = maxY(r)
  if (isLeft(corner)) x0 = Math.min(Math.max(x0 + dx, fx), x1 - minW); else x1 = Math.max(Math.min(x1 + dx, fx + fw), x0 + minW)
  if (isTop(corner)) y0 = Math.min(Math.max(y0 + dy, fy), y1 - minH); else y1 = Math.max(Math.min(y1 + dy, fy + fh), y0 + minH)
  const frame = rect(x0, y0, x1 - x0, y1 - y0)
  const shown = rect((x0 - fx) / fw, (y0 - fy) / fh, (x1 - x0) / fw, (y1 - y0) / fh)
  const whole = rx(shown) < 0.001 && ry(shown) < 0.001 && rw(shown) > 0.999 && rh(shown) > 0.999
  return { frame: keepingCorner(r, corner, frame, degrees), crop: whole ? undefined : shown }
}
/** Moves a resized frame so the corner opposite the dragged one stays where it appears on a turned item. */
function keepingCorner(r: Rect, corner: Corner, resized: Rect, degrees: number): Rect {
  if (!degrees) return resized
  const anchor: Point = [isLeft(corner) ? maxX(r) : rx(r), isTop(corner) ? maxY(r) : ry(r)]
  const shown = (q: Rect): Point => { const v = rotateVector([anchor[0] - midX(q), anchor[1] - midY(q)], degrees); return [midX(q) + v[0], midY(q) + v[1]] }
  const before = shown(r), after = shown(resized)
  return offsetRect(resized, before[0] - after[0], before[1] - after[1])
}

export interface Snap { dx: number; dy: number; vertical?: number; horizontal?: number }
export function snapRect(moving: Rect, others: Rect[], threshold: number): Snap {
  const best = (mine: number[], theirs: number[]) => {
    let found: { shift: number; line: number } | undefined
    for (const a of mine) for (const b of theirs)
      if (Math.abs(b - a) <= threshold && (!found || Math.abs(b - a) < Math.abs(found.shift))) found = { shift: b - a, line: b }
    return found
  }
  const x = best([rx(moving), midX(moving), maxX(moving)], others.flatMap(o => [rx(o), midX(o), maxX(o)]))
  const y = best([ry(moving), midY(moving), maxY(moving)], others.flatMap(o => [ry(o), midY(o), maxY(o)]))
  return { dx: x?.shift ?? 0, dy: y?.shift ?? 0, vertical: x?.line, horizontal: y?.line }
}

/** Initial frames for new images: original proportions in a short cluster centred on a point. */
export function placement(assets: AssetRef[], centre: Point, longSide = 300, gap = 16): Rect[] {
  const sizes = assets.map((a): Size => { const r = aspectRatio(a); return r >= 1 ? [longSide, longSide / r] : [longSide * r, longSide] })
  const perRow = Math.max(1, Math.ceil(Math.sqrt(sizes.length)))
  const rects: Rect[] = []
  let y = 0
  for (let start = 0; start < sizes.length; start += perRow) {
    const row = sizes.slice(start, start + perRow)
    let x = 0
    for (const s of row) { rects.push(rect(x, y, s[0], s[1])); x += s[0] + gap }
    y += Math.max(...row.map(s => s[1])) + gap
  }
  const box = unionRects(rects)
  return rects.map(r => offsetRect(r, centre[0] - midX(box), centre[1] - midY(box)))
}

// MARK: Viewport (the stored offset is relative to the middle of the window)

export const scaleRange: [number, number] = [0.1, 4]
/** Between the stored viewport (as both apps save it) and one measured from the top-left of a view of `size`. */
/** A saved view on screen. A broken one (from an old or synced library) shows the board at its actual size rather than freezing the window. */
export const onScreen = (v: Viewport, size: Size): Viewport => {
  const ok = (n: unknown): n is number => typeof n === 'number' && Number.isFinite(n)
  const scale = ok(v?.scale) && v.scale > 0 ? Math.min(Math.max(v.scale, scaleRange[0]), scaleRange[1]) : 1
  const [x, y] = Array.isArray(v?.offset) && ok(v.offset[0]) && ok(v.offset[1]) ? v.offset : [0, 0]
  return { offset: [x + size[0] / 2, y + size[1] / 2], scale }
}
export const toStored = (v: Viewport, size: Size): Viewport => ({ offset: [v.offset[0] - size[0] / 2, v.offset[1] - size[1] / 2], scale: v.scale })
export const toCanvas = (v: Viewport, p: Point): Point => [(p[0] - v.offset[0]) / v.scale, (p[1] - v.offset[1]) / v.scale]
export const toScreen = (v: Viewport, r: Rect): Rect => rect(rx(r) * v.scale + v.offset[0], ry(r) * v.scale + v.offset[1], rw(r) * v.scale, rh(r) * v.scale)
export function zoomed(v: Viewport, scale: number, anchor: Point): Viewport {
  const s = Math.min(Math.max(scale, scaleRange[0]), scaleRange[1])
  const p = toCanvas(v, anchor)
  return { offset: [anchor[0] - p[0] * s, anchor[1] - p[1] * s], scale: s }
}
/** The view that shows `content` whole, never zoomed in past `most`. */
export function fitting(content: Rect, size: Size, padding = 60, most = 1): Viewport {
  if (rw(content) <= 0 || rh(content) <= 0) return { offset: [0, 0], scale: 1 }
  const s = Math.max(Math.min((size[0] - padding * 2) / rw(content), (size[1] - padding * 2) / rh(content), most, scaleRange[1]), scaleRange[0])
  return { offset: [size[0] / 2 - midX(content) * s, size[1] / 2 - midY(content) * s], scale: s }
}

// MARK: Items

export const itemRotation = (i: CanvasItem) => i.rotation ?? 0
export const itemBounds = (i: CanvasItem) => turnedBounds(i.frame, itemRotation(i))
export const itemAsset = (i: CanvasItem): AssetRef | undefined => ('image' in i.content ? i.content.image._0 : undefined)
export function contentAspect(i: CanvasItem): number | undefined {
  const a = itemAsset(i)
  if (!a) return undefined
  const c = i.crop ?? rect(0, 0, 1, 1)
  return (aspectRatio(a) * rw(c)) / rh(c)
}

export function textHeight(text: string, points: number, width: number, measure?: (t: string, p: number, w: number) => number): number {
  if (measure) return measure(text, points, width)
  const chars = Math.max(1, Math.floor((width - 8) / (points * 0.52)))
  let lines = 0
  for (const line of (text || ' ').split('\n')) lines += Math.max(1, Math.ceil(line.length / chars))
  return Math.ceil(lines * points * 1.25) + 8
}

// MARK: Moodboard operations

export const updateItem = (m: Moodboard, id: UUID, change: (i: CanvasItem) => void) => { const i = m.items.find(x => x.id === id); if (i) change(i) }
export const removeItems = (m: Moodboard, ids: Set<UUID>) => { m.items = m.items.filter(i => !ids.has(i.id)); pruneMindMap(m) }
export const bringToFront = (m: Moodboard, ids: Set<UUID>) => { m.items = [...m.items.filter(i => !ids.has(i.id)), ...m.items.filter(i => ids.has(i.id))] }
export const sendToBack = (m: Moodboard, ids: Set<UUID>) => { m.items = [...m.items.filter(i => ids.has(i.id)), ...m.items.filter(i => !ids.has(i.id))] }
/** Moves each of these up one layer: just above the next item over it that it overlaps, so every press shows. */
export function bringForward(m: Moodboard, ids: Set<UUID>): boolean {
  const items = [...m.items]
  let moved = false
  for (let i = items.length - 1; i >= 0; i--) {
    if (!ids.has(items[i].id)) continue
    const b = itemBounds(items[i])
    let j = i + 1
    while (j < items.length && (ids.has(items[j].id) || !intersects(itemBounds(items[j]), b))) j++
    if (j === items.length) continue
    const [item] = items.splice(i, 1)
    items.splice(j, 0, item)
    moved = true
  }
  if (moved) m.items = items
  return moved
}
/** Moves each of these down one layer: just under the next item below it that it overlaps. */
export function sendBackward(m: Moodboard, ids: Set<UUID>): boolean {
  const items = [...m.items]
  let moved = false
  for (let i = 0; i < items.length; i++) {
    if (!ids.has(items[i].id)) continue
    const b = itemBounds(items[i])
    let j = i - 1
    while (j >= 0 && (ids.has(items[j].id) || !intersects(itemBounds(items[j]), b))) j--
    if (j < 0) continue
    const [item] = items.splice(i, 1)
    items.splice(j, 0, item)
    moved = true
  }
  if (moved) m.items = items
  return moved
}
export function expandGroups(m: Moodboard, ids: Set<UUID>): Set<UUID> {
  const groups = new Set(m.items.filter(i => ids.has(i.id) && i.groupID).map(i => i.groupID))
  return new Set([...ids, ...m.items.filter(i => i.groupID && groups.has(i.groupID)).map(i => i.id)])
}
export function group(m: Moodboard, ids: Set<UUID>) {
  if (ids.size < 2) return
  const g = uuid()
  for (const i of m.items) if (ids.has(i.id)) i.groupID = g
}
export function ungroup(m: Moodboard, ids: Set<UUID>) {
  const all = expandGroups(m, ids)
  for (const i of m.items) if (all.has(i.id)) delete i.groupID
  pruneMindMap(m)
}
export type Alignment = 'left' | 'centerX' | 'right' | 'top' | 'centerY' | 'bottom'
export function align(m: Moodboard, ids: Set<UUID>, edge: Alignment) {
  const chosen = m.items.filter(i => ids.has(i.id))
  if (chosen.length < 2) return
  const all = unionRects(chosen.map(itemBounds))
  for (const i of chosen) {
    const b = itemBounds(i)
    let dx = 0, dy = 0
    if (edge === 'left') dx = rx(all) - rx(b)
    else if (edge === 'centerX') dx = midX(all) - midX(b)
    else if (edge === 'right') dx = maxX(all) - maxX(b)
    else if (edge === 'top') dy = ry(all) - ry(b)
    else if (edge === 'centerY') dy = midY(all) - midY(b)
    else dy = maxY(all) - maxY(b)
    i.frame = offsetRect(i.frame, dx, dy)
  }
}
export function distribute(m: Moodboard, ids: Set<UUID>, axis: 'horizontal' | 'vertical') {
  const flat = axis === 'horizontal'
  const chosen = m.items.filter(i => ids.has(i.id)).sort((a, b) => (flat ? midX(itemBounds(a)) - midX(itemBounds(b)) : midY(itemBounds(a)) - midY(itemBounds(b))))
  if (chosen.length < 3) return
  const boxes = chosen.map(itemBounds)
  const span = flat ? maxX(boxes[boxes.length - 1]) - rx(boxes[0]) : maxY(boxes[boxes.length - 1]) - ry(boxes[0])
  const used = boxes.reduce((t, b) => t + (flat ? rw(b) : rh(b)), 0)
  const gap = (span - used) / (boxes.length - 1)
  let cursor = flat ? rx(boxes[0]) : ry(boxes[0])
  chosen.forEach((item, k) => {
    const b = boxes[k], shift = cursor - (flat ? rx(b) : ry(b))
    item.frame = offsetRect(item.frame, flat ? shift : 0, flat ? 0 : shift)
    cursor += (flat ? rw(b) : rh(b)) + gap
  })
}
/** Tidy rows of equal height, in reading order, without distorting pictures. Rotation is reset. */
export function autoArrange(m: Moodboard, ids: Set<UUID>, rowHeight = 220, gap = 16) {
  const chosen = m.items.filter(i => ids.has(i.id)).sort((a, b) =>
    Math.abs(ry(a.frame) - ry(b.frame)) > rowHeight / 2 ? ry(a.frame) - ry(b.frame) : rx(a.frame) - rx(b.frame))
  if (chosen.length < 2) return
  const before = unionRects(chosen.map(itemBounds))
  const sizes = chosen.map((i): Size => { const a = contentAspect(i); return a ? [rowHeight * a, rowHeight] : [rw(i.frame), rh(i.frame)] })
  const area = sizes.reduce((t, s) => t + (s[0] + gap) * (rowHeight + gap), 0)
  const limit = Math.max(...sizes.map(s => s[0]), Math.sqrt(area * 1.5))
  const origins: Point[] = []
  let x = 0, y = 0, tallest = 0
  for (const s of sizes) {
    if (x > 0 && x + s[0] > limit) { x = 0; y += tallest + gap; tallest = 0 }
    origins.push([x, y]); x += s[0] + gap; tallest = Math.max(tallest, s[1])
  }
  const laid = unionRects(origins.map((o, k) => rect(o[0], o[1], sizes[k][0], sizes[k][1])))
  chosen.forEach((item, k) => {
    item.frame = rect(origins[k][0] + midX(before) - midX(laid), origins[k][1] + midY(before) - midY(laid), sizes[k][0], sizes[k][1])
    delete item.rotation
  })
}
export const openSpot = (m: Moodboard): Point => {
  const step = (m.items.length % 8) * 32
  return [-m.viewport.offset[0] / m.viewport.scale + step, -m.viewport.offset[1] / m.viewport.scale + step]
}
export function addSwatches(m: Moodboard, colours: string[], centre: Point, side = 96): Set<UUID> {
  const g = colours.length > 1 ? uuid() : undefined
  const left = centre[0] - (side * colours.length) / 2
  const chips = colours.map((hex, i): CanvasItem => ({
    id: uuid(), content: { swatch: { _0: hex } }, frame: rect(left + side * i, centre[1] - side / 2, side, side), note: '', groupID: g,
  }))
  for (const c of chips) if (c.groupID === undefined) delete c.groupID
  m.items.push(...chips)
  return new Set(chips.map(c => c.id))
}
export const clampScale = (v: number) => Math.min(Math.max(v, fontScaleRange[0]), fontScaleRange[1])
export function setFontScale(i: CanvasItem, v: number) { if (Math.abs(v - 1) < 0.005) delete i.fontScale; else i.fontScale = Math.round(v * 1000) / 1000 }
/** Makes text and sketches bigger (factor above 1) or smaller, each about its own centre. Other items are left alone. */
export function scaleItems(m: Moodboard, ids: Set<UUID>, factor: number, measure?: (t: string, p: number, w: number) => number) {
  for (const i of m.items) {
    if (!ids.has(i.id)) continue
    const cx = midX(i.frame), cy = midY(i.frame)
    if ('text' in i.content) {
      const before = i.fontScale ?? 1, next = clampScale(before * factor), w = rw(i.frame) * (next / before)
      const h = textHeight(i.content.text._0, textPoints[i.content.text._1] * next, w, measure)
      i.frame = rect(cx - w / 2, cy - h / 2, w, h)
      setFontScale(i, next)
      delete i.textStyle
    } else if ('drawing' in i.content) {
      const w = Math.max(rw(i.frame) * factor, 4), h = Math.max(rh(i.frame) * factor, 4)
      i.frame = rect(cx - w / 2, cy - h / 2, w, h)
    }
  }
}
export function recolor(m: Moodboard, ids: Set<UUID>, hex: string) {
  for (const i of m.items) {
    if (!ids.has(i.id)) continue
    if ('text' in i.content) { i.color = hex; delete i.textStyle }
    else if ('drawing' in i.content) for (const s of i.content.drawing._0.strokes) s.color = hex
  }
}

// MARK: Drawing on a board

export function strokeTouches(s: Stroke, p: Point, radius: number, sx = 1, sy = 1): boolean {
  const path = s.points.map((q): Point => [q[0] * sx, q[1] * sy])
  const reach = radius + (s.width * sx) / 2
  const segments: [Point, Point][] = path.length < 2 ? path.map(q => [q, q] as [Point, Point])
    : s.tool === 'line' || s.tool === 'arrow' ? [[path[0], path[path.length - 1]]] : path.slice(1).map((q, k) => [path[k], q] as [Point, Point])
  return segments.some(([a, b]) => {
    const dx = b[0] - a[0], dy = b[1] - a[1], len = dx * dx + dy * dy
    const t = len > 0 ? Math.min(Math.max(((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / len, 0), 1) : 0
    return Math.hypot(p[0] - a[0] - t * dx, p[1] - a[1] - t * dy) <= reach
  })
}
function wrapStrokes(strokes: Stroke[]): { frame: Rect; drawing: { size: Size; strokes: Stroke[] } } {
  const boxes = strokes.map(s => {
    const xs = s.points.map(p => p[0]), ys = s.points.map(p => p[1])
    // Room around a thin line, so it can be picked up and has handles to resize it.
    const pad = Math.max(s.width * (s.tool === 'arrow' ? 3 : 1), 8)
    return rect(Math.min(...xs) - pad, Math.min(...ys) - pad, Math.max(...xs) - Math.min(...xs) + pad * 2, Math.max(...ys) - Math.min(...ys) + pad * 2)
  })
  const box = unionRects(boxes)
  return { frame: box, drawing: { size: [rw(box), rh(box)], strokes: strokes.map(s => ({ ...s, points: s.points.map((p): Point => [p[0] - rx(box), p[1] - ry(box)]) })) } }
}
/** Adds a stroke in canvas coordinates as an item of its own, so every line can be selected, moved and resized by itself. */
export function drawStroke(m: Moodboard, stroke: Stroke): UUID | undefined {
  if (!stroke.points.length) return undefined
  const w = wrapStrokes([stroke])
  const item: CanvasItem = { id: uuid(), content: { drawing: { _0: w.drawing } }, frame: w.frame, note: '' }
  m.items.push(item)
  return item.id
}
export function eraseAt(m: Moodboard, p: Point, radius: number) {
  for (const i of [...m.items]) {
    if (!('drawing' in i.content)) continue
    const d = i.content.drawing._0
    if (d.size[0] <= 0 || d.size[1] <= 0) continue
    const v = rotateVector([p[0] - midX(i.frame), p[1] - midY(i.frame)], -itemRotation(i))
    const local: Point = [v[0] + rw(i.frame) / 2, v[1] + rh(i.frame) / 2]
    const kept = d.strokes.filter(s => !strokeTouches(s, local, radius, rw(i.frame) / d.size[0], rh(i.frame) / d.size[1]))
    if (kept.length === d.strokes.length) continue
    if (!kept.length) removeItems(m, new Set([i.id])); else d.strokes = kept
  }
}

// MARK: Typography

/** The sample is shown twice side by side, black on white and white on black, because type looks heavier light on dark. */
export const specimenHeight = (s: FontSpecimen, width: number) =>
  22 + 16 + Math.max(1, Math.ceil((s.sample.length * s.points * 0.52) / Math.max((width - 6) / 2 - 16, 1))) * s.points * 1.3
export function addSpecimens(m: Moodboard, list: FontSpecimen[], origin: Point): Set<UUID> {
  const width = 520
  let y = origin[1]
  const added = list.map((s): CanvasItem => {
    const h = specimenHeight(s, width)
    const item: CanvasItem = { id: uuid(), content: { font: { _0: s } }, frame: rect(origin[0], y, width, h), note: '' }
    y += h + 24
    return item
  })
  m.items.push(...added)
  if (m.lineMode) arrangeLines(m)
  return new Set(added.map(a => a.id))
}
export function arrangeLines(m: Moodboard, gap = 24) {
  const specimens = m.items.filter(i => 'font' in i.content)
  if (!specimens.length) return
  const left = Math.min(...specimens.map(i => rx(i.frame))), top = Math.min(...specimens.map(i => ry(i.frame)))
  const width = Math.max(...specimens.map(i => rw(i.frame)), 520)
  const key = (i: CanvasItem) => ('font' in i.content ? `${i.content.font._0.family} ${i.content.font._0.style}`.toLowerCase() : '')
  let y = top
  for (const i of [...specimens].sort((a, b) => key(a).localeCompare(key(b)))) {
    if (!('font' in i.content)) continue
    const h = specimenHeight(i.content.font._0, width)
    i.frame = rect(left, y, width, h); delete i.rotation
    y += h + gap
  }
}

// MARK: Storyboard layout

export interface GridMetrics { columns: number; cellWidth: number; imageHeight: number; cellHeight: number; spacing: number; rowSpacing: number }
export function gridMetrics(width: number, targetWidth: number, aspect: number, noteHeight: number, spacing = 20, rowSpacing = 24): GridMetrics {
  const w = Math.max(width, 1)
  const target = targetWidth * Math.min(1, Math.max(aspect, 0.65))
  const columns = Math.max(1, Math.round((w + spacing) / (target + spacing)))
  const cellWidth = Math.max(1, Math.floor((w - spacing * (columns - 1)) / columns))
  const imageHeight = Math.round(cellWidth / aspect)
  return { columns, cellWidth, imageHeight, cellHeight: imageHeight + noteHeight, spacing, rowSpacing }
}
export const headerHeight = 36
export interface BoardLayout { grid: GridMetrics; origins: Point[]; headers: Map<number, number>; contentHeight: number }
export function boardLayout(grid: GridMetrics, board: Storyboard): BoardLayout {
  const origins: Point[] = [], headers = new Map<number, number>()
  let column = 0, y = 0
  for (let index = 0; index <= board.frames.length; index++) {
    const titled = index < board.frames.length && board.frames[index].scene !== undefined
    if (titled && column > 0) { column = 0; y += grid.cellHeight + grid.rowSpacing }
    if (titled) { headers.set(index, y); y += headerHeight }
    origins.push([column * (grid.cellWidth + grid.spacing), y])
    column++
    if (column === grid.columns && index < board.frames.length) { column = 0; y += grid.cellHeight + grid.rowSpacing }
  }
  return { grid, origins, headers, contentHeight: origins[origins.length - 1][1] + grid.cellHeight }
}
export function layoutSlot(l: BoardLayout, p: Point): number {
  const n = l.origins.length - 1
  if (n <= 0) return 0
  let best = 0, bestD = Infinity
  for (let i = 0; i < n; i++) {
    const dx = l.origins[i][0] + l.grid.cellWidth / 2 - p[0], dy = l.origins[i][1] + l.grid.cellHeight / 2 - p[1]
    const d = dx * dx + dy * dy * 4
    if (d < bestD) { bestD = d; best = i }
  }
  return best
}
export function layoutInsertion(l: BoardLayout, p: Point): number {
  const n = l.origins.length - 1
  if (n <= 0) return 0
  const last = l.origins[n]
  if (p[1] > last[1] + l.grid.cellHeight || (p[1] >= last[1] && p[0] > last[0])) return n
  const i = layoutSlot(l, p)
  return p[0] > l.origins[i][0] + l.grid.cellWidth / 2 ? i + 1 : i
}
export function layoutFrameAt(l: BoardLayout, p: Point): number | undefined {
  for (let i = 0; i < l.origins.length - 1; i++) {
    const o = l.origins[i]
    if (p[0] >= o[0] && p[0] < o[0] + l.grid.cellWidth && p[1] >= o[1] && p[1] < o[1] + l.grid.cellHeight) return i
  }
  return undefined
}
export const noteHeight = (b: Storyboard) => (b.frames.some(f => f.shot && (f.shot.size || f.shot.lens || f.shot.movement || f.shot.duration !== undefined)) ? 72 : 56)
export const frameAspectValue = (b: Storyboard) => aspectValue[b.aspect]

export function frameFromAsset(asset: AssetRef): StoryboardFrame { return { id: uuid(), asset, note: '', showsWholeImage: false } }
export { parseHex }


// MARK: Copying and moving between sections

export interface SectionAddress { project: UUID; section: UUID }

/** Where elements dropped on another section land: before a storyboard frame, or centred on a canvas point (hung from `parent` on a mind map). */
export type TransferSpot = { index: number } | { point: Point; parent?: UUID }

/** Copies or moves frames or canvas items, converting between the two kinds. Returns how many arrived. */
export function transfer(lib: Library, ids: Set<UUID>, from: SectionAddress, to: SectionAddress, move: boolean, spot?: TransferSpot): number {
  const at = (a: SectionAddress) => lib.projects.find(p => p.id === a.project)?.sections.find(s => s.id === a.section)
  const source = at(from), target = at(to)
  if (!source || !target || source === target) return 0
  const arrived = placeElements(target, elementsOf(source, ids), spot)
  if (move) {
    const b = storyboardOf(source), m = moodboardOf(source)
    if (b) boardRemove(b, arrived)
    if (m) removeItems(m, arrived)
  }
  return arrived.size
}

/** Frames or canvas items taken from a section, with the branches between them: what is copied. */
export interface Elements { frames: StoryboardFrame[]; items: CanvasItem[]; links: MindLink[] }

export function elementsOf(section: BoardSection, ids: Set<UUID>): Elements {
  const items = moodboardOf(section)?.items.filter(i => ids.has(i.id)) ?? []
  return {
    frames: structuredClone(storyboardOf(section)?.frames.filter(f => ids.has(f.id)) ?? []),
    items: structuredClone(items),
    links: structuredClone(moodboardOf(section)?.links?.filter(l => ids.has(l.parent) && ids.has(l.child)) ?? []),
  }
}

/** Adds copies of elements to a section, converting between frames and canvas items.
 *  Returns the ids, among the elements, of those that arrived. */
export function placeElements(target: BoardSection, { frames, items, links }: Elements, spot?: TransferSpot): Set<UUID> {
  const arrived = new Set<UUID>()
  const board = storyboardOf(target), mood = moodboardOf(target)
  if (board) {
    const added: StoryboardFrame[] = []
    for (const f of frames) { const copy = { ...structuredClone(f), id: uuid() }; delete copy.scene; added.push(copy); arrived.add(f.id) }
    for (const i of items) {
      const asset = itemAsset(i)
      if (!asset) continue
      added.push({ ...frameFromAsset(structuredClone(asset)), note: i.note })
      arrived.add(i.id)
    }
    const at = spot && 'index' in spot ? Math.min(Math.max(spot.index, 0), board.frames.length) : board.frames.length
    board.frames.splice(at, 0, ...added)
  } else if (mood) {
    const before = new Set(mood.items.map(i => i.id))
    const center: Point = spot && 'point' in spot ? spot.point : openSpot(mood)
    const spots = placement(frames.map(f => f.asset), center)
    frames.forEach((f, k) => {
      const r = spots[k]
      const picture: CanvasItem = { id: uuid(), content: { image: { _0: structuredClone(f.asset) } }, frame: r, note: f.note }
      mood.items.push(picture)
      // Annotations come along as a sketch grouped with the picture.
      if (f.strokes?.length) {
        picture.groupID = uuid()
        const strokes = f.strokes.map(s => ({ ...s, width: s.width * rw(r), points: s.points.map((p): Point => [p[0] * rw(r), p[1] * rh(r)]) }))
        mood.items.push({ id: uuid(), content: { drawing: { _0: { size: [rw(r), rh(r)], strokes } } }, frame: r, note: '', groupID: picture.groupID })
      }
      arrived.add(f.id)
    })
    const groups = new Map<UUID, UUID>()
    // Items keep their arrangement, centred where they are dropped.
    const box = items.length ? unionRects(items.map(i => i.frame)) : undefined
    const dx = spot && box ? center[0] - midX(box) : 0, dy = spot && box ? center[1] - midY(box) : 0
    const renamed = new Map<UUID, UUID>()
    for (const i of items) {
      const copy = duplicateItem(i, groups)
      copy.frame = offsetRect(copy.frame, dx, dy)
      renamed.set(i.id, copy.id)
      mood.items.push(copy); arrived.add(i.id)
    }
    if (isMindMap(mood)) {
      // Branches between items that came together stay.
      for (const l of links) {
        const p = renamed.get(l.parent), c = renamed.get(l.child)
        if (p && c) (mood.links ??= []).push({ parent: p, child: c })
      }
      const parent = spot && 'point' in spot ? spot.parent : undefined
      if (parent) {
        for (const i of mood.items) if (!before.has(i.id) && parentOf(mood, i.id) === undefined && link(mood, i.id, parent)) placeUnder(mood, i.id, parent)
        layoutMindMap(mood)
      }
    }
  }
  return arrived
}

/** A copy with a new identifier; items copied together stay grouped with each other. */
export function duplicateItem(item: CanvasItem, groups: Map<UUID, UUID>): CanvasItem {
  const copy = { ...structuredClone(item), id: uuid() }
  if (item.groupID) {
    if (!groups.has(item.groupID)) groups.set(item.groupID, uuid())
    copy.groupID = groups.get(item.groupID)
  }
  return copy
}
