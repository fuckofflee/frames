import { tr } from '../shared/i18n'
import { useContext, useEffect, useLayoutEffect, useRef, useState } from 'react'
import {
  BoardSection, FrameAspect, FrameSize, Project, Storyboard, StoryboardFrame, UUID, aspectLabel, boardInsert, boardMove, boardRemove, boardDuplicate, frameWidth, scenes,
  shotIsEmpty, shotSummary, storyboardOf,
} from '../shared/model'
import { BoardLayout, boardLayout, frameAspectValue, gridMetrics, headerHeight, layoutFrameAt, layoutInsertion, layoutSlot, noteHeight, transfer } from '../shared/board'
import { edit, endCoalescing, getState, warn } from './store'
import { copiedElements, copyElements, pasteElements } from './elementClipboard'
import { BarSep, FloatingBar, Icon, IconButton, MenuButton, divider, endTextEditing, isTyping, modalOpen, setUI, useContextMenu, useUI } from './ui'
import { Imported, chooseAndImport, importDrop, importFiles, measure } from './media'
import { MediaView } from './MediaView'
import { paintStrokes } from './strokes'
import { exportSection, exportVideo } from './exporting'
import { assetItems } from './assetActions'
import { canPeek, showPeek } from './quickLook'
import { sendItems } from './transfer'
import { BoardDragPayload, boardDrops } from './boardDrops'
import { noteDrops } from './Notes'
import { NoteLink } from '../shared/notes'
import { AreaContext } from './Areas'
import { isActiveArea } from './areaState'

const margin = 28
const capital = (s: string) => s[0].toUpperCase() + s.slice(1)

type Reorder = { id: UUID; start: number; target: number; dx: number; dy: number; away?: boolean }
type DropTarget = { insert: number } | { replace: number }

/** A plain white picture for a frame that is going to be sketched. */
async function blankFrame(aspect: number) {
  const canvas = document.createElement('canvas')
  canvas.width = aspect >= 1 ? 1600 : Math.round(1600 * aspect)
  canvas.height = aspect >= 1 ? Math.round(1600 / aspect) : 1600
  const ctx = canvas.getContext('2d')!
  ctx.fillStyle = '#F7F7F7'
  ctx.fillRect(0, 0, canvas.width, canvas.height)
  const blob = await new Promise<Blob | null>(done => canvas.toBlob(done, 'image/png'))
  const { fileName } = await window.studio.storeBytes(await blob!.arrayBuffer(), 'png')
  return measure(fileName)
}

export function StoryboardView({ project, section, board }: { project: Project; section: BoardSection; board: Storyboard }) {
  const areaID = useContext(AreaContext)
  const scroller = useRef<HTMLDivElement>(null)
  const gridRef = useRef<HTMLDivElement>(null)
  const [width, setWidth] = useState(900)
  const [selected, setPrimary] = useState<UUID>()
  // Frames picked along with `selected` by Ctrl- or Shift-clicking.
  const [extra, setExtra] = useState<ReadonlySet<UUID>>(new Set())
  const setSelected = (id?: UUID) => { setPrimary(id); setExtra(new Set()) }
  /** Every picked frame, in board order. */
  const chosen = () => new Set(board.frames.filter(f => f.id === selected || extra.has(f.id)).map(f => f.id))
  const [reorder, setReorder] = useState<Reorder>()
  const reorderRef = useRef<Reorder | undefined>(undefined)
  const [drop, setDrop] = useState<DropTarget>()
  const menu = useContextMenu()
  const reveal = useUI(s => s.reveal)

  const mutate = (fn: (b: Storyboard) => void, coalesce?: string) => edit(lib => {
    const s = lib.projects.find(p => p.id === project.id)?.sections.find(x => x.id === section.id)
    const b = s && storyboardOf(s)
    if (b) fn(b)
  }, { coalesce })
  const frameEdit = (id: UUID, fn: (f: StoryboardFrame) => void, coalesce?: string) => mutate(b => { const f = b.frames.find(x => x.id === id); if (f) fn(f) }, coalesce)

  useLayoutEffect(() => {
    const el = scroller.current!
    const measureWidth = () => setWidth(el.clientWidth)
    measureWidth()
    const ro = new ResizeObserver(measureWidth)
    ro.observe(el)
    return () => ro.disconnect()
  }, [])

  const inner = Math.max(width - margin * 2, 1)
  const grid = gridMetrics(inner, frameWidth[board.frameSize], frameAspectValue(board), board.showsNotes ? noteHeight(board) : 0)
  const layout: BoardLayout = boardLayout(grid, board)
  const total = board.frames.length

  // A search result is selected and scrolled to.
  useEffect(() => {
    const index = board.frames.findIndex(f => f.id === reveal)
    if (index < 0) return
    setSelected(reveal)
    const el = scroller.current!
    el.scrollTo({ top: layout.origins[index][1] + margin - (el.clientHeight - grid.cellHeight) / 2 })
    setUI({ reveal: undefined })
  }, [reveal, width])

  const select = (id?: UUID) => { endTextEditing(); endCoalescing(); setSelected(id) }
  const insert = (list: Imported[], at?: number) => { if (list.length) mutate(b => boardInsert(b, list.map(i => i.asset), at)) }
  const addFromPanel = async () => insert(await chooseAndImport('media'))
  const addBlank = async () => {
    const asset = await blankFrame(frameAspectValue(board))
    let id: UUID | undefined
    mutate(b => { boardInsert(b, [asset]); id = b.frames[b.frames.length - 1].id })
    setSelected(id)
    if (id) setUI({ sketch: { sectionID: section.id, frameID: id } })
  }
  const present = (id?: UUID) => {
    if (total) setUI({ present: { from: Math.max(0, board.frames.findIndex(f => f.id === id)), sectionID: section.id } })
  }
  const remove = (id: UUID) => { mutate(b => boardRemove(b, new Set([id]))); if (selected === id) setSelected(undefined) }
  const duplicate = (ids: Set<UUID>) => {
    let added: UUID[] = []
    mutate(b => { added = boardDuplicate(b, ids) })
    if (added.length) { setPrimary(added[added.length - 1]); setExtra(new Set(added.slice(0, -1))) }
  }
  const removeAll = (ids: Set<UUID>) => { mutate(b => boardRemove(b, ids)); setSelected(undefined) }
  /** Ctrl-click adds a frame to the selection or takes it out; Shift-click picks every frame from the last one. */
  const pickMore = (id: UUID, range: boolean) => {
    endTextEditing(); endCoalescing()
    const ids = board.frames.map(f => f.id)
    if (range && selected) {
      const [a, b] = [ids.indexOf(selected), ids.indexOf(id)].sort((x, y) => x - y)
      setExtra(new Set(ids.slice(a, b + 1).filter(x => x !== id)))
      setPrimary(id)
      return
    }
    const all = chosen()
    if (all.has(id)) all.delete(id); else all.add(id)
    const rest = ids.filter(x => all.has(x) && x !== id)
    const primary = all.has(id) ? id : rest[rest.length - 1]
    setPrimary(primary)
    setExtra(new Set(rest.filter(x => x !== primary)))
  }
  const replace = async (id: UUID) => {
    const [first] = await chooseAndImport('media')
    if (first) frameEdit(id, f => { f.asset = first.asset })
  }
  const setScene = (id: UUID, title?: string) => frameEdit(id, f => { if (title === undefined) delete f.scene; else f.scene = title })

  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if (isTyping(e.target) || modalOpen() || !isActiveArea(areaID)) return
      if ((e.ctrlKey || e.metaKey) && !e.shiftKey && !e.altKey && e.key.toLowerCase() === 'd' && selected) { e.preventDefault(); duplicate(chosen()); return }
      if (e.ctrlKey || e.metaKey) return
      const index = board.frames.findIndex(f => f.id === selected)
      if ((e.key === 'Delete' || e.key === 'Backspace') && selected) removeAll(chosen())
      else if (e.key === 'Escape') setSelected(undefined)
      else if (e.key === ' ' && total) present(selected)
      else if ((e.key === 'ArrowLeft' || e.key === 'ArrowRight') && index >= 0) setSelected(board.frames[Math.min(Math.max(index + (e.key === 'ArrowRight' ? 1 : -1), 0), total - 1)].id)
      else return
      e.preventDefault()
    }
    const paste = async (e: ClipboardEvent) => {
      if (isTyping(e.target) || modalOpen() || !isActiveArea(areaID)) return
      const index = board.frames.findIndex(f => f.id === selected)
      // Frames or pictures copied from a board go in after the selected frame, or at the end.
      const copied = copiedElements(e)
      if (copied) {
        e.preventDefault()
        const added = pasteElements(copied, project.id, section.id, { index: index >= 0 ? index + 1 : board.frames.length })
        if (added.length) setSelected(added[0])
        else warn(tr('Text and colour chips can only go on moodboards, so they stayed here.'))
        return
      }
      const files = [...(e.clipboardData?.files ?? [])]
      if (!files.length) return
      e.preventDefault()
      insert(await importFiles(files), index >= 0 ? index + 1 : undefined)
    }
    // Ctrl+C and Ctrl+X: the selected frames, to paste on any board.
    const copy = (cut: boolean) => (e: ClipboardEvent) => {
      if (isTyping(e.target) || modalOpen() || !isActiveArea(areaID) || !selected) return
      const current = getState().lib.projects.find(p => p.id === project.id)?.sections.find(x => x.id === section.id)
      const ids = chosen()
      if (!current || !copyElements(e, current, ids)) return
      if (cut) removeAll(ids)
    }
    const onCopy = copy(false), onCut = copy(true)
    addEventListener('keydown', key); addEventListener('paste', paste); addEventListener('copy', onCopy); addEventListener('cut', onCut)
    return () => { removeEventListener('keydown', key); removeEventListener('paste', paste); removeEventListener('copy', onCopy); removeEventListener('cut', onCut) }
  })

  const gridPoint = (e: { clientX: number; clientY: number }): [number, number] => {
    const r = gridRef.current!.getBoundingClientRect()
    return [e.clientX - r.left, e.clientY - r.top]
  }

  // Dropping files: between frames to insert, or on a frame with Alt to replace it.
  const resolve = (e: React.DragEvent): DropTarget => {
    const p = gridPoint(e)
    const over = e.altKey ? layoutFrameAt(layout, p) : undefined
    return over !== undefined ? { replace: over } : { insert: layoutInsertion(layout, p) }
  }
  const onDrop = async (e: React.DragEvent) => {
    e.preventDefault()
    const target = resolve(e)
    setDrop(undefined)
    // Taken now: the order may change while files are loading.
    const replaced = 'replace' in target ? board.frames[target.replace]?.id : undefined
    const list = await importDrop(e.dataTransfer)
    if (!list.length) return
    if (replaced) frameEdit(replaced, f => { f.asset = list[0].asset })
    else if ('insert' in target) insert(list, target.insert)
  }

  const address = { project: project.id, section: section.id }
  const payload = (id: UUID): BoardDragPayload => ({ from: address, ids: [id], hasMedia: true })
  /** What a note links to when a frame is dropped on it, and the words to write. */
  const noteLink = (id: UUID) => {
    const i = board.frames.findIndex(f => f.id === id)
    const words = board.frames[i]?.note.split('\n')[0].slice(0, 60)
    return { link: { kind: 'element', section: section.id, element: id } as NoteLink, title: words || tr('Frame {0}', i + 1) }
  }
  // Frames dragged from a board in another area land here, copied, where the mark shows.
  const liveLayout = useRef(layout)
  liveLayout.current = layout
  useEffect(() => boardDrops.register({
    el: scroller.current!, section: section.id, accepts: p => p.hasMedia,
    hover: (x, y) => setDrop(x === undefined ? undefined : { insert: layoutInsertion(liveLayout.current, gridPoint({ clientX: x, clientY: y! })) }),
    drop: (p, x, y) => {
      const index = layoutInsertion(liveLayout.current, gridPoint({ clientX: x, clientY: y }))
      setDrop(undefined)
      edit(l => { transfer(l, new Set(p.ids), p.from, { project: project.id, section: section.id }, false, { index }) })
    },
  }), [project.id, section.id])

  // Dragging a frame reorders it; the others make room as it moves. Out over a note or another board, it is linked or copied there.
  const startReorder = (e: React.PointerEvent, id: UUID, index: number) => {
    if (e.button !== 0 || (e.target as HTMLElement).closest('button')) return
    const x = e.clientX, y = e.clientY
    let last: [number, number] = [x, y]
    let away = false
    const move = (m: PointerEvent) => {
      const dx = m.clientX - x, dy = m.clientY - y
      if (!reorderRef.current && Math.hypot(dx, dy) < 5) return
      if (!reorderRef.current) select(id)
      last = [m.clientX, m.clientY]
      const toNote = noteDrops.hover(m.clientX, m.clientY, noteLink(id))
      if (toNote) boardDrops.end()
      away = toNote || boardDrops.hover(m.clientX, m.clientY, payload(id))
      reorderRef.current = { id, start: index, target: away ? index : layoutSlot(layout, gridPoint(m)), dx, dy, away }
      setReorder(reorderRef.current)
    }
    const up = () => {
      removeEventListener('pointermove', move); removeEventListener('pointerup', up); removeEventListener('pointercancel', up)
      const done = reorderRef.current
      reorderRef.current = undefined
      setReorder(undefined)
      if (done && away) {
        const { link, title } = noteLink(id)
        const asset = board.frames.find(f => f.id === id)?.asset
        if (!noteDrops.drop(last[0], last[1], link, title, asset)) boardDrops.drop(payload(id), last[0], last[1])
        boardDrops.end()
        return
      }
      noteDrops.end(); boardDrops.end()
      if (done) mutate(b => boardMove(b, done.id, done.target))
      else if (e.ctrlKey || e.metaKey || e.shiftKey) pickMore(id, e.shiftKey)
      else select(id)
    }
    addEventListener('pointermove', move); addEventListener('pointerup', up); addEventListener('pointercancel', up)
  }
  /** Where a frame appears while another one is being dragged over it. */
  const displaySlot = (index: number) => {
    if (!reorder) return index
    if (index === reorder.start) return reorder.target
    const slot = index > reorder.start ? index - 1 : index
    return slot >= reorder.target ? slot + 1 : slot
  }

  const context = (e: React.MouseEvent, frame: StoryboardFrame) => menu.open(e, [
    { label: tr('Replace…'), onClick: () => void replace(frame.id) },
    { label: frame.showsWholeImage ? tr('Fill Frame') : tr('Show Whole Image'), onClick: () => frameEdit(frame.id, f => { f.showsWholeImage = !f.showsWholeImage }) },
    { label: tr('Sketch & Annotate…'), onClick: () => setUI({ sketch: { sectionID: section.id, frameID: frame.id } }) },
    { label: tr('Shot Details…'), onClick: () => setUI({ shot: { sectionID: section.id, frameID: frame.id } }) },
    frame.scene === undefined
      ? { label: tr('Start a Scene Here'), onClick: () => setScene(frame.id, 'New scene') }
      : { label: tr('Remove Scene Heading'), onClick: () => setScene(frame.id) },
    { label: tr('Present from Here'), onClick: () => present(frame.id) },
    // Every frame, from this one: the arrow keys step through the storyboard.
    ...(canPeek() ? [{ label: tr('Quick Look'), onClick: () => showPeek(getState().lib, board.frames.map(f => f.asset), board.frames.findIndex(f => f.id === frame.id)) }] : []),
    { label: tr('Duplicate'), onClick: () => duplicate(new Set([frame.id])) },
    { label: tr('Colour Palette…'), onClick: () => setUI({ palette: { asset: frame.asset, sectionID: section.id } }) },
    { label: tr('Details & Tags…'), onClick: () => setUI({ info: frame.asset }) },
    divider,
    ...assetItems(frame.asset),
    divider,
    ...sendItems({ project: project.id, section: section.id }, new Set([frame.id])),
    divider,
    { label: tr('Remove Frame'), danger: true, onClick: () => remove(frame.id) },
  ])

  /** The menu for several picked frames. */
  const contextMany = (e: React.MouseEvent, ids: Set<UUID>) => menu.open(e, [
    { label: tr('Duplicate'), onClick: () => duplicate(ids) },
    ...sendItems({ project: project.id, section: section.id }, ids),
    divider,
    { label: tr('Remove {0} Frames', String(ids.size)), danger: true, onClick: () => removeAll(ids) },
  ])

  const chooseSoundtrack = async () => {
    const [path] = await window.studio.chooseFiles('audio')
    if (!path) return
    const stored = await window.studio.storeFile(path)
    const title = (stored.original || path).split(/[\\/]/).pop()!.replace(/\.[^.]+$/, '')
    mutate(b => { b.soundtrack = { fileName: stored.fileName, title } })
  }

  const insertion = drop && 'insert' in drop && total ? drop.insert : undefined
  let mark: { left: number; top: number } | undefined
  if (insertion !== undefined) {
    // When the next frame starts a new row, mark the right edge of the previous one.
    const rowEnd = insertion > 0 && layout.origins[insertion][1] !== layout.origins[insertion - 1][1]
    const [x, y] = layout.origins[rowEnd ? insertion - 1 : insertion]
    mark = { left: (rowEnd ? x + grid.cellWidth + grid.spacing / 2 : x - grid.spacing / 2) - 1.5, top: y }
  }
  const sceneList = scenes(board).filter(s => s.title !== undefined)
  const addAt = layout.origins[total]

  return (
    <div className="storyboard">
      <div ref={scroller} className="sb-scroll" onDragOver={e => { e.preventDefault(); setDrop(resolve(e)) }}
        onDragLeave={e => { if (!e.currentTarget.contains(e.relatedTarget as Node)) setDrop(undefined) }} onDrop={onDrop}
        onPointerDown={e => { if (e.button === 0 && !(e.target as HTMLElement).closest('.cell, .scene-head, .add-tile, .menu')) select(undefined) }}>
        <div ref={gridRef} className={`sb-grid ${reorder ? 'reordering' : ''}`} style={{ margin, height: layout.contentHeight + 48 }}>
          {board.frames.map((frame, index) => {
            const dragged = reorder?.id === frame.id
            const slot = displaySlot(index)
            const [x, y] = layout.origins[dragged ? reorder.start : slot]
            return (
              <Cell key={frame.id} frame={frame} number={slot + 1} grid={grid} showsNotes={board.showsNotes}
                picked={selected === frame.id || extra.has(frame.id)} replacing={!!drop && 'replace' in drop && drop.replace === index} dragged={dragged}
                transform={dragged ? `translate(${x + reorder.dx}px, ${y + reorder.dy}px) scale(${reorder.away ? 0.9 : 1.03})` : `translate(${x}px, ${y}px)`}
                onPointerDown={e => startReorder(e, frame.id, index)} onContext={e => {
                  const many = chosen()
                  if (many.size > 1 && many.has(frame.id)) contextMany(e, many)
                  else { select(frame.id); context(e, frame) }
                }}
                onNote={note => frameEdit(frame.id, f => { f.note = note }, `note-${frame.id}`)}
                onShot={() => setUI({ shot: { sectionID: section.id, frameID: frame.id } })}
                onSketch={() => { select(frame.id); setUI({ sketch: { sectionID: section.id, frameID: frame.id } }) }}
                onRemove={() => remove(frame.id)} />
            )
          })}
          {sceneList.map(scene => {
            const id = board.frames[scene.from].id
            const count = scene.to - scene.from
            return (
              <div key={id} className="scene-head" style={{ top: layout.headers.get(scene.from) ?? 0, width: inner, height: headerHeight - 10 }}>
                <input placeholder={tr('Scene name')} aria-label={tr('Scene name')} value={scene.title} onChange={e => { const name = e.target.value; frameEdit(id, f => { f.scene = name }, `scene-${id}`) }}
                  onKeyDown={e => { if (e.key === 'Enter' || e.key === 'Escape') e.currentTarget.blur() }} />
                <span>{tr(count === 1 ? '{0} shot' : '{0} shots', count)} · {+scene.duration.toFixed(2)}s</span>
                <hr />
                <button title={tr('Remove this scene heading')} aria-label={tr('Remove this scene heading')} onClick={() => setScene(id)}><Icon name="x" size={9} /></button>
              </div>
            )
          })}
          <button className="add-tile" title={tr('Add images or videos')} aria-label={tr('Add images or videos')} style={{ left: addAt[0], top: addAt[1], width: grid.cellWidth, height: grid.imageHeight }} onClick={() => void addFromPanel()}>
            <Icon name="plus" size={18} />
          </button>
          {mark && <i className="insert-mark" style={{ ...mark, height: grid.imageHeight }} />}
        </div>
      </div>
      {!total && <div className="empty-hint">{tr('Drop images or videos to begin your storyboard')}<small>{tr('Or add a blank frame below and sketch it.')}</small></div>}

      <FloatingBar>
        <IconButton name="photoPlus" title={tr('Add images or videos')} onClick={() => void addFromPanel()} />
        <IconButton name="plusRect" title={tr('Add a blank frame to sketch')} onClick={() => void addBlank()} />
        <IconButton name="playRect" title={tr('Present and play animatic (Space)')} disabled={!total} onClick={() => present(selected)} />
        <MenuButton className="icon-btn" title={tr('Animatic soundtrack')} items={board.soundtrack
          ? [{ label: board.soundtrack.title, disabled: true }, { label: tr('Remove Soundtrack'), onClick: () => mutate(b => { delete b.soundtrack }) }, { label: tr('Replace Soundtrack…'), onClick: () => void chooseSoundtrack() }]
          : [{ label: tr('Add Soundtrack…'), onClick: () => void chooseSoundtrack() }]}><Icon name={board.soundtrack ? 'musicList' : 'music'} /></MenuButton>
        <MenuButton className="icon-btn" title={tr('Export')} items={[
          { label: tr('Storyboard PDF…'), onClick: () => void exportSection(undefined, section.id) },
          { label: tr('Animatic Video (MP4)…'), onClick: () => void exportVideo() },
          { label: tr('Shot List (CSV)…'), onClick: () => void exportSection('csv', section.id) },
          { label: tr('Pitch Deck…'), onClick: () => setUI({ deck: true }) },
        ]}><Icon name="share" /></MenuButton>
        <BarSep />
        <MenuButton title={tr('Aspect ratio of every frame')} items={(Object.keys(aspectLabel) as FrameAspect[]).map(a => ({ label: aspectLabel[a], checked: board.aspect === a, onClick: () => mutate(b => { b.aspect = a }) }))}>{aspectLabel[board.aspect]}</MenuButton>
        <MenuButton className="icon-btn" title={tr('Frame size')} items={(Object.keys(frameWidth) as FrameSize[]).map(k => ({ label: tr(capital(k)), checked: board.frameSize === k, onClick: () => mutate(b => { b.frameSize = k }) }))}><Icon name="grid" /></MenuButton>
        <IconButton name="notes" title={board.showsNotes ? tr('Hide descriptions') : tr('Show descriptions')} className={board.showsNotes ? 'on' : ''} onClick={() => mutate(b => { b.showsNotes = !b.showsNotes })} />
      </FloatingBar>
      {menu.element}
    </div>
  )
}

function Cell({ frame, number, grid, showsNotes, picked, replacing, dragged, transform, onPointerDown, onContext, onNote, onShot, onSketch, onRemove }: {
  frame: StoryboardFrame; number: number; grid: ReturnType<typeof gridMetrics>; showsNotes: boolean; picked: boolean; replacing: boolean; dragged: boolean; transform: string
  onPointerDown: (e: React.PointerEvent) => void; onContext: (e: React.MouseEvent) => void; onNote: (n: string) => void; onShot: () => void; onSketch: () => void; onRemove: () => void
}) {
  const canvas = useRef<HTMLCanvasElement>(null)
  const dpr = window.devicePixelRatio || 1
  useEffect(() => {
    const c = canvas.current
    if (!c) return
    const ctx = c.getContext('2d')!
    ctx.clearRect(0, 0, c.width, c.height)
    paintStrokes(ctx, frame.strokes ?? [], c.width, c.height)
  }, [frame.strokes, grid.cellWidth, grid.imageHeight, dpr])
  const summary = frame.shot && !shotIsEmpty(frame.shot) ? shotSummary(frame.shot) : ''
  const label = String(number).padStart(2, '0')
  return (
    <div className={`cell ${picked ? 'picked' : ''} ${replacing ? 'replacing' : ''} ${dragged ? 'dragged' : ''}`} style={{ width: grid.cellWidth, transform }}>
      <div className="frame-image" role="img" aria-label={tr('Frame {0}', number)} style={{ height: grid.imageHeight }} onPointerDown={onPointerDown} onContextMenu={onContext}>
        <MediaView asset={frame.asset} w={grid.cellWidth} h={grid.imageHeight} style={{ objectFit: frame.showsWholeImage ? 'contain' : 'cover' }} />
        {!!frame.strokes?.length && <canvas ref={canvas} width={Math.round(grid.cellWidth * dpr)} height={Math.round(grid.imageHeight * dpr)} />}
        <div className="cell-tools">
          <button className="round" title={tr('Shot details')} aria-label={tr('Shot details')} onClick={onShot}><Icon name="camera" size={11} /></button>
          <button className="round" title={tr('Sketch and annotate')} aria-label={tr('Sketch and annotate')} onClick={onSketch}><Icon name="pen" size={11} /></button>
          <button className="round last" title={tr('Remove frame')} aria-label={tr('Remove frame')} onClick={onRemove}><Icon name="x" size={9} /></button>
        </div>
      </div>
      {showsNotes && (
        <div className="frame-note" style={{ height: grid.cellHeight - grid.imageHeight }}>
          <span className="frame-number">{label}</span>
          <div className="body">
            {summary && <button className="shot-summary ellipsis" onClick={onShot}>{summary}</button>}
            <textarea placeholder={tr('Add description')} aria-label={tr('Description of frame {0}', number)} value={frame.note} rows={1} onChange={e => onNote(e.target.value)}
              onKeyDown={e => { if (e.key === 'Escape' || (e.key === 'Enter' && !e.shiftKey)) { e.preventDefault(); e.currentTarget.blur() } }} onBlur={() => endCoalescing()} />
          </div>
        </div>
      )}
    </div>
  )
}
