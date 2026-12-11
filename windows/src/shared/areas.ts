// The window's areas, as on the Mac: one area, or a split into two smaller layouts. Any area can
// show any kind: a board, the notes, or Research. Named layouts (presets) switch between them.
// Kept with the app's settings, in the same shape the Mac keeps them (AreaLayout.swift).

export type AreaKind = 'board' | 'browse' | 'notes'
export interface Area { id: string; kind: AreaKind; sectionID?: string }
export type AreaAxis = 'horizontal' | 'vertical'
/** `fraction` is the share of the first part, left or top. */
export type AreaNode =
  | { leaf: { _0: Area } }
  | { split: { id: string; axis: AreaAxis; fraction: number; first: AreaNode; second: AreaNode } }
export interface LayoutPreset { id: string; name: string; root: AreaNode }

const newID = () => crypto.randomUUID().toUpperCase()
export const leaf = (kind: AreaKind, sectionID?: string): AreaNode => ({ leaf: { _0: { id: newID(), kind, ...(sectionID ? { sectionID } : {}) } } })
export const split = (axis: AreaAxis, fraction: number, first: AreaNode, second: AreaNode): AreaNode =>
  ({ split: { id: newID(), axis, fraction, first, second } })

export function leaves(n: AreaNode): Area[] {
  return 'leaf' in n ? [n.leaf._0] : [...leaves(n.split.first), ...leaves(n.split.second)]
}

/** Replaces the area `id` with `node`. */
export function replacing(n: AreaNode, id: string, node: AreaNode): AreaNode {
  if ('leaf' in n) return n.leaf._0.id === id ? node : n
  return { split: { ...n.split, first: replacing(n.split.first, id, node), second: replacing(n.split.second, id, node) } }
}

/** Without the area `id`: its neighbour takes its room. Undefined when this is that area. */
export function removing(n: AreaNode, id: string): AreaNode | undefined {
  if ('leaf' in n) return n.leaf._0.id === id ? undefined : n
  const a = removing(n.split.first, id)
  if (!a) return n.split.second
  const b = removing(n.split.second, id)
  if (!b) return n.split.first
  return { split: { ...n.split, first: a, second: b } }
}

export function settingFraction(n: AreaNode, id: string, value: number): AreaNode {
  if ('leaf' in n) return n
  return { split: { ...n.split, fraction: n.split.id === id ? value : n.split.fraction,
    first: settingFraction(n.split.first, id, value), second: settingFraction(n.split.second, id, value) } }
}

export function updating(n: AreaNode, id: string, change: (a: Area) => Area): AreaNode {
  if ('leaf' in n) return n.leaf._0.id === id ? { leaf: { _0: change({ ...n.leaf._0 }) } } : n
  return { split: { ...n.split, first: updating(n.split.first, id, change), second: updating(n.split.second, id, change) } }
}

/** The same layout with new ids, for a copy that changes on its own. */
export function renewed(n: AreaNode): AreaNode {
  if ('leaf' in n) return { leaf: { _0: { ...n.leaf._0, id: newID() } } }
  return { split: { ...n.split, id: newID(), first: renewed(n.split.first), second: renewed(n.split.second) } }
}

/** The three presets a new window starts with. */
export const starterPresets = (names: { board: string; research: string; writing: string }): LayoutPreset[] => [
  { id: newID(), name: names.board, root: leaf('board') },
  { id: newID(), name: names.research, root: split('horizontal', 0.62, leaf('board'), leaf('browse')) },
  { id: newID(), name: names.writing, root: split('horizontal', 0.4, leaf('notes'), leaf('board')) },
]

/** A layout read back from storage, or undefined when it doesn't hold together. */
export function validNode(n: unknown, depth = 0): n is AreaNode {
  if (!n || typeof n !== 'object' || depth > 32) return false
  const o = n as Record<string, any>
  if (o.leaf) { const a = o.leaf._0; return !!a && typeof a.id === 'string' && ['board', 'browse', 'notes'].includes(a.kind) }
  if (o.split) {
    const s = o.split
    return typeof s.id === 'string' && (s.axis === 'horizontal' || s.axis === 'vertical') && typeof s.fraction === 'number'
      && validNode(s.first, depth + 1) && validNode(s.second, depth + 1)
  }
  return false
}
