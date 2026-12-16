// Mind maps: ideas on a moodboard joined by branches. Mirrors FramesCore/MindMap.swift, so a
// map drawn on either app opens the same in the other.
import { CanvasItem, GroupStyle, Moodboard, Rect, UUID, uuid } from './model'
import { intersects, maxX, maxY, midX, midY, offsetRect, rect, rh, rw, rx, ry, unionRects } from './board'

/** Colours given in turn to the branches leaving the central idea. */
export const branchColors = ['#E0402F', '#2F7DE0', '#2FA65A', '#F08C1E', '#9B51E0', '#E0458C', '#14A3A3', '#C9A20A']
export const branchColorNames = ['Red', 'Blue', 'Green', 'Orange', 'Purple', 'Pink', 'Teal', 'Yellow']
/** Space between a node and its children, and between neighbouring branches. */
export const mindGap = { width: 64, height: 18 }

export const isMindMap = (m: Moodboard) => m.purpose === 'mindmap'
export const keepsLayout = (m: Moodboard) => isMindMap(m) && m.autoLayout !== false

const find = (m: Moodboard, id: UUID) => m.items.find(i => i.id === id)
const setOrDelete = <K extends 'links' | 'collapsed' | 'groupStyles'>(m: Moodboard, key: K, value: Moodboard[K] & unknown[]) => {
  if (value.length) m[key] = value; else delete m[key]
}

// MARK: Structure

export const parentOf = (m: Moodboard, id: UUID): UUID | undefined => m.links?.find(l => l.child === id)?.parent

/** Children in the order they are shown, top to bottom. */
export function childrenOf(m: Moodboard, id: UUID): UUID[] {
  if (!m.links) return []
  const frames = new Map(m.items.map(i => [i.id, i.frame]))
  return m.links.map((l, offset) => ({ l, offset }))
    .filter(({ l }) => l.parent === id && frames.has(l.child))
    .sort((a, b) => {
      const ya = midY(frames.get(a.l.child)!), yb = midY(frames.get(b.l.child)!)
      return ya === yb ? a.offset - b.offset : ya - yb
    })
    .map(({ l }) => l.child)
}

/** Everything hanging below the given items, not counting them. */
export function descendants(m: Moodboard, ids: Set<UUID>): Set<UUID> {
  const found = new Set<UUID>()
  if (!m.links?.length) return found
  const queue = [...ids]
  while (queue.length) {
    const next = queue.pop()!
    for (const l of m.links) if (l.parent === next && !found.has(l.child) && !ids.has(l.child)) { found.add(l.child); queue.push(l.child) }
  }
  return found
}

export function rootOf(m: Moodboard, id: UUID): UUID {
  let current = id
  const seen = new Set([id])
  for (let up = parentOf(m, current); up && !seen.has(up); up = parentOf(m, current)) { seen.add(up); current = up }
  return current
}

export function depthOf(m: Moodboard, id: UUID): number {
  let current = id, depth = 0
  for (let up = parentOf(m, current); up && depth < 64; up = parentOf(m, current)) { current = up; depth++ }
  return depth
}

export const hasChildren = (m: Moodboard, id: UUID) => m.links?.some(l => l.parent === id) ?? false

/** Items inside folded branches. */
export const hiddenIDs = (m: Moodboard): Set<UUID> => (m.collapsed?.length ? descendants(m, new Set(m.collapsed)) : new Set())

/** +1 when the item grows to the right of its central idea, -1 to the left. */
export function sideOf(m: Moodboard, id: UUID): number {
  const top = rootOf(m, id)
  const me = find(m, id), centre = find(m, top)
  if (top === id || !me || !centre) return 1
  return midX(me.frame) >= midX(centre.frame) ? 1 : -1
}

/** The colour of the branch an item is on: its own, an ancestor's, or one given to its main branch. Undefined for a central idea. */
export function branchColor(m: Moodboard, id: UUID): string | undefined {
  let current = id
  for (let n = 0; n < 64; n++) {
    const item = find(m, current)
    if (item?.color) return item.color
    const up = parentOf(m, current)
    if (!up) return undefined
    if (!parentOf(m, up)) {
      const main = (m.links ?? []).filter(l => l.parent === up).map(l => l.child)
      const index = Math.max(main.indexOf(current), 0)
      return branchColors[index % branchColors.length]
    }
    current = up
  }
  return undefined
}

// MARK: Changes

/** Hangs `child` from `parent`, leaving its previous parent. Refused when it would make a loop. */
export function link(m: Moodboard, child: UUID, parent: UUID): boolean {
  if (child === parent || descendants(m, new Set([child])).has(parent) || !find(m, child) || !find(m, parent)) return false
  m.links = [...(m.links ?? []).filter(l => l.child !== child), { parent, child }]
  return true
}

export function unlink(m: Moodboard, ids: Set<UUID>) {
  setOrDelete(m, 'links', (m.links ?? []).filter(l => !ids.has(l.child)))
  pruneMindMap(m)
}

export function toggleCollapsed(m: Moodboard, id: UUID) {
  const all = [...(m.collapsed ?? [])]
  const i = all.indexOf(id)
  if (i >= 0) all.splice(i, 1); else if (hasChildren(m, id)) all.push(id)
  setOrDelete(m, 'collapsed', all)
}

export function setAllCollapsed(m: Moodboard, folded: boolean) {
  if (!folded) { delete m.collapsed; return }
  const parents = [...new Set((m.links ?? []).map(l => l.parent))].filter(p => parentOf(m, p) !== undefined)
  setOrDelete(m, 'collapsed', parents)
}

/** Where a new child of `parentID` goes: beside it, after its last child, on the side its branch grows. */
export function childSlot(m: Moodboard, size: [number, number], parentID: UUID, ignoring = new Set<UUID>()): [number, number] | undefined {
  const parent = find(m, parentID)
  if (!parent) return undefined
  let side: number
  if (parentOf(m, parentID) === undefined) {
    // Keep the central idea balanced.
    const kids = childrenOf(m, parentID)
    const right = kids.filter(id => midX(find(m, id)!.frame) >= midX(parent.frame)).length
    side = right <= kids.length - right ? 1 : -1
  } else side = sideOf(m, parentID)
  const siblings = childrenOf(m, parentID).filter(id => !ignoring.has(id)).map(id => find(m, id)!).filter(Boolean)
    .filter(s => (midX(s.frame) >= midX(parent.frame) ? 1 : -1) === side)
  const x = side > 0 ? maxX(parent.frame) + mindGap.width : rx(parent.frame) - mindGap.width - size[0]
  const last = siblings[siblings.length - 1]
  const y = last ? maxY(last.frame) + mindGap.height : midY(parent.frame) - size[1] / 2
  return [x, y]
}

/** Adds an item below `parent`, after its last child, on the side the branch grows. */
export function addChild(m: Moodboard, item: CanvasItem, parentID: UUID) {
  const slot = childSlot(m, item.frame[1], parentID)
  if (!slot) return
  const placed = { ...item, frame: rect(slot[0], slot[1], rw(item.frame), rh(item.frame)) }
  m.items.push(placed)
  m.links = [...(m.links ?? []), { parent: parentID, child: placed.id }]
  if (m.collapsed?.includes(parentID)) setOrDelete(m, 'collapsed', m.collapsed.filter(c => c !== parentID))
  if (keepsLayout(m)) settle(m, new Set([placed.id]))
}

/** Moves a branch that was just hung from `parentID` next to it, after its other children. */
export function place(m: Moodboard, branch: UUID, parentID: UUID) {
  const top = find(m, branch)
  const slot = top && childSlot(m, top.frame[1], parentID, new Set([branch]))
  if (!top || !slot) return
  const moving = new Set([...descendants(m, new Set([branch])), branch])
  const dx = slot[0] - rx(top.frame), dy = slot[1] - ry(top.frame)
  for (const i of m.items) if (moving.has(i.id)) i.frame = offsetRect(i.frame, dx, dy)
  if (keepsLayout(m)) settle(m, moving)
}

const inset = (r: Rect, dx: number, dy: number): Rect => rect(rx(r) + dx, ry(r) + dy, rw(r) - 2 * dx, rh(r) - 2 * dy)

/** Moves the given items together, as little as possible, so that none of them sits on another shown item. Up or down is preferred to sideways. */
export function settle(m: Moodboard, ids: Set<UUID>) {
  const hidden = hiddenIDs(m)
  const moving = m.items.filter(i => ids.has(i.id) && !hidden.has(i.id)).map(i => i.frame)
  const pad = { width: 12, height: mindGap.height / 2 }
  const others = m.items.filter(i => !ids.has(i.id) && !hidden.has(i.id)).map(i => inset(i.frame, -pad.width, -pad.height))
  if (!moving.length || !others.length) return
  const clear = (dx: number, dy: number) => moving.every(r => { const f = offsetRect(r, dx, dy); return !others.some(o => intersects(o, f)) })
  if (clear(0, 0)) return
  const vertical: number[] = [], sideways: number[] = []
  for (const r of moving) for (const o of others) {
    vertical.push(ry(o) - maxY(r) - 0.5, maxY(o) - ry(r) + 0.5)
    sideways.push(rx(o) - maxX(r) - 0.5, maxX(o) - rx(r) + 0.5)
  }
  const nearest = (list: number[]) => [...list].sort((a, b) => Math.abs(a) - Math.abs(b))
  const up = nearest(vertical).find(dy => clear(0, dy))
  const across = nearest(sideways).find(dx => clear(dx, 0))
  let shift: [number, number]
  if (up !== undefined && across !== undefined) shift = Math.abs(up) <= Math.abs(across) * 1.5 ? [0, up] : [across, 0]
  else if (up !== undefined) shift = [0, up]
  else if (across !== undefined) shift = [across, 0]
  else return
  for (const i of m.items) if (ids.has(i.id)) i.frame = offsetRect(i.frame, shift[0], shift[1])
}

/** Adds an item right after `sibling`, under the same parent. Below a central idea, it becomes its child. */
export function addSibling(m: Moodboard, item: CanvasItem, siblingID: UUID) {
  const parentID = parentOf(m, siblingID), sibling = find(m, siblingID)
  if (!parentID || !sibling) return addChild(m, item, siblingID)
  const side = sideOf(m, siblingID)
  // Siblings further down make room, with what hangs from them.
  const below = childrenOf(m, parentID).filter(id => id !== siblingID && sideOf(m, id) === side && midY(find(m, id)?.frame ?? sibling.frame) > midY(sibling.frame))
  const room = rh(item.frame) + mindGap.height
  const pushed = new Set([...descendants(m, new Set(below)), ...below])
  for (const i of m.items) if (pushed.has(i.id)) i.frame = offsetRect(i.frame, 0, room)
  const x = side > 0 ? rx(sibling.frame) : maxX(sibling.frame) - rw(item.frame)
  const placed = { ...item, frame: rect(x, maxY(sibling.frame) + mindGap.height, rw(item.frame), rh(item.frame)) }
  m.items.push(placed)
  m.links = [...(m.links ?? []), { parent: parentID, child: placed.id }]
  if (keepsLayout(m)) settle(m, new Set([placed.id]))
}

/** A text node changed width: keeps the edge facing its parent where it is and moves what hangs from it by the same amount. */
export function resizeNode(m: Moodboard, id: UUID, width: number) {
  const item = find(m, id)
  if (!item) return
  const delta = width - rw(item.frame)
  if (!delta) return
  const central = parentOf(m, id) === undefined
  const side = sideOf(m, id)
  const centre = midX(item.frame)
  let x = rx(item.frame)
  if (central) x -= delta / 2; else if (side < 0) x -= delta
  item.frame = rect(x, ry(item.frame), width, rh(item.frame))
  const below = descendants(m, new Set([id]))
  for (const j of m.items) {
    if (!below.has(j.id)) continue
    const right = midX(j.frame) >= centre
    const shift = central ? (right ? delta / 2 : -delta / 2) : (side > 0 ? delta : -delta)
    j.frame = offsetRect(j.frame, shift, 0)
  }
}

/** Names a group and gives it a frame. Items not yet grouped are grouped first. */
export function frameGroup(m: Moodboard, ids: Set<UUID>, name: string, color: string): UUID | undefined {
  const chosen = m.items.filter(i => ids.has(i.id))
  if (!chosen.length) return undefined
  const shared = new Set(chosen.map(i => i.groupID))
  let group: UUID
  const only = shared.size === 1 ? [...shared][0] : undefined
  if (only) group = only
  else { group = uuid(); for (const i of chosen) i.groupID = group }
  // A group already framed keeps its name and look.
  if (m.groupStyles?.some(g => g.id === group)) return group
  m.groupStyles = [...(m.groupStyles ?? []), { id: group, name, color }]
  return group
}

export const defaultGroupOpacity = 0.07
/** The fill's alpha. */
export const groupFill = (g: GroupStyle) => g.opacity ?? defaultGroupOpacity

export function updateGroupStyle(m: Moodboard, id: UUID, change: (g: GroupStyle) => void) {
  const g = m.groupStyles?.find(x => x.id === id)
  if (g) change(g)
}

export function removeGroupFrame(m: Moodboard, id: UUID) { setOrDelete(m, 'groupStyles', (m.groupStyles ?? []).filter(g => g.id !== id)) }

/** Drops branches, folds and frames that point at items no longer here. Children of a removed item move up to the nearest ancestor still here. */
export function pruneMindMap(m: Moodboard) {
  const present = new Set(m.items.map(i => i.id))
  if (m.links) {
    const parentMap = new Map(m.links.map(l => [l.child, l.parent]))
    const kept: { parent: UUID; child: UUID }[] = []
    for (const l of m.links) {
      if (!present.has(l.child)) continue
      let up: UUID | undefined = l.parent, steps = 0
      while (up && !present.has(up) && steps < 64) { up = parentMap.get(up); steps++ }
      if (up && present.has(up) && up !== l.child) kept.push({ parent: up, child: l.child })
    }
    setOrDelete(m, 'links', kept)
  }
  const parents = new Set((m.links ?? []).map(l => l.parent))
  if (m.collapsed) setOrDelete(m, 'collapsed', m.collapsed.filter(c => present.has(c) && parents.has(c)))
  if (m.groupStyles) {
    const groups = new Set(m.items.map(i => i.groupID).filter(Boolean))
    setOrDelete(m, 'groupStyles', m.groupStyles.filter(g => groups.has(g.id)))
  }
}

/** Copies branches between items for their copies. */
export function copyLinks(m: Moodboard, map: Map<UUID, UUID>) {
  const copied = (m.links ?? []).flatMap(l => (map.has(l.parent) && map.has(l.child) ? [{ parent: map.get(l.parent)!, child: map.get(l.child)! }] : []))
  if (copied.length) m.links = [...(m.links ?? []), ...copied]
}

// MARK: Layout

/** The height an item takes in a branch, with its note. */
const layoutHeight = (i: CanvasItem) => rh(i.frame) + (i.note ? 44 : 0)

/** Spaces every branch out from its central idea, which stays where it is. Children keep their side and their order. */
export function layoutMindMap(m: Moodboard, force = false) {
  const links = m.links
  if (!isMindMap(m) || (!force && m.autoLayout === false) || !links?.length) return
  const frames = new Map(m.items.map(i => [i.id, i.frame]))
  const heights = new Map(m.items.map(i => [i.id, layoutHeight(i)]))
  const folded = new Set(m.collapsed ?? [])
  // Neighbours in different framed groups get room for the frame and its name.
  const styled = new Set((m.groupStyles ?? []).map(g => g.id))
  const frameOf = new Map(m.items.flatMap(i => (i.groupID && styled.has(i.groupID) ? [[i.id, i.groupID] as [UUID, UUID]] : [])))
  const gap = (a: UUID, b: UUID) => (frameOf.get(a) !== frameOf.get(b) ? mindGap.height + 44 : mindGap.height)
  const kidsCache = new Map<UUID, UUID[]>()
  const kids = (id: UUID): UUID[] => {
    if (folded.has(id)) return []
    if (!kidsCache.has(id)) kidsCache.set(id, childrenOf(m, id))
    return kidsCache.get(id)!
  }
  const extentCache = new Map<UUID, number>()
  const visiting = new Set<UUID>()
  const stacked = (list: UUID[]): number => list.reduce((t, id) => t + extent(id), 0) + list.slice(1).reduce((t, id, k) => t + gap(list[k], id), 0)
  function extent(id: UUID): number {
    if (extentCache.has(id)) return extentCache.get(id)!
    if (visiting.has(id)) return 0
    visiting.add(id)
    const e = Math.max(heights.get(id) ?? 0, stacked(kids(id)))
    extentCache.set(id, e)
    return e
  }
  function placeAll(list: UUID[], parent: UUID, side: number, centerY: number, depth: number) {
    const p = frames.get(parent)
    if (depth >= 64 || !p) return
    let y = centerY - stacked(list) / 2
    list.forEach((child, index) => {
      const f = frames.get(child)
      if (!f) return
      const e = extent(child)
      const x = side > 0 ? maxX(p) + mindGap.width : rx(p) - mindGap.width - rw(f)
      frames.set(child, rect(x, y + e / 2 - (heights.get(child) ?? rh(f)) / 2, rw(f), rh(f)))
      placeAll(kids(child), child, side, y + e / 2, depth + 1)
      y += e + (index + 1 < list.length ? gap(child, list[index + 1]) : 0)
    })
  }
  const linked = new Set(links.map(l => l.child))
  const parents = new Set(links.map(l => l.parent))
  for (const root of m.items.map(i => i.id).filter(id => !linked.has(id) && parents.has(id))) {
    const r = frames.get(root)
    if (!r) continue
    const all = kids(root)
    placeAll(all.filter(id => midX(frames.get(id) ?? r) >= midX(r)), root, 1, midY(r), 0)
    placeAll(all.filter(id => midX(frames.get(id) ?? r) < midX(r)), root, -1, midY(r), 0)
  }
  // Folded items stay where they were, so they come back in the same order.
  const hidden = hiddenIDs(m)
  for (const i of m.items) {
    if (!linked.has(i.id) || hidden.has(i.id)) continue
    const f = frames.get(i.id)
    if (f) { i.frame = f; delete i.rotation }
  }
}

// MARK: Drawing

/** The rounded box behind a text node, around its frame. */
export function nodeShape(frame: Rect, scale = 1): { rect: Rect; radius: number } {
  const r = rect(rx(frame) - 6 * scale, ry(frame) - 3 * scale, rw(frame) + 12 * scale, rh(frame) + 6 * scale)
  return { rect: r, radius: Math.min(rh(r) / 2, 12 * scale) }
}

/** Whether a branch leaves from the top or bottom of `parent`: when `child` sits above or below it, overlapping it sideways. */
export function branchIsVertical(parent: Rect, child: Rect): boolean {
  const horizontalGap = Math.max(rx(child) - maxX(parent), rx(parent) - maxX(child))
  const verticalGap = Math.max(ry(child) - maxY(parent), ry(parent) - maxY(child))
  return horizontalGap < 0 && verticalGap > 0
}

/** A curve from the side of `parent` facing `child` to the near side of `child`, as an SVG path. */
export function branchPath(parent: Rect, child: Rect, scale = 1): string {
  const pad = 6 * scale
  let start: [number, number], end: [number, number], c1: [number, number], c2: [number, number]
  if (branchIsVertical(parent, child)) {
    const down = midY(child) >= midY(parent)
    start = [midX(parent), down ? maxY(parent) + pad : ry(parent) - pad]
    end = [midX(child), down ? ry(child) - pad : maxY(child) + pad]
    const bend = (end[1] - start[1]) * 0.55
    c1 = [start[0], start[1] + bend]; c2 = [end[0], end[1] - bend]
  } else {
    const right = midX(child) >= midX(parent)
    start = [right ? maxX(parent) + pad : rx(parent) - pad, midY(parent)]
    end = [right ? rx(child) - pad : maxX(child) + pad, midY(child)]
    const bend = (end[0] - start[0]) * 0.55
    c1 = [start[0] + bend, start[1]]; c2 = [end[0] - bend, end[1]]
  }
  const f = (p: [number, number]) => `${+p[0].toFixed(2)} ${+p[1].toFixed(2)}`
  return `M${f(start)} C${f(c1)} ${f(c2)} ${f(end)}`
}

/** Branches get thinner further from the centre. */
export const branchWidth = (depth: number) => Math.max(1.5, 4.5 - (depth - 1) * 1.1)

/** The frame drawn around a group's items. */
export const groupFrameRect = (members: Rect[], scale = 1): Rect => inset(unionRects(members), -16 * scale, -16 * scale)
