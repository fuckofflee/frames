import { tr } from '../shared/i18n'
import { useCallback, useContext, useEffect, useLayoutEffect, useRef, useState } from 'react'
import {
  AssetRef, BoardSection, CanvasItem, FontSpecimen, Moodboard, Point, Project, Rect, Size, Stroke, TextSize, TextStyle, UUID, Viewport, fontScaleRange, isVideo, moodboardOf, projectAddToPalette, textPoints, textSizeOf, uuid,
} from '../shared/model'
import {
  Alignment, Corner, addSpecimens, addSwatches, align, arrangeLines, autoArrange, bringForward, bringToFront, corners, distribute, drawStroke, duplicateItem, eraseAt, expandGroups,
  clampScale, fitting, intersects, itemAsset, itemBounds, itemRotation, offsetRect, onScreen, openSpot, placement, recolor, rect, removeItems, resizeFromCorner, resizeTurned, cropResize, rotateVector,
  rh, rw, rx, ry, scaleItems, sendBackward, sendToBack, setFontScale, snapRect, specimenHeight, toCanvas, toScreen, toStored, ungroup, unionRects, updateItem, zoomed, midX, midY,
  transfer,
} from '../shared/board'
import { pinterestCandidates } from '../shared/web'
import { announce, edit, endCoalescing, getState, navigate, useLibrary, warn } from './store'
import { copiedElements, copyElements, pasteElements } from './elementClipboard'
import { Anchor, BarSep, ColorRow, FloatingBar, Icon, IconButton, MenuButton, MenuItem, Popover, anchorOf, copyText, divider, getUI, isTyping, modalOpen, setUI, useContextMenu, useUI } from './ui'
import { Imported, chooseAndImport, importDrop, importFiles, importWeb, youTubePick } from './media'
import { MediaView } from './MediaView'
import { DrawBar, eraserRadius, getTools } from './DrawBar'
import { paintStrokes } from './strokes'
import { measureItem, measureText, nodeWidth, textFamily, useFont } from './fonts'
import { applyStyle, deleteStyle, restyleText, saveStyle, setTextPoints, stylesOf } from '../shared/textStyles'
import { TextSettingsPanel, alignIcon, alignName } from './TextSettings'
import {
  addChild, addSibling, branchColor, branchColorNames, branchColors, branchPath, branchWidth, childrenOf, copyLinks, depthOf, descendants, frameGroup, groupFrameRect,
  groupFill, hasChildren, hiddenIDs, isMindMap, keepsLayout, layoutMindMap, link, nodeShape, parentOf, place, resizeNode, setAllCollapsed, settle, sideOf,
  toggleCollapsed, unlink, updateGroupStyle,
} from '../shared/mindmap'
import { AreaContext } from './Areas'
import { isActiveArea } from './areaState'
import { boardTextLinkChoices, noteDrops, noteLinkMenu, openLink } from './Notes'
import { type NoteLink, addNote, linkURL, parseLink } from '../shared/notes'
import { showNotes } from './areaState'
import { pickFromScreen } from './colours'
import { exportSection } from './exporting'
import { assetItems } from './assetActions'
import { canPeek, followPeek, showPeek, togglePeek } from './quickLook'
import { sendItems } from './transfer'
import { BoardDragPayload, boardDrops } from './boardDrops'
import { Stage, sizeText, usePending } from './pending'
import { htmlToMarkdown, lookOf } from './richPaste'
import { boardTextHTML, hasMarks, linkAround, linking, plainBoardText, unlinking, unlinkingTo } from '../shared/boardText'

type Gesture =
  | { kind: 'pan'; start: Point; offset: Point }
  | { kind: 'marquee'; start: Point; base: Set<UUID> }
  | { kind: 'move'; start: Point; ids: UUID[]; frames: Map<UUID, Rect>; moved: boolean; toggle?: UUID; delta?: Point; target?: UUID; toNote?: boolean; toBoard?: boolean; blink?: string }
  | { kind: 'branch'; from: UUID; start: Point; moved: boolean; edge?: boolean }
  | { kind: 'resize'; id: UUID; corner: Corner; start: Point; frame: Rect }
  | { kind: 'rotate'; id: UUID }
  | { kind: 'draw'; stroke: Stroke }
  | { kind: 'pinch'; mid: Point; distance: number; view: Viewport }
/** `crop` null: the whole picture shows. */
type Override = { frame: Rect; rotation?: number; fontScale?: number; crop?: Rect | null; stretch?: boolean }

const sampleDefault = 'The quick brown fox jumps over the lazy dog'
const alignments: [string, Alignment][] = [[tr('Align Left'), 'left'], [tr('Align Centres'), 'centerX'], [tr('Align Right'), 'right'], [tr('Align Top'), 'top'], [tr('Align Middles'), 'centerY'], [tr('Align Bottom'), 'bottom']]

function findBoard(lib: { projects: Project[] }, projectID: UUID, sectionID: UUID): Moodboard | undefined {
  const s = lib.projects.find(p => p.id === projectID)?.sections.find(x => x.id === sectionID)
  return s ? moodboardOf(s) : undefined
}

/** Told to the open board, which selects the new specimens and brings them into view. */
let fontsAdded: ((ids: Set<UUID>) => void) | undefined

/** Adds font specimens to a typography board, from the bar or the installed fonts sheet. */
export function addFonts(projectID: UUID, sectionID: UUID, faces: { postScript: string; family: string; style: string; path?: string }[], sample = sampleDefault) {
  let added = new Set<UUID>()
  edit(lib => {
    const m = findBoard(lib, projectID, sectionID)
    if (!m) return
    const list: FontSpecimen[] = faces.map(f => ({ postScript: f.postScript, family: f.family, style: f.style, path: f.path, sample: sample || sampleDefault, points: 36 }))
    const spot = openSpot(m)
    added = addSpecimens(m, list, [spot[0] - 260, spot[1] - 100])
  })
  fontsAdded?.(added)
}

export function MoodboardView({ project, section, board }: { project: Project; section: BoardSection; board: Moodboard }) {
  const arriving = usePending(section.id)
  const typography = board.purpose === 'typography'
  const root = useRef<HTMLDivElement>(null)
  const [size, setSize] = useState<Size>([800, 600])
  const [stored, setStored] = useState(board.viewport)
  const view = onScreen(stored, size)
  const [sel, setSel] = useState<Set<UUID>>(new Set())
  /** A branch picked by clicking its line, named by the idea that hangs from it: Delete removes it. */
  const [chosenLink, setChosenLink] = useState<UUID>()
  useEffect(() => { if (sel.size) setChosenLink(undefined) }, [sel])
  const [over, setOverState] = useState<Map<UUID, Override>>(new Map())
  const overRef = useRef(over)
  const setOver = (m: Map<UUID, Override>) => { overRef.current = m; setOverState(m) }
  const [marquee, setMarquee] = useState<Rect>()
  const [guides, setGuides] = useState<{ v?: number; h?: number }>({})
  const [editing, setEditing] = useState<{ kind: 'text' | 'note'; id: UUID }>()
  const [dropping, setDropping] = useState(false)
  const [drawing, setDrawing] = useState(false)
  const [live, setLive] = useState<Stroke>()
  const [fitWhenReady, setFitWhenReady] = useState(false)
  const gesture = useRef<Gesture | undefined>(undefined)
  const pending = useRef<{ timer: number; value: Viewport } | undefined>(undefined)
  const menu = useContextMenu()
  const reveal = useUI(s => s.reveal)
  const areaID = useContext(AreaContext)
  const mind = isMindMap(board)
  // Mind maps: where a drag would hang what it carries, where it would land, and the branch being pulled from the + handle.
  const [dropTarget, setDropTarget] = useState<UUID>()
  const [ghosts, setGhosts] = useState<Map<UUID, Rect>>(new Map())
  const [lifted, setLifted] = useState(false)
  const [toNote, setToNote] = useState(false)
  const [pull, setPull] = useState<{ from: UUID; to: Point }>()
  const [gliding, setGliding] = useState(false)
  const glideTimer = useRef(0)
  /** Lets items slide to where a change puts them, as the Mac's spring does. */
  const glide = () => { window.clearTimeout(glideTimer.current); setGliding(true); glideTimer.current = window.setTimeout(() => setGliding(false), 480) }
  const [groupEditing, setGroupEditing] = useState<UUID>()
  /** Items just moved a layer, for a short pop up or dip down; `n` restarts the animation. */
  const [layerNudge, setLayerNudge] = useState<{ ids: Set<UUID>; up: boolean; n: number }>()
  /** One press of + or -, so holding it on to the very top or bottom undoes as one step. */
  const layerPress = useRef({ key: '', held: false })
  /** Set when + or - is pressed mid-drag: the held items then stack in their new layer, not above everything. */
  const [layeredDrag, setLayeredDrag] = useState(false)
  /** The bar above the selection: its colour and text settings bubbles. */
  const [barPopover, setBarPopover] = useState<{ kind: 'colour' | 'text' | 'group'; at: Anchor }>()
  const lib = useLibrary()

  const mutate = useCallback((fn: (m: Moodboard) => void, coalesce?: string) =>
    edit(lib => { const m = findBoard(lib, project.id, section.id); if (m) fn(m) }, { coalesce }), [project.id, section.id])

  useLayoutEffect(() => {
    const el = root.current!
    const measure = () => setSize([el.clientWidth, el.clientHeight])
    measure()
    const ro = new ResizeObserver(measure)
    ro.observe(el)
    return () => ro.disconnect()
  }, [])

  // The view position is saved a moment after it stops changing, and on leaving the board.
  const save = useCallback(() => {
    const p = pending.current
    if (!p) return
    window.clearTimeout(p.timer)
    pending.current = undefined
    navigate(lib => { const m = findBoard(lib, project.id, section.id); if (m) m.viewport = p.value })
  }, [project.id, section.id])
  useEffect(() => save, [save])

  const items = board.items
  const latest = useRef({ view, sel, items, drawing })
  latest.current = { view, sel, items, drawing }

  // Read from the element, so listeners registered once still see the present size.
  const sizeNow = (): Size => [root.current!.clientWidth, root.current!.clientHeight]
  const commitView = (v: Viewport) => {
    const value = toStored(v, sizeNow())
    setStored(value)
    window.clearTimeout(pending.current?.timer)
    pending.current = { value, timer: window.setTimeout(save, 350) }
    latest.current = { ...latest.current, view: v }
  }

  const byId = new Map(items.map(i => [i.id, i]))
  const shown = (i: CanvasItem): CanvasItem => {
    const o = over.get(i.id)
    return o ? { ...i, frame: o.frame, rotation: o.rotation ?? i.rotation, fontScale: o.fontScale ?? i.fontScale,
      crop: o.crop === undefined ? i.crop : o.crop ?? undefined, stretch: o.stretch ?? i.stretch } : i
  }
  const local = (e: { clientX: number; clientY: number }): Point => { const r = root.current!.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top] }
  const canvasPoint = (e: { clientX: number; clientY: number }) => toCanvas(view, local(e))
  const centre = (): Point => { const s = sizeNow(); return toCanvas(latest.current.view, [s[0] / 2, s[1] / 2]) }

  const fit = () => {
    const all = latest.current.items
    const s = sizeNow()
    commitView(all.length ? fitting(unionRects(all.map(itemBounds)), s) : { offset: [s[0] / 2, s[1] / 2], scale: 1 })
  }
  /** Shift+2: the selection fills the view, zoomed in up to 4×. */
  const fitSelection = () => {
    const { items: all, sel: s } = latest.current
    const chosen = all.filter(i => s.has(i.id))
    if (chosen.length) commitView(fitting(unionRects(chosen.map(itemBounds)), sizeNow(), 60, 4))
  }
  const zoomTo = (scale: number) => { const s = sizeNow(); commitView(zoomed(latest.current.view, scale, [s[0] / 2, s[1] / 2])) }

  // Scroll to pan; pinch, or Ctrl and scroll, to zoom.
  useEffect(() => {
    const el = root.current!
    const wheel = (e: WheelEvent) => {
      e.preventDefault()
      const v = latest.current.view
      const r = el.getBoundingClientRect()
      const step = Math.max(-40, Math.min(40, e.deltaY))
      if (e.ctrlKey || e.metaKey) commitView(zoomed(v, v.scale * Math.exp(-step * 0.006), [e.clientX - r.left, e.clientY - r.top]))
      else commitView({ ...v, offset: [v.offset[0] - e.deltaX, v.offset[1] - e.deltaY] })
    }
    el.addEventListener('wheel', wheel, { passive: false })
    return () => el.removeEventListener('wheel', wheel)
  }, [])

  // Fonts added from a sheet or the bar are selected and brought into view once they are on the board.
  useEffect(() => {
    fontsAdded = ids => { setSel(ids); setFitWhenReady(true) }
    return () => { fontsAdded = undefined }
  }, [])
  useEffect(() => { if (fitWhenReady) { setFitWhenReady(false); fit() } }, [fitWhenReady, items])

  // A search result is selected and centred.
  useEffect(() => {
    const item = reveal ? items.find(i => i.id === reveal) : undefined
    if (!item) return
    const s = sizeNow(), v = latest.current.view
    setSel(new Set([item.id]))
    commitView({ scale: v.scale, offset: [s[0] / 2 - midX(item.frame) * v.scale, s[1] / 2 - midY(item.frame) * v.scale] })
    setUI({ reveal: undefined })
  }, [reveal])

  // What a note's link menu offers as "Selected on the Board".
  useEffect(() => {
    if (sel.size) setUI({ boardSelection: { project: project.id, section: section.id, ids: [...sel] } })
    else if (getUI().boardSelection?.section === section.id) setUI({ boardSelection: undefined })
  }, [sel, project.id, section.id])

  // Quick Look: the selected pictures and videos, in the order they sit on the board. An open preview follows the selection.
  const assetsOf = (ids: Set<UUID>) => latest.current.items.filter(i => ids.has(i.id)).map(itemAsset).filter((a): a is AssetRef => !!a)
  useEffect(() => { if (canPeek()) followPeek(getState().lib, assetsOf(sel)) }, [sel])

  // Folding a branch lets go of what it hides.
  useEffect(() => {
    const hidden = hiddenIDs(board)
    if ([...sel].some(id => hidden.has(id))) setSel(new Set([...sel].filter(id => !hidden.has(id))))
  }, [board.collapsed])

  // MARK: Mind maps

  /** A text idea sized for its writing. Central ideas are larger. */
  const makeNode = (text = '', central = false): CanvasItem => {
    const size: TextSize = central ? 'medium' : 'small', fontScale = central ? 1.3 : 1.2
    const points = textPoints[size] * fontScale, width = nodeWidth(text, points)
    return { id: uuid(), content: { text: { _0: text, _1: size } }, frame: rect(0, 0, width, measureText(text, points, width)), note: '', fontScale }
  }
  /** Brings an idea into view when it's off screen. */
  const keepVisible = (id: UUID) => {
    window.setTimeout(() => {
      const item = latest.current.items.find(i => i.id === id)
      if (!item) return
      const v = latest.current.view, s = sizeNow(), r = toScreen(v, item.frame)
      let dx = 0, dy = 0
      if (rx(r) - 60 < 0) dx = 60 - rx(r); else if (rx(r) + rw(r) + 60 > s[0]) dx = s[0] - rx(r) - rw(r) - 60
      if (ry(r) - 60 < 70) dy = 130 - ry(r); else if (ry(r) + rh(r) + 60 > s[1] - 60) dy = s[1] - 120 - ry(r) - rh(r)
      if (dx || dy) commitView({ ...v, offset: [v.offset[0] + dx, v.offset[1] + dy] })
    }, 30)
  }
  const addMindChild = (id: UUID) => {
    finishEditing()
    if (!latest.current.items.some(i => i.id === id)) return
    const item = makeNode()
    glide(); mutate(m => addChild(m, item, id), `text-${item.id}`)
    setSel(new Set([item.id])); setEditing({ kind: 'text', id: item.id }); keepVisible(item.id)
  }
  const addMindSibling = (id: UUID) => {
    finishEditing()
    if (!latest.current.items.some(i => i.id === id)) return
    const item = makeNode()
    glide(); mutate(m => addSibling(m, item, id), `text-${item.id}`)
    setSel(new Set([item.id])); setEditing({ kind: 'text', id: item.id }); keepVisible(item.id)
  }
  /** Adds a branch to the selection, or to the central idea when nothing is chosen. */
  const addFromBar = (sibling: boolean) => {
    if (sel.size === 1) { const id = [...sel][0]; return sibling ? addMindSibling(id) : addMindChild(id) }
    const central = items.find(i => parentOf(board, i.id) === undefined && hasChildren(board, i.id)) ?? items.find(i => 'text' in i.content)
    if (central) addMindChild(central.id); else addText(centre())
  }
  const frameSelection = (ids: Set<UUID>) => {
    const used = new Set((board.groupStyles ?? []).map(g => g.color))
    const color = branchColors.find(c => !used.has(c)) ?? branchColors[0]
    let group: UUID | undefined
    mutate(m => { group = frameGroup(m, ids, tr('New group'), color) })
    if (group) { setSel(expandGroups(board, ids)); setGroupEditing(group) }
  }
  /** Hangs pictures dropped on an idea from it, as children. */
  const hang = (list: Imported[], parent: UUID) => {
    if (!list.length) return
    const added: CanvasItem[] = list.map(it => {
      const width = 160, ratio = Math.max(it.asset.pixelWidth / Math.max(it.asset.pixelHeight, 1), 0.1)
      return { id: uuid(), content: { image: { _0: it.asset } }, frame: rect(0, 0, width, width / ratio), note: '' }
    })
    glide(); mutate(m => { for (const item of added) addChild(m, item, parent) })
    setSel(new Set(added.map(i => i.id)))
    keepVisible(added[added.length - 1].id)
  }
  /** Arrow keys walk the map: across to a parent or child, up and down between siblings. */
  const neighbour = (id: UUID, dx: number, dy: number): UUID | undefined => {
    const parent = parentOf(board, id), side = sideOf(board, id), folded = board.collapsed?.includes(id)
    const mid = (x: UUID) => midY(byId.get(x)?.frame ?? [[0, 0], [0, 0]])
    if (dx) {
      const outward = dx > 0
      if (parent === undefined) {
        const kids = folded ? [] : childrenOf(board, id).filter(k => sideOf(board, k) > 0 === outward)
        return kids.sort((a, b) => Math.abs(mid(a) - mid(id)) - Math.abs(mid(b) - mid(id)))[0]
      }
      if (outward === side > 0) return folded ? undefined : childrenOf(board, id)[0]
      return parent
    }
    if (parent === undefined) return undefined
    const siblings = childrenOf(board, parent).filter(k => sideOf(board, k) === side)
    const i = siblings.indexOf(id)
    return i < 0 ? undefined : siblings[i + (dy > 0 ? 1 : -1)]
  }
  /** The topmost shown idea under a canvas point. */
  const nodeAt = (cp: Point, excluding: Set<UUID>): UUID | undefined => {
    const hidden = hiddenIDs(board)
    return [...items].reverse().find(i => !excluding.has(i.id) && !hidden.has(i.id)
      && cp[0] >= rx(i.frame) - 6 && cp[0] <= rx(i.frame) + rw(i.frame) + 6 && cp[1] >= ry(i.frame) - 4 && cp[1] <= ry(i.frame) + rh(i.frame) + 4)?.id
  }
  /** What letting go would do: the dragged items moved, hung from the target, or nudged off others. Changes `m`. */
  const land = (m: Moodboard, ids: UUID[], dx: number, dy: number, target?: UUID) => {
    const moving = new Set(ids)
    for (const i of m.items) if (moving.has(i.id)) i.frame = offsetRect(i.frame, dx, dy)
    if (!isMindMap(m)) return
    if (target) {
      const tops = ids.filter(id => { const p = parentOf(m, id); return p === undefined || !moving.has(p) })
      for (const id of tops) if (link(m, id, target)) place(m, id, target)
    } else if (keepsLayout(m)) settle(m, moving)
  }
  const dragPayload = (ids: UUID[]): BoardDragPayload => ({
    from: { project: project.id, section: section.id }, ids, hasMedia: items.some(i => ids.includes(i.id) && 'image' in i.content),
  })
  /** The picture a note can show when one picture is dropped on it. */
  const droppedPicture = (ids: UUID[]) => {
    const chosen = items.filter(i => ids.includes(i.id))
    return chosen.length === 1 && 'image' in chosen[0].content ? chosen[0].content.image._0 : undefined
  }
  // Elements dragged from a board in another area land here, copied.
  const dropLive = useRef({ nodeAt: (_: Point): UUID | undefined => undefined, toCanvas: (p: { clientX: number; clientY: number }): Point => [0, 0] })
  dropLive.current = { nodeAt: cp => (mind ? nodeAt(cp, new Set()) : undefined), toCanvas: canvasPoint }
  useEffect(() => boardDrops.register({
    el: root.current!, section: section.id,
    hover: (x, y) => {
      setDropping(x !== undefined)
      setDropTarget(x !== undefined ? dropLive.current.nodeAt(dropLive.current.toCanvas({ clientX: x, clientY: y! })) : undefined)
    },
    drop: (p, x, y) => {
      const point = dropLive.current.toCanvas({ clientX: x, clientY: y })
      const parent = dropLive.current.nodeAt(point)
      setDropping(false); setDropTarget(undefined); glide()
      edit(l => { transfer(l, new Set(p.ids), p.from, { project: project.id, section: section.id }, false, { point, parent }) })
    },
  }), [project.id, section.id])

  /** What a note links to when these are dropped on it, and the words to write. */
  const noteLinkFor = (ids: UUID[]): { link: NoteLink; title: string } | undefined => {
    const chosen = items.filter(i => ids.includes(i.id))
    const first = chosen[0]
    if (!first) return undefined
    const g = first.groupID
    if (g && chosen.every(i => i.groupID === g) && items.filter(i => i.groupID === g).every(i => ids.includes(i.id))) {
      const name = board.groupStyles?.find(x => x.id === g)?.name ?? ''
      return { link: { kind: 'element', section: section.id, element: g }, title: name || tr('group') }
    }
    const c = first.content
    const title = 'text' in c ? c.text._0 : 'swatch' in c ? c.swatch._0 : 'font' in c ? `${c.font._0.family} ${c.font._0.style}`.trim()
      : 'image' in c ? first.note || (isVideo(c.image._0) ? tr('video') : tr('image')) : first.note || tr('sketch')
    const words = title.split('\n')[0].slice(0, 60)
    return { link: { kind: 'element', section: section.id, element: first.id }, title: words || tr('link') }
  }

  // MARK: Adding and changing things

  const addImported = (list: Imported[], at: Point) => {
    if (!list.length) return
    const frames = placement(list.map(i => i.asset), at)
    const added: CanvasItem[] = list.map((it, k) => ({ id: uuid(), content: { image: { _0: it.asset } }, frame: frames[k], note: '' }))
    mutate(m => { m.items.push(...added) })
    setSel(new Set(added.map(i => i.id)))
  }
  const finishEditing = () => {
    const current = editing
    if (!current) return
    setEditing(undefined)
    if (current.kind === 'text') {
      // A text element left empty is removed.
      let empty = false
      mutate(m => {
        const c = m.items.find(i => i.id === current.id)?.content
        if (c && 'text' in c && !c.text._0.trim()) {
          removeItems(m, new Set([current.id])); empty = true
          for (const i of m.items) if ('text' in i.content) i.content.text._0 = unlinkingTo(i.content.text._0, current.id)
        }
      }, `text-${current.id}`)
      if (empty) setSel(new Set())
      else if (keepsLayout(board)) { glide(); mutate(m => settle(m, new Set([current.id])), `text-${current.id}`) }
    }
    endCoalescing()
  }
  // MARK: Links in texts

  /** The address of linked words under the pointer, even beneath the selection's frame. */
  const linkUnder = (x: number, y: number) =>
    document.elementsFromPoint(x, y).map(el => (el as HTMLElement).closest?.<HTMLElement>('[data-blink]')).find(Boolean)?.dataset.blink
  /** Words chosen in the text being written, kept so the link button can use them. */
  const picked = useRef<{ id: UUID; a: number; b: number } | undefined>(undefined)
  useEffect(() => { if (picked.current && !sel.has(picked.current.id)) picked.current = undefined }, [sel])

  const textOf = (id: UUID) => {
    const c = latest.current.items.find(i => i.id === id)?.content
    return c && 'text' in c ? c.text._0 : undefined
  }
  /** Turns the words into a link and shows the text with it. */
  const linkWords = (id: UUID, a: number, b: number, url: string) => {
    finishEditing()
    mutate(m => { const i = m.items.find(x => x.id === id); if (i && 'text' in i.content) i.content.text._0 = linking(i.content.text._0, a, b, url) })
    picked.current = undefined
  }
  const followBoardLink = (url: string) => {
    const link = parseLink(url)
    if (link) openLink(link, project.id)
    else void window.studio.openExternal(url)
  }
  /** What the chosen words can lead to: a new note, a new text beside them, anything on this board, another section or a note. */
  const showLinkMenu = (id: UUID, a: number, b: number, x: number, y: number) => {
    const text = textOf(id)
    if (text === undefined || a === b) { announce(tr('Select words, then press Ctrl+K to link them')); return }
    const words = plainBoardText(text.slice(a, b)).trim()
    const pick = (link: NoteLink) => linkWords(id, a, b, linkURL(link))
    const current = getState().lib.projects.find(p => p.id === project.id) ?? project
    menu.openAt(x, y, [
      ...(linkAround(text, a, b) ? [{ label: tr('Remove Link'), icon: 'link', onClick: () => {
        finishEditing()
        mutate(m => { const i = m.items.find(x => x.id === id); if (i && 'text' in i.content) i.content.text._0 = unlinking(i.content.text._0, a, b) })
      } }, divider] : []),
      { label: tr('New Note'), icon: 'note', onClick: () => {
        const title = (words || tr('link')).replace(/]/g, '').replace(/\n/g, ' ').slice(0, 60)
        let noteID = ''
        edit(l => { const p = l.projects.find(x => x.id === project.id); if (p) noteID = addNote(p, `# ${title}\n\n[${title}](${linkURL({ kind: 'element', section: section.id, element: id })})\n\n`) })
        if (!noteID) return
        linkWords(id, a, b, linkURL({ kind: 'note', note: noteID }))
        showNotes(); setUI({ openNote: noteID })
      } },
      { label: tr('New Text Next to It'), icon: 'text', onClick: () => {
        const source = latest.current.items.find(i => i.id === id)
        if (!source) return
        let item: CanvasItem
        if (mind) item = makeNode()
        else {
          const width = 220
          item = { id: uuid(), content: { text: { _0: '', _1: 'small' } }, frame: rect(rx(source.frame) + rw(source.frame) + 32, ry(source.frame), width, measureText('', textPoints.small, width)), note: '' }
        }
        linkWords(id, a, b, linkURL({ kind: 'element', section: section.id, element: item.id }))
        glide()
        mutate(m => { if (mind) addChild(m, item, id); else m.items.push(item) }, `text-${item.id}`)
        setSel(new Set([item.id])); setEditing({ kind: 'text', id: item.id }); keepVisible(item.id)
      } },
      divider,
      ...boardTextLinkChoices(current, section.id, id, pick),
    ])
  }
  /** The link button above a text: links the words chosen in it, or starts writing so some can be chosen. */
  const linkFromBar = (id: UUID, e: React.MouseEvent) => {
    const p = picked.current
    const r = e.currentTarget.getBoundingClientRect()
    if (p && p.id === id && p.a !== p.b) { showLinkMenu(id, p.a, p.b, r.left, r.bottom + 6); return }
    setSel(new Set([id])); setEditing({ kind: 'text', id })
    announce(tr('Select words, then press Ctrl+K to link them'))
  }

  const addText = (at: Point) => {
    finishEditing()
    if (mind) {
      const item = makeNode('', true)
      item.frame = rect(at[0] - rw(item.frame) / 2, at[1] - rh(item.frame) / 2, rw(item.frame), rh(item.frame))
      mutate(m => { m.items.push(item) }, `text-${item.id}`)
      setSel(new Set([item.id])); setEditing({ kind: 'text', id: item.id })
      return
    }
    const id = uuid(), width = 260, height = measureText('', textPoints.medium, width)
    // Shares the typing key, so one undo removes the new element and its text.
    mutate(m => { m.items.push({ id, content: { text: { _0: '', _1: 'medium' } }, frame: rect(at[0], at[1] - height / 2, width, height), note: '' }) }, `text-${id}`)
    setSel(new Set([id])); setEditing({ kind: 'text', id })
  }
  /** Words pasted on the board become a text element in the middle of the view. Copied with their look
   *  (Ctrl+V), they keep their typeface, weight, slant, colour and, for large titles, their size;
   *  Ctrl+Shift+V brings no look along. */
  const pasteText = (text: string, html: string) => {
    finishEditing()
    const [cx, cy] = centre(), id = uuid()
    const item: CanvasItem = { id, content: { text: { _0: text, _1: 'medium' } }, frame: rect(0, 0, 0, 0), note: '' }
    if (html) {
      const look = lookOf(html), markdown = htmlToMarkdown(html)
      if (look.font) item.font = look.font
      if (look.color) item.color = look.color
      // Mixed looks (a title, bold words, a list) are kept word by word, written as Markdown.
      if (hasMarks(markdown)) item.content = { text: { _0: markdown, _1: 'medium' } }
      else {
        if (look.bold) item.bold = true
        if (look.italic) item.italic = true
        if (look.points && look.points > textPoints.medium) item.fontScale = Math.min(look.points / textPoints.medium, fontScaleRange[1])
      }
    }
    const points = textPoints.medium * (item.fontScale ?? 1)
    const width = Math.min(Math.max(nodeWidth('text' in item.content ? item.content.text._0 : text, points) * 1.6, 200), 420)
    item.frame = rect(cx - width / 2, cy, width, 0)
    const height = measureItem(item)
    item.frame = rect(cx - width / 2, cy - height / 2, width, height)
    mutate(m => { m.items.push(item) })
    setSel(new Set([id]))
  }
  const addMedia = async () => addImported(await chooseAndImport('media'), centre())
  const pickColour = async () => {
    const at = centre()
    const hex = await pickFromScreen()
    if (!hex) { if (!window.EyeDropper) warn(tr('The colour picker is not available here.')); return }
    copyText(hex)
    // A chip where you're looking, and a place in the palette.
    let palette = '', added = new Set<UUID>()
    edit(lib => {
      const m = findBoard(lib, project.id, section.id)
      if (m) added = addSwatches(m, [hex], at)
      const p = lib.projects.find(x => x.id === project.id)
      if (p) { const used = projectAddToPalette(p, [hex]); palette = p.sections.find(s => s.id === used.section)?.name ?? '' }
    })
    setSel(added)
    announce(tr('{0} copied and added to “{1}”', hex, palette))
  }
  const remove = (ids: Set<UUID>) => {
    // On a mind map, the idea it hung from is chosen next, so deleting runs on smoothly.
    const next = mind && ids.size === 1 ? parentOf(board, [...ids][0]) : undefined
    setEditing(undefined); mutate(m => removeItems(m, ids)); setSel(new Set(next ? [next] : []))
  }
  const duplicate = (ids: Set<UUID>) => {
    const groups = new Map<UUID, UUID>()
    const map = new Map<UUID, UUID>()
    const copies = latest.current.items.filter(i => ids.has(i.id)).map(i => { const c = { ...duplicateItem(i, groups), frame: offsetRect(i.frame, 24, 24) }; map.set(i.id, c.id); return c })
    mutate(m => { m.items.push(...copies); copyLinks(m, map) })
    setSel(new Set(copies.map(c => c.id)))
  }
  /** Undoes cropping and stretching: the whole picture in its own proportions, at the same width. */
  const showWhole = (id: UUID) => mutate(m => updateItem(m, id, i => {
    delete i.crop
    delete i.stretch
    const a = itemAsset(i)
    if (a && a.pixelWidth > 0) i.frame = rect(rx(i.frame), ry(i.frame), rw(i.frame), (rw(i.frame) * a.pixelHeight) / a.pixelWidth)
  }))

  const replace = async (id: UUID) => {
    const [first] = await chooseAndImport('media')
    if (!first) return
    // Same place and width; height follows the new proportions.
    mutate(m => updateItem(m, id, i => {
      i.content = { image: { _0: first.asset } }
      delete i.crop
      delete i.stretch
      i.frame = rect(rx(i.frame), ry(i.frame), rw(i.frame), (rw(i.frame) * first.asset.pixelHeight) / first.asset.pixelWidth)
    }))
  }
  const turn = (ids: Set<UUID>, degrees?: number) => mutate(m => {
    for (const i of m.items) {
      if (!ids.has(i.id)) continue
      const r = degrees === undefined ? 0 : ((((i.rotation ?? 0) + degrees) % 360) + 360) % 360
      if (r) i.rotation = r; else delete i.rotation
    }
  })
  const arrangeItems = (ids: Set<UUID>): MenuItem[] => [
    ...alignments.map(([label, edge]) => ({ label, disabled: ids.size < 2, onClick: () => mutate(m => align(m, ids, edge)) })),
    divider,
    { label: tr('Distribute Horizontally'), disabled: ids.size < 3, onClick: () => mutate(m => distribute(m, ids, 'horizontal')) },
    { label: tr('Distribute Vertically'), disabled: ids.size < 3, onClick: () => mutate(m => distribute(m, ids, 'vertical')) },
    { label: tr('Tidy Up'), disabled: ids.size < 2, onClick: () => mutate(m => autoArrange(m, ids)) },
    divider,
    { label: tr('Group'), disabled: !ids.size, onClick: () => frameSelection(ids) },
    { label: tr('Ungroup'), disabled: !items.some(i => ids.has(i.id) && i.groupID), onClick: () => mutate(m => ungroup(m, ids)) },
  ]

  /** + and -: one layer up or down per press; held down, the selection goes to the very top or bottom. */
  const moveLayer = (ids: Set<UUID>, up: boolean, held: boolean) => {
    const press = layerPress.current
    if (held) { if (press.held) return; press.held = true }
    else { press.held = false; press.key = `layer-${uuid()}` }
    const apply = (m: Moodboard) => {
      if (held) { if (up) bringToFront(m, ids); else sendToBack(m, ids) }
      else if (up) bringForward(m, ids); else sendBackward(m, ids)
    }
    const trial = { ...board, items: [...board.items] }
    apply(trial)
    if (trial.items.every((i, n) => i.id === board.items[n].id)) return
    mutate(apply, press.key)
    setLayerNudge(n => ({ ids: new Set(ids), up, n: (n?.n ?? 0) + 1 }))
    if (lifted) setLayeredDrag(true)
  }

  // Paste and the keyboard. Registered again on each render so the handlers are never stale.
  useEffect(() => {
    const paste = async (e: ClipboardEvent) => {
      if (isTyping(e.target) || modalOpen() || !isActiveArea(areaID)) return
      const copied = copiedElements(e)
      if (copied) {
        e.preventDefault()
        // Pasted on the board it came from, it lands just beside the original; elsewhere, in the middle of the view.
        const own = copied.section === section.id && copied.items.length ? unionRects(copied.items.map(i => i.frame)) : undefined
        const point: Point = own ? [midX(own) + 24, midY(own) + 24] : centre()
        const added = pasteElements(copied, project.id, section.id, { point })
        if (added.length) setSel(new Set(added))
        return
      }
      const files = [...(e.clipboardData?.files ?? [])]
      const text = e.clipboardData?.getData('text/plain')?.trim()
      if (files.length) { e.preventDefault(); addImported(await importFiles(files), centre()) }
      else if (text && /^https:\/\/\S+$/.test(text)) { e.preventDefault(); addImported(await importWeb([youTubePick(text) ?? { urls: pinterestCandidates(text), info: { source: text } }]), centre()) }
      else if (text) { e.preventDefault(); pasteText(text, e.clipboardData?.getData('text/html') ?? '') }
    }
    const key = (e: KeyboardEvent) => {
      if (isTyping(e.target) || modalOpen() || !isActiveArea(areaID)) return
      const { sel: s, items: all, drawing: sketching, view: v } = latest.current
      const mod = e.ctrlKey || e.metaKey
      const k = e.key.toLowerCase()
      if (k === 'escape') { if (sketching) setDrawing(false); else if (chosenLink) setChosenLink(undefined); else setSel(new Set()) }
      else if ((k === 'delete' || k === 'backspace') && chosenLink && parentOf(board, chosenLink) !== undefined) deleteLink(chosenLink)
      else if (k === ' ' && !mod && !e.altKey && !e.repeat && canPeek()) void togglePeek(getState().lib, assetsOf(s))
      else if ((k === 'delete' || k === 'backspace') && s.size) remove(s)
      else if (mod && k === 'a') { const hidden = hiddenIDs(board); setSel(new Set(all.filter(i => !hidden.has(i.id)).map(i => i.id))) }
      else if (mind && !mod && k === 'tab' && s.size === 1) addMindChild([...s][0])
      else if (mind && !mod && k === 'enter' && s.size === 1) addMindSibling([...s][0])
      // One kind of group: a named, coloured frame around its elements.
      else if (mod && k === 'g' && s.size) { if (e.shiftKey) mutate(m => ungroup(m, s)); else frameSelection(s) }
      else if (mod && k === 'd' && s.size) duplicate(s)
      else if (mod && (k === '=' || k === '+')) zoomTo(v.scale * 1.25)
      else if (mod && k === '-') zoomTo(v.scale / 1.25)
      else if (mod && k === '0') zoomTo(1)
      else if (!mod && e.shiftKey && e.code === 'Digit1') fit()
      else if (!mod && e.shiftKey && e.code === 'Digit2') fitSelection()
      else if (!mod && k === ']' && s.size) mutate(m => bringToFront(m, s))
      else if (!mod && k === '[' && s.size) mutate(m => sendToBack(m, s))
      else if (!mod && !e.altKey && ['+', '=', '-', '_'].includes(k) && s.size) moveLayer(s, k === '+' || k === '=', e.repeat)
      else if (k.startsWith('arrow') && s.size === 1 && keepsLayout(board) && (parentOf(board, [...s][0]) !== undefined || hasChildren(board, [...s][0]))) {
        const id = [...s][0]
        const next = neighbour(id, k === 'arrowleft' ? -1 : k === 'arrowright' ? 1 : 0, k === 'arrowup' ? -1 : k === 'arrowdown' ? 1 : 0)
        if (next) { setSel(new Set([next])); keepVisible(next) }
      } else if (k.startsWith('arrow') && s.size) {
        const step = e.shiftKey ? 10 : 1
        const dx = k === 'arrowleft' ? -step : k === 'arrowright' ? step : 0, dy = k === 'arrowup' ? -step : k === 'arrowdown' ? step : 0
        mutate(m => { for (const id of s) updateItem(m, id, i => { i.frame = offsetRect(i.frame, dx, dy) }) }, `nudge-${[...s].join()}`)
      } else return
      e.preventDefault()
    }
    // Ctrl+C and Ctrl+X: the selected elements, to paste on any board.
    const copy = (cut: boolean) => (e: ClipboardEvent) => {
      if (isTyping(e.target) || modalOpen() || !isActiveArea(areaID) || latest.current.drawing) return
      const s = latest.current.sel
      const current = getState().lib.projects.find(p => p.id === project.id)?.sections.find(x => x.id === section.id)
      if (!current || !s.size || !copyElements(e, current, s)) return
      if (cut) remove(s)
    }
    const onCopy = copy(false), onCut = copy(true)
    addEventListener('paste', paste); addEventListener('keydown', key); addEventListener('copy', onCopy); addEventListener('cut', onCut)
    return () => { removeEventListener('paste', paste); removeEventListener('keydown', key); removeEventListener('copy', onCopy); removeEventListener('cut', onCut) }
  })

  // MARK: Pointer gestures

  // Fingers on the board: one drags what it touches or moves the board, two pinch to zoom and move it.
  const touches = useRef(new Map<number, Point>())
  const pinchOf = (): { mid: Point; distance: number } => {
    const [a, b] = [...touches.current.values()]
    return { mid: [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2], distance: Math.max(Math.hypot(a[0] - b[0], a[1] - b[1]), 1) }
  }
  /** Lets go of whatever one finger had started, because a second one came down. */
  const dropGesture = () => {
    gesture.current = undefined
    setOver(new Map()); setMarquee(undefined); setGuides({}); setLive(undefined); setLifted(false); setLayeredDrag(false)
    setToNote(false); setDropTarget(undefined); setGhosts(new Map()); setPull(undefined); noteDrops.end(); boardDrops.end()
  }

  const onPointerDown = (e: React.PointerEvent) => {
    const target = e.target as HTMLElement
    // Presses in menus and popovers reach here through React although they are drawn elsewhere.
    if (!root.current!.contains(target) || target.closest('textarea, input')) return
    const touch = e.pointerType === 'touch'
    if (touch) {
      touches.current.set(e.pointerId, local(e))
      if (touches.current.size >= 2) {
        try { root.current!.setPointerCapture(e.pointerId) } catch { /* not an active pointer */ }
        dropGesture()
        gesture.current = { kind: 'pinch', ...pinchOf(), view: latest.current.view }
        return
      }
    }
    finishEditing()
    const p = local(e), cp = toCanvas(view, p)
    if (e.button === 2) return
    const link = (target as Element).closest<SVGElement>('[data-link]')?.dataset.link
    setChosenLink(e.button === 0 && !drawing ? link : undefined)
    if (link && e.button === 0 && !drawing) { setSel(new Set()); return }
    try { root.current!.setPointerCapture(e.pointerId) } catch { /* not an active pointer */ }
    if (e.button === 1) { gesture.current = { kind: 'pan', start: p, offset: view.offset }; return }
    if (drawing) {
      const t = getTools()
      if (t.mode === 'eraser') {
        gesture.current = { kind: 'draw', stroke: { id: uuid(), tool: 'pen', color: '', width: 0, points: [] } }
        mutate(m => eraseAt(m, cp, eraserRadius / view.scale), `erase-${section.id}`)
        return
      }
      const stroke: Stroke = { id: uuid(), tool: t.mode, color: t.color, width: t.width / view.scale, points: [cp] }
      gesture.current = { kind: 'draw', stroke }; setLive(stroke); return
    }
    // Mind map mode: pulling from the thick edge of an element draws a string to another one.
    const edge = target.closest<HTMLElement>('[data-edge]')?.dataset.edge
    if (edge && mind) {
      finishEditing()
      gesture.current = { kind: 'branch', from: edge, start: p, moved: false, edge: true }
      return
    }
    const handle = target.closest<HTMLElement>('[data-handle]')?.dataset.handle
    if (handle && sel.size === 1) {
      const id = [...sel][0], item = byId.get(id)!
      gesture.current = handle === 'rotate' ? { kind: 'rotate', id } : { kind: 'resize', id, corner: handle as Corner, start: cp, frame: item.frame }
      return
    }
    if (target.closest('[data-fold]')) return
    const groupID = target.closest<HTMLElement>('[data-group]')?.dataset.group
    const id = target.closest<HTMLElement>('[data-item]')?.dataset.item ?? (groupID ? items.find(i => i.groupID === groupID)?.id : undefined)
    const adding = e.shiftKey || e.ctrlKey || e.metaKey
    if (id) {
      const own = expandGroups(board, new Set([id]))
      const next = sel.has(id) ? sel : new Set([...(adding ? sel : []), ...own])
      setSel(next)
      const grouped = expandGroups(board, next)
      // An idea carries what hangs from it.
      const ids = [...(mind ? new Set([...grouped, ...descendants(board, grouped)]) : grouped)]
      // Shift or Ctrl on a selected item takes it out again, but only if it wasn't dragged.
      gesture.current = { kind: 'move', start: cp, ids, frames: new Map(ids.map(i => [i, byId.get(i)!.frame])), moved: false, toggle: adding && sel.has(id) ? id : undefined,
        blink: adding ? undefined : linkUnder(e.clientX, e.clientY) }
      return
    }
    if (e.altKey) { gesture.current = { kind: 'pan', start: p, offset: view.offset }; return }
    if (!adding) setSel(new Set())
    if (touch) { gesture.current = { kind: 'pan', start: p, offset: view.offset }; return }
    gesture.current = { kind: 'marquee', start: p, base: adding ? sel : new Set() }
  }

  const lastPointer = useRef<Point>([0, 0])
  const onPointerMove = (e: React.PointerEvent) => {
    lastPointer.current = [e.clientX, e.clientY]
    if (e.pointerType === 'touch' && touches.current.has(e.pointerId)) touches.current.set(e.pointerId, local(e))
    const g = gesture.current
    if (!g) return
    if (g.kind === 'pinch') {
      if (touches.current.size < 2) return
      const { mid, distance } = pinchOf()
      const z = zoomed(g.view, g.view.scale * distance / g.distance, g.mid)
      commitView({ ...z, offset: [z.offset[0] + mid[0] - g.mid[0], z.offset[1] + mid[1] - g.mid[1]] })
      return
    }
    const p = local(e), cp = toCanvas(view, p)
    if (g.kind === 'pan') commitView({ ...view, offset: [g.offset[0] + p[0] - g.start[0], g.offset[1] + p[1] - g.start[1]] })
    else if (g.kind === 'marquee') {
      const r = rect(Math.min(p[0], g.start[0]), Math.min(p[1], g.start[1]), Math.abs(p[0] - g.start[0]), Math.abs(p[1] - g.start[1]))
      setMarquee(r)
      const tl = toCanvas(view, [rx(r), ry(r)])
      const area = rect(tl[0], tl[1], rw(r) / view.scale, rh(r) / view.scale)
      setSel(expandGroups(board, new Set([...g.base, ...items.filter(i => intersects(itemBounds(i), area)).map(i => i.id)])))
    } else if (g.kind === 'move') {
      let dx = cp[0] - g.start[0], dy = cp[1] - g.start[1]
      if (!g.moved && Math.hypot(dx, dy) * view.scale < 3) return
      g.moved = true
      if (!e.ctrlKey && !e.metaKey) {
        const moving = unionRects(g.ids.map(id => itemBounds({ ...byId.get(id)!, frame: g.frames.get(id)! })))
        const snap = snapRect(offsetRect(moving, dx, dy), items.filter(i => !g.ids.includes(i.id)).map(itemBounds), 6 / view.scale)
        dx += snap.dx; dy += snap.dy; setGuides({ v: snap.vertical, h: snap.horizontal })
      } else setGuides({})
      setOver(new Map(g.ids.map(id => [id, { frame: offsetRect(g.frames.get(id)!, dx, dy) }])))
      g.delta = [dx, dy]
      setLifted(true)
      if (mind) {
        const target = nodeAt(cp, new Set(g.ids))
        g.target = target
        setDropTarget(target)
        const copy = structuredClone(board)
        land(copy, g.ids, dx, dy, target)
        const preview = new Map<UUID, Rect>()
        for (const i of copy.items) {
          const start = g.frames.get(i.id)
          if (!start) continue
          if (Math.abs(rx(start) + dx - rx(i.frame)) > 1 || Math.abs(ry(start) + dy - ry(i.frame)) > 1) preview.set(i.id, i.frame)
        }
        setGhosts(preview)
      }
      const link = noteLinkFor(g.ids)
      g.toNote = noteDrops.hover(e.clientX, e.clientY, link)
      // Or over another board in another area: letting go copies it there.
      if (g.toNote) boardDrops.end()
      g.toBoard = !g.toNote && boardDrops.hover(e.clientX, e.clientY, dragPayload(g.ids))
      setToNote(g.toNote || g.toBoard)
    } else if (g.kind === 'branch') {
      if (!g.moved && Math.hypot(p[0] - g.start[0], p[1] - g.start[1]) <= 3) return
      g.moved = true
      setPull({ from: g.from, to: p })
      const own = new Set<UUID>([g.from])
      for (let up = parentOf(board, g.from), n = 0; up && n < 64; up = parentOf(board, up), n++) own.add(up)
      setDropTarget(nodeAt(cp, own))
    } else if (g.kind === 'resize') {
      const item = byId.get(g.id)!
      const delta: [number, number] = [cp[0] - g.start[0], cp[1] - g.start[1]]
      if ('image' in item.content && e.altKey) {
        // Alt: the picture stays put and the frame crops it.
        const cut = cropResize(g.frame, g.corner, delta, itemRotation(item), item.crop)
        setOver(new Map([[g.id, { frame: cut.frame, crop: cut.crop ?? null }]]))
        return
      }
      if ('image' in item.content && e.shiftKey) {
        // Shift: width and height change apart, pulling the picture out of shape.
        setOver(new Map([[g.id, { frame: resizeTurned(g.frame, g.corner, delta, itemRotation(item), true), stretch: true }]]))
        return
      }
      let f = itemRotation(item) ? resizeTurned(g.frame, g.corner, delta, itemRotation(item)) : resizeFromCorner(g.frame, g.corner, delta)
      if ('text' in item.content && e.shiftKey) {
        // Shift: the box changes width; the writing keeps its size and wraps to fit.
        const local = rotateVector(delta, -itemRotation(item))
        const width = Math.max(rw(g.frame) + (g.corner.endsWith('Left') ? -local[0] : local[0]), 40)
        f = rect(g.corner.endsWith('Left') ? rx(g.frame) + rw(g.frame) - width : rx(g.frame), ry(g.frame), width,
          measureText(item.content.text._0, textSizeOf(item), width, { font: item.font, bold: item.bold, italic: item.italic }))
        setOver(new Map([[g.id, { frame: f }]]))
        return
      }
      if ('text' in item.content) {
        // Dragging a corner makes the writing bigger or smaller, the way it does a picture.
        const w = Math.max(rw(f), 40)
        const fontScale = clampScale((item.fontScale ?? 1) * (w / Math.max(rw(g.frame), 1)))
        const width = rw(g.frame) * (fontScale / (item.fontScale ?? 1))
        f = rect(g.corner.endsWith('Left') ? rx(g.frame) + rw(g.frame) - width : rx(g.frame), ry(g.frame), width,
          measureText(item.content.text._0, textPoints[item.content.text._1] * fontScale, width, { font: item.font, bold: item.bold, italic: item.italic }))
        setOver(new Map([[g.id, { frame: f, fontScale }]]))
        return
      }
      setOver(new Map([[g.id, { frame: f }]]))
    } else if (g.kind === 'rotate') {
      const item = byId.get(g.id)!
      let deg = (Math.atan2(cp[1] - midY(item.frame), cp[0] - midX(item.frame)) * 180) / Math.PI + 90
      deg = ((deg % 360) + 360) % 360
      const snapped = Math.round(deg / 45) * 45
      if (Math.abs(deg - snapped) <= 4) deg = snapped % 360
      setOver(new Map([[g.id, { frame: item.frame, rotation: deg }]]))
    } else if (g.kind === 'draw') {
      if (getTools().mode === 'eraser') { mutate(m => eraseAt(m, cp, eraserRadius / view.scale), `erase-${section.id}`); return }
      const pts = g.stroke.points
      const last = pts[pts.length - 1]
      if (g.stroke.tool === 'line' || g.stroke.tool === 'arrow') g.stroke = { ...g.stroke, points: [pts[0], cp] }
      else if (Math.hypot(cp[0] - last[0], cp[1] - last[1]) * view.scale >= 1.5) g.stroke = { ...g.stroke, points: [...pts, cp] }
      setLive(g.stroke)
    }
  }

  const onPointerUp = (e?: React.PointerEvent) => {
    if (e?.pointerType === 'touch') touches.current.delete(e.pointerId)
    const g = gesture.current
    if (g?.kind === 'pinch') { if (touches.current.size < 2) gesture.current = undefined; return }
    gesture.current = undefined
    setMarquee(undefined); setGuides({})
    if (!g) return
    if (g.kind === 'move') {
      const o = overRef.current
      const link = g.moved && g.toNote ? noteLinkFor(g.ids) : undefined
      const [px, py] = lastPointer.current
      noteDrops.end(); boardDrops.end()
      setLifted(false); setLayeredDrag(false); setToNote(false); setDropTarget(undefined); setGhosts(new Map())
      // Dropped on a note: the note links to it, and it goes back where it was.
      if (link && noteDrops.drop(px, py, link.link, link.title, droppedPicture(g.ids))) { glide() }
      // Copied to another board: it goes back where it was.
      else if (g.moved && g.toBoard && boardDrops.drop(dragPayload(g.ids), px, py)) { glide() }
      else if (g.moved && mind && g.delta) {
        const [dx, dy] = g.delta, target = g.target
        glide()
        mutate(m => land(m, g.ids, dx, dy, target))
        if (target) setSel(new Set(g.ids.filter(id => { const p = parentOf(board, id); return p === undefined || !g.ids.includes(p) })))
      }
      else if (g.moved) mutate(m => { for (const [id, v] of o) updateItem(m, id, i => { i.frame = v.frame }) })
      else if (g.toggle) { const next = new Set(sel); for (const id of expandGroups(board, new Set([g.toggle]))) next.delete(id); setSel(next) }
      // A click on linked words follows the link.
      else if (g.blink) followBoardLink(g.blink)
    } else if (g.kind === 'branch') {
      const target = dropTarget
      setPull(undefined); setDropTarget(undefined)
      if (!g.moved) { if (!g.edge) addMindChild(g.from) }
      else if (target) { glide(); mutate(m => { link(m, target, g.from) }); setSel(new Set([target])) }
      // Let go on an empty spot of a moodboard: no string.
      else if (!mind) { /* nothing */ }
      else {
        // A new idea where the branch was let go; spacing tidies it if it is on.
        finishEditing()
        const item = makeNode(), at = toCanvas(view, pull?.to ?? g.start)
        item.frame = rect(at[0] - rw(item.frame) / 2, at[1] - rh(item.frame) / 2, rw(item.frame), rh(item.frame))
        glide()
        mutate(m => { m.items.push(item); link(m, item.id, g.from); if (keepsLayout(m)) settle(m, new Set([item.id])) }, `text-${item.id}`)
        setSel(new Set([item.id])); setEditing({ kind: 'text', id: item.id })
      }
    } else if (g.kind === 'resize' || g.kind === 'rotate') {
      const o = overRef.current
      mutate(m => { for (const [id, v] of o) updateItem(m, id, i => {
        i.frame = v.frame
        if (v.fontScale !== undefined) setFontScale(i, v.fontScale)
        if (v.crop === null) delete i.crop; else if (v.crop) i.crop = v.crop
        if (v.stretch) i.stretch = true
        if (g.kind === 'rotate') { if (Math.round(v.rotation ?? 0) % 360 === 0) delete i.rotation; else i.rotation = Math.round((v.rotation ?? 0) * 10) / 10 }
      }) })
    } else if (g.kind === 'draw') {
      const stroke = g.stroke
      if (stroke.points.length) {
        if (stroke.points.length === 1) stroke.points = [stroke.points[0], [stroke.points[0][0] + 0.01, stroke.points[0][1]]]
        mutate(m => { drawStroke(m, stroke) })
      } else endCoalescing()
      setLive(undefined)
    }
    setOver(new Map())
  }

  const onDoubleClick = (e: React.MouseEvent) => {
    if (drawing || !root.current!.contains(e.target as HTMLElement) || (e.target as HTMLElement).closest('textarea, input')) return
    // The pointer is captured on press, so ask what is really under it.
    const under = document.elementFromPoint(e.clientX, e.clientY) as HTMLElement | null
    const groupID = under?.closest<HTMLElement>('[data-group]')?.dataset.group
    if (groupID) { setGroupEditing(groupID); return }
    if (under?.closest('[data-fold], [data-branch]')) return
    const id = under?.closest<HTMLElement>('[data-item]')?.dataset.item
    const item = id ? byId.get(id) : undefined
    if (!item) addText(canvasPoint(e))
    else if ('text' in item.content) { setSel(new Set([item.id])); setEditing({ kind: 'text', id: item.id }) }
    else if ('swatch' in item.content) { copyText(item.content.swatch._0); announce(tr('{0} copied', item.content.swatch._0)) }
    else if ('image' in item.content) setEditing({ kind: 'note', id: item.id })
  }

  const onDrop = async (e: React.DragEvent) => {
    e.preventDefault(); setDropping(false)
    const at = canvasPoint(e)
    const target = mind ? nodeAt(at, new Set()) : undefined
    const list = await importDrop(e.dataTransfer)
    if (target) hang(list, target); else addImported(list, at)
  }

  // MARK: Context menu

  const groupMenu = (g: { id: UUID; name: string; color: string }): MenuItem[] => [
    { label: tr('Rename'), onClick: () => setGroupEditing(g.id) },
    { label: tr('Colour'), items: branchColors.map((hex, k) => ({ label: tr(branchColorNames[k]), checked: g.color === hex, onClick: () => mutate(m => updateGroupStyle(m, g.id, x => { x.color = hex })) })) },
    divider,
    { label: tr('Ungroup'), onClick: () => mutate(m => ungroup(m, new Set(m.items.filter(i => i.groupID === g.id).map(i => i.id)))) },
  ]
  const deleteLink = (child: UUID) => { setChosenLink(undefined); glide(); mutate(m => unlink(m, new Set([child]))) }

  const onContextMenu = (e: React.MouseEvent) => {
    const link = (e.target as Element).closest<SVGElement>('[data-link]')?.dataset.link
    if (link) { menu.open(e, [{ label: tr('Delete Link'), danger: true, onClick: () => deleteLink(link) }]); return }
    const groupID = (e.target as HTMLElement).closest<HTMLElement>('[data-group]')?.dataset.group
    const style = groupID ? board.groupStyles?.find(g => g.id === groupID) : undefined
    if (style) { menu.open(e, groupMenu(style)); return }
    const id = (e.target as HTMLElement).closest<HTMLElement>('[data-item]')?.dataset.item
    const item = id ? byId.get(id) : undefined
    if (!item && !drawing && !typography) {
      // On an empty spot: what the bar offers, where the click was.
      const at = canvasPoint(e)
      menu.open(e, [
        { label: tr('Add Images or Videos…'), onClick: () => void chooseAndImport('media').then(list => addImported(list, at)) },
        { label: tr('Add Text'), onClick: () => addText(at) },
        divider,
        { label: tr('Select All'), disabled: !items.length, onClick: () => { const hidden = hiddenIDs(board); setSel(new Set(items.filter(i => !hidden.has(i.id)).map(i => i.id))) } },
        { label: tr('Show Everything'), disabled: !items.length, onClick: fit },
        { label: tr('Actual size'), onClick: () => zoomTo(1) },
      ])
      return
    }
    if (!item || drawing) { e.preventDefault(); return }
    const targets = sel.has(item.id) ? sel : expandGroups(board, new Set([item.id]))
    if (!sel.has(item.id)) setSel(targets)
    const c = item.content
    const asset = itemAsset(item)
    const folded = board.collapsed?.includes(item.id)
    menu.open(e, [
      ...(mind ? [
        { label: tr('Add Branch'), onClick: () => addMindChild(item.id) },
        { label: tr('Add Sibling'), onClick: () => addMindSibling(item.id) },
        ...(hasChildren(board, item.id) ? [{ label: folded ? tr('Expand Branch') : tr('Collapse Branch'), onClick: () => { glide(); mutate(m => { toggleCollapsed(m, item.id); layoutMindMap(m) }) } }] : []),
        ...(parentOf(board, item.id) !== undefined ? [{ label: tr('Detach from Branch'), onClick: () => mutate(m => unlink(m, targets)) }] : []),
        divider,
      ] : parentOf(board, item.id) !== undefined ? [
        { label: tr('Detach from Branch'), onClick: () => mutate(m => unlink(m, targets)) },
        divider,
      ] : []),
      ...('text' in c ? [
        { label: tr('Edit Text'), onClick: () => { setSel(new Set([item.id])); setEditing({ kind: 'text' as const, id: item.id }) } },
      ] : [{ label: item.note ? tr('Edit Note') : tr('Add Note'), onClick: () => { setSel(new Set([item.id])); setEditing({ kind: 'note' as const, id: item.id }) } }]),
      ...('swatch' in c ? [{ label: tr('Copy {0}', c.swatch._0), onClick: () => copyText(c.swatch._0) }] : []),
      ...(asset ? [
        ...(canPeek() ? [{ label: tr('Quick Look'), onClick: () => {
          const chosen = assetsOf(targets)
          showPeek(getState().lib, chosen.length ? chosen : [asset], Math.max(0, chosen.indexOf(asset)))
        } }] : []),
        { label: tr('Replace…'), onClick: () => void replace(item.id) },
        ...(item.crop || item.stretch ? [{ label: tr('Show Whole Image'), onClick: () => showWhole(item.id) }] : []),
        { label: tr('Colour Palette…'), onClick: () => setUI({ palette: { asset, sectionID: section.id, itemID: item.id } }) },
        { label: tr('Details & Tags…'), onClick: () => setUI({ info: asset }) },
        divider,
        ...assetItems(asset),
      ] : []),
      divider,
      { label: tr('Arrange'), items: arrangeItems(targets) },
      { label: tr('Rotate'), items: [
        { label: tr('15° Left'), onClick: () => turn(targets, -15) }, { label: tr('15° Right'), onClick: () => turn(targets, 15) },
        { label: tr('90° Right'), onClick: () => turn(targets, 90) }, { label: tr('Straighten'), onClick: () => turn(targets) },
      ] },
      ...sendItems({ project: project.id, section: section.id }, targets),
      noteLinkMenu(project.id, noteLinkFor([...targets])?.link ?? { kind: 'element', section: section.id, element: item.id }),
      divider,
      { label: tr('Bring to Front'), onClick: () => mutate(m => bringToFront(m, targets)) },
      { label: tr('Send to Back'), onClick: () => mutate(m => sendToBack(m, targets)) },
      { label: tr('Duplicate'), onClick: () => duplicate(targets) },
      divider,
      { label: tr('Delete'), danger: true, onClick: () => remove(targets) },
    ])
  }

  // MARK: Rendering

  const hidden = hiddenIDs(board)
  const selected = items.filter(i => sel.has(i.id) && !hidden.has(i.id)).map(shown)
  const single = selected.length === 1 && !drawing && !editing ? selected[0] : undefined
  const colourable = selected.filter(i => 'text' in i.content || 'drawing' in i.content)
  const first = colourable[0]
  const currentColour = first && ('drawing' in first.content ? first.content.drawing._0.strokes[0]?.color : first.color)
  let step = 28 * view.scale
  while (step > 0 && step < 14) step *= 2
  const dot = Math.min(Math.max(view.scale, 0.6), 1.6) * 1.1
  const tidied = (selected.length > 1 ? selected : items).map(i => i.id)
  const visible = items.filter(i => !hidden.has(i.id))
  const shownById = new Map(visible.map(i => [i.id, shown(i)]))
  const lineScale = Math.min(Math.max(view.scale, 0.4), 2)
  const spacing = board.autoLayout !== false
  const folds = !!board.collapsed?.length
  const handleFor = single && mind && !pull && !gesture.current ? single : undefined

  /** Turns mind map mode on or off. The strings stay either way; the mode shows ideas as bubbles,
   *  lets strings be pulled from their edges, and brings the mind map bar. */
  const toggleMindMapMode = () => {
    finishEditing(); glide()
    mutate(m => {
      if (isMindMap(m)) { delete m.purpose; return }
      m.purpose = 'mindmap'
      // A moodboard laid out by hand keeps its layout until spacing is turned on.
      if (m.autoLayout === undefined && !m.links?.length && m.items.length > 1) m.autoLayout = false
    })
  }

  const restyle = (ids: Set<UUID>, fn: (i: CanvasItem) => void) => mutate(m => restyleText(m, ids, fn, measureItem), `restyle-${[...ids].join()}`)
  /** Text and sketches get bigger or smaller; text is measured again in its own typeface. */
  const resizeBy = (ids: Set<UUID>, factor: number) => mutate(m => {
    scaleItems(m, ids, factor, (t, p, w) => measureText(t, p, w))
    for (const i of m.items) if (ids.has(i.id) && 'text' in i.content) i.frame = [i.frame[0], [i.frame[1][0], measureItem(i)]]
  }, `size-${[...ids].join()}`)
  const styleText = (ids: Set<UUID>, style: TextStyle) => mutate(m => applyStyle(m, ids, style, measureItem))

  /**
   * Settings appear where they are useful: just above what is selected, with only what fits it.
   * Text gets colour, size, weight, alignment, style and a gear for everything else; sketches get
   * colour and size; a picture gets its own tools; several elements get arranging and grouping.
   */
  const selectionBar = () => {
    if (!selected.length) return null
    const ids = new Set(selected.map(i => i.id))
    const texts = selected.filter(i => 'text' in i.content)
    const colourable = selected.filter(i => 'text' in i.content || 'drawing' in i.content)
    const allText = texts.length > 0 && texts.length === selected.length
    // The framed group when the selection is exactly its elements.
    const groupID = selected[0].groupID
    const zone = groupID && selected.every(i => i.groupID === groupID) && visible.every(i => i.groupID !== groupID || sel.has(i.id))
      ? board.groupStyles?.find(g => g.id === groupID) : undefined
    const union = toScreen(view, unionRects(selected.map(i => i.frame)))
    // A whole group: the bar keeps clear of its frame and of the name on top of it.
    const framed = zone && toScreen(view, groupFrameRect(selected.map(i => i.frame)))
    const box: Rect = framed ? [[framed[0][0], framed[0][1] - 28], [framed[1][0], framed[1][1] + 28]] : union
    // Clear of the rotate handle of a single element, and below it when there is no room above.
    const lift = selected.length === 1 ? 52 : 34
    const y = ry(box) - lift >= 24 ? ry(box) - lift : Math.min(ry(box) + rh(box) + 34, size[1] - 70)
    const x = Math.min(Math.max(rx(box) + rw(box) / 2, 220), Math.max(size[0] - 220, 220))
    const firstText = texts[0]
    const styles = stylesOf(lib)
    const currentStyle = firstText && styles.find(st => st.id === firstText.textStyle)
    const align = firstText?.align ?? 'left'
    const nextAlign = align === 'left' ? 'center' : align === 'center' ? 'right' : 'left'
    const single = selected.length === 1 ? selected[0] : undefined
    const asset = single && itemAsset(single)
    const swatch = single && 'swatch' in single.content ? single.content.swatch._0 : undefined
    const colourIDs = new Set(colourable.map(i => i.id))
    const toggle = (on: boolean, icon: string, title: string, set: () => void) =>
      <button className={`icon-btn ${on ? 'sel' : ''}`} aria-pressed={on} title={title} aria-label={title} onClick={set}><Icon name={icon} size={15} /></button>
    return (
      <FloatingBar className="selection-bar">
        <div className="selection-bar-inner" style={{ left: x, top: y }}>
          {colourable.length > 0 && <>
            <button className="colour-dot" title={allText ? tr('Text colour') : tr('Colour')} aria-label={allText ? tr('Text colour') : tr('Colour')}
              style={{ background: (colourable[0].color ?? ('drawing' in colourable[0].content ? colourable[0].content.drawing._0.strokes[0]?.color : undefined)) ?? 'var(--text)' }}
              onClick={e => setBarPopover(barPopover?.kind === 'colour' ? undefined : { kind: 'colour', at: anchorOf(e) })} />
            <IconButton name="textSmaller" title={tr('Smaller')} onClick={() => resizeBy(colourIDs, 1 / 1.15)} />
            {allText && <span className="points">{Math.round(textSizeOf(firstText))}</span>}
            <IconButton name="textLarger" title={tr('Larger')} onClick={() => resizeBy(colourIDs, 1.15)} />
          </>}
          {allText && <>
            <BarSep />
            {toggle(!!firstText.bold, 'bold', tr('Bold'), () => restyle(ids, i => { if (firstText.bold) delete i.bold; else i.bold = true }))}
            {toggle(!!firstText.italic, 'italic', tr('Italic'), () => restyle(ids, i => { if (firstText.italic) delete i.italic; else i.italic = true }))}
            <IconButton name={alignIcon[align]} title={`${tr('Alignment')}: ${tr(alignName[align])}`} onClick={() => restyle(ids, i => { if (nextAlign === 'left') delete i.align; else i.align = nextAlign })} />
            <MenuButton className="style-menu" title={tr('Text style')} items={() => styles.map(st => ({ label: tr(st.name), checked: firstText.textStyle === st.id, onClick: () => styleText(ids, st) }))}>
              {currentStyle ? tr(currentStyle.name) : tr('Style')}
            </MenuButton>
            {texts.length === 1 && <IconButton name="link" title={tr('Link words to a note or another element (Ctrl+K)')} onClick={e => linkFromBar(texts[0].id, e)} />}
            <button className="icon-btn" title={tr('Font, styles and more')} aria-label={tr('Font, styles and more')}
              onClick={e => setBarPopover(barPopover?.kind === 'text' ? undefined : { kind: 'text', at: anchorOf(e) })}><Icon name="sliders" size={16} /></button>
          </>}
          {asset && <>
            {colourable.length > 0 && <BarSep />}
            {(single!.crop || single!.stretch) && <IconButton name="expand" title={tr('Show Whole Image')} onClick={() => showWhole(single!.id)} />}
            <IconButton name="swatches" title={tr('Colour palette')} onClick={() => setUI({ palette: { asset, sectionID: section.id, itemID: single!.id } })} />
            <IconButton name="note" title={single!.note ? tr('Edit note') : tr('Add note')} onClick={() => setEditing({ kind: 'note', id: single!.id })} />
            <IconButton name="info" title={tr('Details & tags')} onClick={() => setUI({ info: asset })} />
          </>}
          {swatch && <IconButton name="copy" title={tr('Copy {0}', swatch)} onClick={() => { copyText(swatch); announce(tr('{0} copied', swatch)) }} />}
          {zone && <>
            {colourable.length > 0 && <BarSep />}
            <button className="colour-dot" title={tr('Group colour')} aria-label={tr('Group colour')} style={{ background: zone.color }}
              onClick={e => setBarPopover(barPopover?.kind === 'group' ? undefined : { kind: 'group', at: anchorOf(e) })} />
            <span className="bar-icon" title={tr('Group fill')}><Icon name="fill" size={15} /></span>
            <input type="range" className="group-fill" min={0} max={1} step={0.01} value={groupFill(zone)} title={tr('Group fill')} aria-label={tr('Group fill')}
              onChange={e => { const v = +e.target.value; mutate(m => updateGroupStyle(m, zone.id, x => { x.opacity = v }), `group-fill-${zone.id}`) }} onPointerUp={() => endCoalescing()} />
            <IconButton name="rename" title={tr('Rename')} onClick={() => setGroupEditing(zone.id)} />
            <IconButton name="ungroup" title={tr('Ungroup')} onClick={() => mutate(m => ungroup(m, new Set(m.items.filter(i => i.groupID === zone.id).map(i => i.id))))} />
          </>}
          {selected.length > 1 && <>
            {(colourable.length > 0 || zone) && <BarSep />}
            <MenuButton className="icon-btn" title={tr('Align, distribute and group')} items={() => arrangeItems(sel)}><Icon name="align" size={16} /></MenuButton>
            {!zone && <IconButton name="dashedRect" title={tr('Group the selection (Ctrl+G)')} onClick={() => frameSelection(sel)} />}
          </>}
          {selected.length === 1 && !zone && !selected[0].groupID &&
            <IconButton name="dashedRect" title={tr('Group the selection (Ctrl+G)')} onClick={() => frameSelection(sel)} />}
          {selected.some(i => parentOf(board, i.id) !== undefined) &&
            <IconButton name="scissors" title={tr('Detach from Branch')} onClick={() => { glide(); mutate(m => unlink(m, ids)) }} />}
        </div>
        {barPopover?.kind === 'colour' && colourable.length > 0 && (
          <Popover at={barPopover.at} onClose={() => setBarPopover(undefined)} width={300}>
            <ColorRow selected={colourable[0].color} onPick={hex => mutate(m => recolor(m, colourIDs, hex), `colour-${[...colourIDs].join()}`)} />
            {colourable.some(i => i.color) && <button className="link" onClick={() => mutate(m => { for (const i of m.items) if (colourIDs.has(i.id)) { delete i.color; delete i.textStyle } })}>{tr('Theme colour')}</button>}
          </Popover>
        )}
        {barPopover?.kind === 'group' && zone && (
          <Popover at={barPopover.at} onClose={() => setBarPopover(undefined)} width={300}>
            <ColorRow selected={zone.color} onPick={hex => mutate(m => updateGroupStyle(m, zone.id, x => { x.color = hex }), `group-colour-${zone.id}`)} />
          </Popover>
        )}
        {barPopover?.kind === 'text' && allText && (
          <Popover at={barPopover.at} onClose={() => setBarPopover(undefined)} width={300}>
            <TextSettingsPanel items={texts} styles={styles}
              change={fn => restyle(ids, fn)}
              setPoints={points => mutate(m => setTextPoints(m, ids, points, measureItem), `points-${[...ids].join()}`)}
              applyStyle={st => styleText(ids, st)}
              saveStyle={st => edit(l => saveStyle(l, st, measureItem))}
              deleteStyle={id => edit(l => deleteStyle(l, id))} />
          </Popover>
        )}
      </FloatingBar>
    )
  }

  return (
    <div ref={root} className={`mood ${drawing ? 'drawing' : ''} ${gliding ? 'gliding' : ''} ${mind ? 'mind' : ''} ${typography ? 'typography' : ''}`} tabIndex={-1}
      style={{ backgroundImage: `radial-gradient(circle, var(--dot) ${dot}px, transparent ${dot + 0.5}px)`, backgroundSize: `${step}px ${step}px`, backgroundPosition: `${view.offset[0] - step / 2}px ${view.offset[1] - step / 2}px` }}
      onPointerDown={onPointerDown} onPointerMove={onPointerMove} onPointerUp={onPointerUp} onPointerCancel={onPointerUp}
      onDoubleClick={onDoubleClick} onContextMenu={onContextMenu}
      onDragOver={e => { e.preventDefault(); setDropping(true) }} onDragLeave={e => { if (!e.currentTarget.contains(e.relatedTarget as Node)) setDropping(false) }} onDrop={onDrop}>
      {/* Group fills sit under everything, so a strong fill never covers the elements. */}
      {(board.groupStyles ?? []).map(g => {
        const members = visible.filter(i => i.groupID === g.id).map(shown)
        if (!members.length) return null
        const box = toScreen(view, groupFrameRect(members.map(i => i.frame)))
        return <div key={g.id} className="group-fill-box" style={{ left: rx(box), top: ry(box), width: rw(box), height: rh(box), background: g.color, opacity: groupFill(g), borderRadius: 14 * view.scale }} />
      })}
      {(board.links?.length || pull) && <svg className="mood-branches" width={size[0]} height={size[1]}>
        {(board.links ?? []).map(l => {
          const a = shownById.get(l.parent), b = shownById.get(l.child)
          if (!a || !b) return null
          const d = branchPath(toScreen(view, a.frame), toScreen(view, b.frame), view.scale)
          const thick = branchWidth(depthOf(board, l.child)) * lineScale
          return <g key={`${l.parent}-${l.child}`}>
            {chosenLink === l.child && <path d={d} className="chosen" stroke="var(--accent)" strokeWidth={thick + 7} fill="none" strokeLinecap="round" />}
            <path d={d} stroke={branchColor(board, l.child) ?? 'var(--text3)'} strokeWidth={thick} fill="none" strokeLinecap="round" />
            {!drawing && <path d={d} data-link={l.child} className="hit" stroke="transparent" strokeWidth={12} fill="none" strokeLinecap="round" />}
          </g>
        })}
        {pull && shownById.get(pull.from) && (() => {
          const from = toScreen(view, shownById.get(pull.from)!.frame)
          const to = dropTarget && shownById.get(dropTarget) ? toScreen(view, shownById.get(dropTarget)!.frame) : rect(pull.to[0], pull.to[1], 0, 0)
          return <path className="pulling" d={branchPath(from, to, view.scale)} stroke="var(--accent)" strokeWidth={2.5 * lineScale} fill="none" strokeLinecap="round" />
        })()}
      </svg>}
      <div className="mood-world" style={{ transform: `translate(${view.offset[0]}px, ${view.offset[1]}px) scale(${view.scale})`, '--zoom': view.scale } as React.CSSProperties}>
        {visible.map(raw => {
          const item = shown(raw)
          const moving = over.has(item.id) && lifted
          const central = mind && parentOf(board, item.id) === undefined
          const node = mind ? { color: branchColor(board, item.id), central } : undefined
          const classes = ['mood-item', node ? 'node' : '', node && 'text' in item.content ? 'text-node' : '', central ? 'central' : '',
            dropTarget === item.id ? 'drop-target' : '', moving ? 'lifted' : '', moving && layeredDrag ? 'layered' : '', moving && toNote ? 'to-note' : '',
            layerNudge?.ids.has(item.id) ? `layer-${layerNudge.up ? 'up' : 'down'}-${layerNudge.n % 2}` : ''].filter(Boolean).join(' ')
          const style: React.CSSProperties & Record<string, string | number | undefined> = {
            left: rx(item.frame), top: ry(item.frame), width: rw(item.frame), height: rh(item.frame), transform: item.rotation ? `rotate(${item.rotation}deg)` : undefined,
            '--node': node ? node.color ?? 'var(--text)' : undefined,
            '--node-radius': node ? `${nodeShape(item.frame).radius}px` : undefined,
          }
          return (
            <div key={item.id} className={classes} data-item={item.id} style={style}>
              {node && 'text' in item.content && <i className="node-bg" />}
              {mind && !drawing && !(editing?.kind === 'text' && editing.id === item.id) && <i className="edge" data-edge={item.id} title={tr('Drag from the edge to link to another element')} />}
              <Content item={item} scale={view.scale} editing={editing?.kind === 'text' && editing.id === item.id} onDone={finishEditing}
                onPick={(a, b) => { picked.current = { id: item.id, a, b } }}
                onLinkMenu={(a, b, x, y) => showLinkMenu(item.id, a, b, x, y)}
                onPasteLink={(a, b, url) => linkWords(item.id, a, b, url)}
                node={!!node} onTab={node ? () => addMindChild(item.id) : undefined}
                onText={text => mutate(m => {
                  const i = m.items.find(x => x.id === item.id)
                  if (!i || !('text' in i.content)) return
                  i.content = { text: { _0: text, _1: i.content.text._1 } }
                  if (isMindMap(m)) resizeNode(m, i.id, nodeWidth(text, textSizeOf(i)))
                  i.frame = rect(rx(i.frame), ry(i.frame), rw(i.frame), measureItem(i))
                }, `text-${item.id}`)} />
            </div>
          )
        })}
      </div>

      <div className="mood-over">
        {arriving.map(p => {
          const r = toScreen(view, p.frame)
          return <PendingTile key={p.id} stage={p.stage} style={{ left: rx(r), top: ry(r), width: rw(r), height: rh(r) }} />
        })}
        {guides.v !== undefined && <i className="guide v" style={{ left: guides.v * view.scale + view.offset[0] }} />}
        {guides.h !== undefined && <i className="guide h" style={{ top: guides.h * view.scale + view.offset[1] }} />}
        {selected.map(item => {
          const r = toScreen(view, item.frame)
          return (
            <div key={item.id} className="outline picked" style={{ left: rx(r), top: ry(r), width: rw(r), height: rh(r), transform: `rotate(${itemRotation(item)}deg)` }}>
              {item.id === single?.id && <>
                {corners.map(c => <b key={c} className={`handle ${c}`} data-handle={c} title={resizeHint(item)} />)}
                <b className="handle rotate" data-handle="rotate" title={tr('Drag to rotate')} />
              </>}
            </div>
          )
        })}
        {items.map(raw => {
          const isEditing = editing?.kind === 'note' && editing.id === raw.id
          if (!isEditing && (!raw.note || view.scale < 0.35)) return null
          const item = shown(raw), r = toScreen(view, item.frame)
          return (
            <div key={item.id} className="item-note" style={{ left: rx(r), top: ry(r) + rh(r) + 6, width: Math.max(rw(r), 140) }}>
              {isEditing
                ? <input autoFocus placeholder={tr('Note')} defaultValue={item.note} onBlur={e => { const v = e.target.value; setEditing(undefined); mutate(m => updateItem(m, item.id, i => { i.note = v })) }}
                    onKeyDown={e => { if (e.key === 'Enter' || e.key === 'Escape') e.currentTarget.blur() }} />
                : item.note}
            </div>
          )
        })}
        {(board.groupStyles ?? []).map(g => {
          const members = visible.filter(i => i.groupID === g.id).map(shown)
          if (!members.length) return null
          const box = toScreen(view, groupFrameRect(members.map(i => i.frame)))
          const picked = members.every(i => sel.has(i.id))
          return (
            <div key={g.id} className={`group-frame ${picked ? 'picked' : ''}`} style={{ left: rx(box), top: ry(box), width: rw(box), height: rh(box), '--group': g.color, borderRadius: 14 * view.scale } as React.CSSProperties}>
              <span className="group-name" data-group={g.id} title={tr("Click for the group's settings. Drag to move it. Double-click to rename it.")}>
                {groupEditing === g.id
                  ? <input ref={el => { if (el && !el.dataset.ready) { el.dataset.ready = '1'; el.focus(); el.select() } }} placeholder={tr('Group name')} defaultValue={g.name} onPointerDown={e => e.stopPropagation()}
                      onChange={e => { const v = e.target.value; mutate(m => updateGroupStyle(m, g.id, x => { x.name = v }), `group-${g.id}`) }}
                      onBlur={() => { setGroupEditing(undefined); endCoalescing() }} onKeyDown={e => { if (e.key === 'Enter' || e.key === 'Escape') e.currentTarget.blur() }} />
                  : g.name || ' '}
              </span>
            </div>
          )
        })}
        {[...ghosts].map(([id, r]) => {
          const look = nodeShape(toScreen(view, r), view.scale)
          return <div key={id} className="land-ghost" style={{ left: rx(look.rect), top: ry(look.rect), width: rw(look.rect), height: rh(look.rect), borderRadius: look.radius }} />
        })}
        {mind && !drawing && visible.map(item => {
          if (parentOf(board, item.id) === undefined || !hasChildren(board, item.id)) return null
          const r = toScreen(view, shown(item).frame), side = sideOf(board, item.id)
          const folded = board.collapsed?.includes(item.id)
          const count = descendants(board, new Set([item.id])).size
          return (
            <button key={item.id} className="fold no-drag" data-fold title={folded ? tr('Show this branch') : tr('Fold this branch')}
              style={{ left: side > 0 ? rx(r) + rw(r) + 6 * view.scale + 10 : rx(r) - 6 * view.scale - 10, top: ry(r) + rh(r) / 2, background: branchColor(board, item.id) ?? 'var(--text3)' }}
              onPointerDown={e => e.stopPropagation()} onClick={() => { glide(); mutate(m => { toggleCollapsed(m, item.id); layoutMindMap(m) }) }}>
              {folded ? count : '−'}
            </button>
          )
        })}
        {handleFor && (() => {
          const r = toScreen(view, handleFor.frame)
          const side = parentOf(board, handleFor.id) === undefined ? 1 : sideOf(board, handleFor.id)
          const offset = hasChildren(board, handleFor.id) && parentOf(board, handleFor.id) !== undefined ? 34 : 18
          return (
            <button className="branch-handle no-drag" data-branch title={tr('Click to add a branch, or drag onto an idea to hang it here')}
              style={{ left: side > 0 ? rx(r) + rw(r) + 6 * view.scale + offset : rx(r) - 6 * view.scale - offset, top: ry(r) + rh(r) / 2 }}
              onPointerDown={e => {
                e.stopPropagation(); e.preventDefault()
                finishEditing()
                try { root.current!.setPointerCapture(e.pointerId) } catch { /* not an active pointer */ }
                gesture.current = { kind: 'branch', from: handleFor.id, start: local(e), moved: false }
              }}><Icon name="plus" size={10} /></button>
          )
        })()}
        {marquee && <div className="marquee" style={{ left: rx(marquee), top: ry(marquee), width: rw(marquee), height: rh(marquee) }} />}
        <LiveStroke stroke={live} view={view} size={size} />
      </div>

      {!items.length && !drawing && mind && (
        <div className="empty-hint">{tr('Double-click to add an idea')}<small>{tr('Tab adds a branch, Enter a sibling. Pull a string from the edge of an idea to link it to another.')}</small></div>
      )}
      {!items.length && !drawing && !mind && (
        <div className="empty-hint">{typography ? tr('Add fonts to compare them') : tr('Drop images or videos anywhere')}
          <small>{typography ? tr('Use a folder, font files, or the fonts installed on this PC.') : tr('Double-click to write. Scroll to pan, pinch to zoom.')}</small></div>
      )}
      {dropping && <div className="drop-ring" />}

      {!drawing && typography && <TypographyBar project={project} section={section} board={board} mutate={mutate} fit={() => setFitWhenReady(true)} />}
      {!drawing && !marquee && !over.size && !pull && selectionBar()}

      {drawing ? <DrawBar className="floating" done={() => setDrawing(false)} /> : (
        <FloatingBar>
          <IconButton name="photoPlus" title={tr('Add images or videos')} onClick={() => void addMedia()} />
          <IconButton name="aa" title={tr('Add text')} onClick={() => addText(centre())} />
          <IconButton name="scribble" title={tr('Sketch on the board')} onClick={() => { finishEditing(); setSel(new Set()); setDrawing(true) }} />
          <IconButton name="eyedropper" title={tr('Pick a colour from anywhere on screen')} onClick={() => void pickColour()} />
          {mind ? <>
            {/* Mind map mode's own tools, with the rest. */}
            <IconButton name="branch" title={tr('Add a branch (Tab)')} onClick={() => addFromBar(false)} />
            <IconButton name="sibling" title={tr('Add a sibling (Enter)')} onClick={() => addFromBar(true)} />
            <button className={`icon-btn mind-toggle ${spacing ? 'sel' : ''}`} aria-pressed={spacing}
              title={spacing ? tr('Auto spacing on: new ideas find a free spot and ideas never sit on top of each other') : tr('Auto spacing off')}
              onClick={() => { glide(); mutate(m => { if (spacing) m.autoLayout = false; else { delete m.autoLayout; layoutMindMap(m) } }) }}><Icon name="spacing" size={15} /></button>
            <IconButton name="wand" title={tr('Tidy every branch')} onClick={() => { glide(); mutate(m => layoutMindMap(m, true)) }} />
            <IconButton name={folds ? 'expand' : 'shrink'} title={folds ? tr('Unfold every branch') : tr('Fold every branch')}
              onClick={() => { glide(); mutate(m => { setAllCollapsed(m, !folds); layoutMindMap(m) }) }} />
            <BarSep />
          </> : <IconButton name="tidy" title={tr('Tidy up (selection, or everything)')} disabled={tidied.length < 2} onClick={() => mutate(m => autoArrange(m, new Set(tidied)))} />}
          {!typography && <button className={`icon-btn mind-toggle ${mind ? 'sel' : ''}`} aria-pressed={mind} onClick={toggleMindMapMode}
            title={mind ? tr('Mind map mode on: ideas as bubbles, with branch tools') : tr('Mind map mode: ideas as bubbles, with branch tools')}>
            <Icon name="mindmap" size={16} /></button>}
          <MenuButton className="icon-btn" title={tr('Export')} items={[
            { label: tr('Moodboard Image (PNG)…'), onClick: () => void exportSection(undefined, section.id) }, { label: tr('Pitch Deck…'), onClick: () => setUI({ deck: true }) },
          ]}><Icon name="share" size={16} /></MenuButton>
          <BarSep />
          <IconButton name="minus" title={tr('Zoom out')} onClick={() => zoomTo(view.scale / 1.25)} />
          <button className="percent" title={tr('Actual size')} onClick={() => zoomTo(1)}>{Math.round(view.scale * 100)}%</button>
          <IconButton name="plus" title={tr('Zoom in')} onClick={() => zoomTo(view.scale * 1.25)} />
          <IconButton name="zoomFit" title={tr('Fit everything')} onClick={fit} />
        </FloatingBar>
      )}
      {menu.element}
    </div>
  )
}

function TypographyBar({ project, section, board, mutate, fit }: {
  project: Project; section: BoardSection; board: Moodboard; mutate: (fn: (m: Moodboard) => void, coalesce?: string) => void; fit: () => void
}) {
  const specimen = board.items.flatMap(i => ('font' in i.content ? [i.content.font._0] : []))[0]
  const [sample, setSample] = useState('')
  const apply = (change: { sample?: string; points?: number }) => mutate(m => {
    for (const i of m.items) {
      if (!('font' in i.content)) continue
      const f = { ...i.content.font._0, ...change }
      i.content = { font: { _0: f } }
      i.frame = rect(rx(i.frame), ry(i.frame), rw(i.frame), specimenHeight(f, rw(i.frame)))
    }
    if (m.lineMode) arrangeLines(m)
  }, 'specimens')

  const addFolder = async () => {
    const folder = await window.studio.chooseFolder()
    if (!folder) return
    const found = await window.studio.scanFonts(folder)
    if (!found.length) return warn(tr('No font files (TTF, OTF, TTC) were found in that folder.'))
    if (found.length > 200) warn(tr('The folder has {0} fonts. The first 200 were added.', found.length))
    addFonts(project.id, section.id, found.slice(0, 200), sample)
  }
  const addFiles = async () => {
    const paths = await window.studio.chooseFiles('font')
    if (!paths.length) return
    const found = await window.studio.fontFaces(paths)
    if (!found.length) return warn(tr('Those files couldn’t be read as fonts.'))
    addFonts(project.id, section.id, found, sample)
  }
  return (
    <FloatingBar className="top">
      <IconButton name="folderPlus" title={tr('Add every font in a folder')} onClick={() => void addFolder()} />
      <IconButton name="filePlus" title={tr('Add font files')} onClick={() => void addFiles()} />
      <IconButton name="aa" title={tr('Add installed fonts')} onClick={() => setUI({ installedFonts: { sectionID: section.id } })} />
      <BarSep />
      <input className="plain" placeholder={tr('Sample text')} title={tr('Press Enter to use this text for every font')} value={sample} onChange={e => setSample(e.target.value)}
        onKeyDown={e => { if (e.key === 'Enter' && sample) apply({ sample }); if (e.key === 'Escape') e.currentTarget.blur() }} />
      <input type="range" min={12} max={160} value={specimen?.points ?? 40} title={tr('Size of the sample text')} aria-label={tr('Size of the sample text')} onChange={e => apply({ points: +e.target.value })} onPointerUp={() => endCoalescing()} />
      <button className={`lines ${board.lineMode ? 'sel' : ''}`} title={tr('Keep fonts in full-width lines, one under another')}
        onClick={() => { mutate(m => { if (m.lineMode) delete m.lineMode; else { m.lineMode = true; arrangeLines(m) } }); fit() }}>
        <Icon name="alignLeft" size={13} /> {board.lineMode ? tr('Lines on') : tr('Lines off')}
      </button>
    </FloatingBar>
  )
}

function LiveStroke({ stroke, view, size }: { stroke?: Stroke; view: Viewport; size: Size }) {
  const ref = useRef<HTMLCanvasElement>(null)
  const dpr = window.devicePixelRatio || 1
  useEffect(() => {
    const c = ref.current!, ctx = c.getContext('2d')!
    ctx.setTransform(1, 0, 0, 1, 0, 0)
    ctx.clearRect(0, 0, c.width, c.height)
    if (!stroke) return
    ctx.setTransform(dpr, 0, 0, dpr, view.offset[0] * dpr, view.offset[1] * dpr)
    paintStrokes(ctx, [stroke], view.scale, view.scale)
  }, [stroke, view, dpr])
  return <canvas ref={ref} width={Math.round(size[0] * dpr)} height={Math.round(size[1] * dpr)} style={{ width: size[0], height: size[1] }} />
}

function Content({ item, scale, editing, onText, onDone, node, onTab, onPick, onLinkMenu, onPasteLink }: {
  item: CanvasItem; scale: number; editing: boolean; onText: (t: string) => void; onDone: () => void; node?: boolean; onTab?: () => void
  onPick?: (a: number, b: number) => void; onLinkMenu?: (a: number, b: number, x: number, y: number) => void
  onPasteLink?: (a: number, b: number, url: string) => void
}) {
  // Ends editing once, whether by a key or by focus moving away.
  const ended = useRef(false)
  useEffect(() => { if (editing) ended.current = false }, [editing])
  const finish = () => { if (ended.current) return; ended.current = true; onDone() }
  const [w, h] = item.frame[1]
  const c = item.content
  if ('image' in c) {
    const crop = item.crop && rw(item.crop) > 0 && rh(item.crop) > 0 ? item.crop : undefined
    const style: React.CSSProperties | undefined = crop
      ? { position: 'absolute', width: w / rw(crop), height: h / rh(crop), left: -rx(crop) * (w / rw(crop)), top: -ry(crop) * (h / rh(crop)) }
      : undefined
    const fit: React.CSSProperties | undefined = item.stretch ? { ...style, objectFit: 'fill' } : style
    return <MediaView asset={c.image._0} w={w * scale} h={h * scale} scale={scale} style={fit} />
  }
  if ('swatch' in c) {
    const hex = c.swatch._0
    const n = parseInt(hex.slice(1), 16)
    const light = 0.299 * (n >> 16) + 0.587 * ((n >> 8) & 255) + 0.114 * (n & 255) > 153
    return <div className="swatch" style={{ background: hex, color: light ? '#000' : '#fff' }}>{11 * scale >= 5 && <span style={{ fontSize: 11, padding: 6 }}>{hex}</span>}</div>
  }
  if ('drawing' in c) return <DrawingView drawing={c.drawing._0} w={w} h={h} scale={scale} />
  if ('font' in c) return <SpecimenView specimen={c.font._0} scale={scale} />
  const text = c.text._0
  const style: React.CSSProperties = {
    fontSize: textSizeOf(item), color: item.color ?? 'var(--text)', fontFamily: textFamily(item.font),
    fontWeight: item.bold ? 700 : undefined, fontStyle: item.italic ? 'italic' : undefined, textAlign: item.align,
  }
  return editing
    ? <textarea className="text-edit" autoFocus style={style} value={text} placeholder={node ? tr('Idea') : tr('Write something')}
        onFocus={e => e.target.setSelectionRange(text.length, text.length)} onChange={e => onText(e.target.value)} onBlur={finish}
        onSelect={e => onPick?.(e.currentTarget.selectionStart, e.currentTarget.selectionEnd)}
        onContextMenu={e => {
          // With words chosen, the menu offers what they can link to.
          const t = e.currentTarget
          if (!onLinkMenu || t.selectionStart === t.selectionEnd) return
          e.preventDefault(); e.stopPropagation()
          onLinkMenu(t.selectionStart, t.selectionEnd, e.clientX, e.clientY)
        }}
        onPaste={e => {
          // A link pasted over chosen words links them.
          const t0 = e.currentTarget, copied = e.clipboardData.getData('text/plain').trim()
          if (onPasteLink && t0.selectionStart !== t0.selectionEnd && /^(https?|frames):\/\/\S+$/.test(copied)) {
            e.preventDefault(); onPasteLink(t0.selectionStart, t0.selectionEnd, copied); return
          }
          // Text copied with its look keeps it, written as Markdown; Ctrl+Shift+V brings the words only.
          const html = e.clipboardData.getData('text/html'), markdown = html ? htmlToMarkdown(html) : ''
          if (!markdown || !hasMarks(markdown)) return
          e.preventDefault()
          const t = e.currentTarget, a = t.selectionStart, b = t.selectionEnd
          onText(t.value.slice(0, a) + markdown + t.value.slice(b))
          requestAnimationFrame(() => t.setSelectionRange(a + markdown.length, a + markdown.length))
        }}
        onKeyDown={e => {
          // Return starts a new line, as in any text; Escape or Ctrl+Return ends editing, Tab starts a branch.
          if (e.key === 'Escape' || (e.key === 'Enter' && (e.ctrlKey || e.metaKey))) { e.preventDefault(); finish(); e.currentTarget.blur() }
          else if (e.key === 'Tab' && onTab) { e.preventDefault(); onTab() }
          else if ((e.ctrlKey || e.metaKey) && !e.shiftKey && !e.altKey && e.key.toLowerCase() === 'k' && onLinkMenu) {
            e.preventDefault()
            const t = e.currentTarget, r = t.getBoundingClientRect()
            onLinkMenu(t.selectionStart, t.selectionEnd, r.left, r.bottom + 4)
          }
        }} />
    : hasMarks(text)
      ? <div className="text-item" style={style} dangerouslySetInnerHTML={{ __html: boardTextHTML(text) }} />
      : <div className="text-item" style={style}>{text}</div>
}

function DrawingView({ drawing, w, h, scale }: { drawing: { size: Size; strokes: Stroke[] }; w: number; h: number; scale: number }) {
  const ref = useRef<HTMLCanvasElement>(null)
  const dpr = window.devicePixelRatio || 1
  const px = Math.max(1, Math.min(4096, Math.round(w * scale * dpr))), py = Math.max(1, Math.min(4096, Math.round(h * scale * dpr)))
  useEffect(() => {
    const ctx = ref.current!.getContext('2d')!
    ctx.clearRect(0, 0, px, py)
    paintStrokes(ctx, drawing.strokes, px / Math.max(drawing.size[0], 1), py / Math.max(drawing.size[1], 1))
  }, [drawing, px, py])
  return <canvas ref={ref} width={px} height={py} style={{ width: w, height: h, display: 'block' }} />
}

function SpecimenView({ specimen, scale }: { specimen: FontSpecimen; scale: number }) {
  const family = useFont(specimen)
  return (
    <div className="specimen">
      {/* The name stops growing past 160%, as on the Mac. */}
      <small style={{ fontSize: (11 * Math.min(scale, 1.6)) / scale }}>{`${specimen.family} ${specimen.style}`.trim()}</small>
      {/* Black on white and white on black side by side: type looks heavier light on dark. */}
      <div className="specimen-pair">
        <div className="specimen-light" style={{ fontFamily: family, fontSize: specimen.points }}>{specimen.sample}</div>
        <div className="specimen-dark" style={{ fontFamily: family, fontSize: specimen.points }}>{specimen.sample}</div>
      </div>
    </div>
  )
}

/** Something added from the browser and still arriving: a ring for the download, then what is done with it. */
function PendingTile({ stage, style }: { stage: Stage; style: React.CSSProperties }) {
  const fraction = stage.kind === 'downloading' && stage.total > 0 ? Math.min(1, stage.got / stage.total) : undefined
  const label = stage.kind === 'waiting' ? tr('Connecting…')
    : stage.kind === 'downloading' ? (stage.total > 0 ? `${sizeText(stage.got)} / ${sizeText(stage.total)}` : sizeText(stage.got))
    : stage.kind === 'storing' ? tr('Importing…')
    : sizeText(stage.size)
  return (
    <div className="mood-pending" style={style}>
      {fraction !== undefined
        ? <svg className="ring" viewBox="0 0 24 24"><circle cx="12" cy="12" r="10" className="track" /><circle cx="12" cy="12" r="10" className="done" pathLength={1} strokeDasharray={`${fraction} 1`} /></svg>
        : stage.kind === 'stored' ? <span className="ring-done">✓</span> : <span className="spinner" />}
      <span className="label">{label}</span>
    </div>
  )
}

/** What dragging a corner does, and what Shift and Alt change. */
function resizeHint(item: CanvasItem): string {
  if ('image' in item.content) return tr('Drag to resize. Hold Shift to stretch, Alt to crop.')
  if ('text' in item.content) return tr('Drag to resize. Hold Shift to change only the width.')
  return tr('Drag to resize.')
}
