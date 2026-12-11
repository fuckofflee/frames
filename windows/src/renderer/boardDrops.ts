import { SectionAddress } from '../shared/board'
import { UUID } from '../shared/model'

/** Elements dragged out of a board, on their way to another area. */
export interface BoardDragPayload { from: SectionAddress; ids: UUID[]; hasMedia: boolean }

export interface BoardDropTarget {
  el: HTMLElement
  section: UUID
  accepts?(p: BoardDragPayload): boolean
  /** Where a drop would land now, in page coordinates; undefined when the drag has left. */
  hover(x?: number, y?: number): void
  drop(p: BoardDragPayload, x: number, y: number): void
}
const targets = new Set<BoardDropTarget>()
let hovered: BoardDropTarget | undefined

const find = (x: number, y: number, p: BoardDragPayload) => [...targets].find(t => {
  if (!t.el.isConnected || t.section === p.from.section || (t.accepts && !t.accepts(p))) return false
  const r = t.el.getBoundingClientRect()
  return x >= r.left && x <= r.right && y >= r.top && y <= r.bottom
})

/** Lets elements dragged on a board be dropped on another board shown in another area: they are copied there, where they are let go. */
export const boardDrops = {
  register(t: BoardDropTarget) { targets.add(t); return () => { targets.delete(t); if (hovered === t) hovered = undefined } },
  /** Follows a drag: true when it is over another board, which then shows where it would land. */
  hover(x: number, y: number, p: BoardDragPayload): boolean {
    const t = find(x, y, p)
    if (hovered && hovered !== t) hovered.hover()
    hovered = t
    t?.hover(x, y)
    return !!t
  },
  end() { hovered?.hover(); hovered = undefined },
  /** Copies the elements to the board under the pointer. True when one took them. */
  drop(p: BoardDragPayload, x: number, y: number): boolean {
    const t = find(x, y, p)
    boardDrops.end()
    if (!t) return false
    t.drop(p, x, y)
    return true
  },
}
