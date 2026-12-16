import { tr } from '../shared/i18n'
import { useEffect, useRef, useState } from 'react'
import {
  AssetInfo, AssetRef, BoardSection, Library, Project, ShotDetails, Storyboard, StoryboardFrame, Stroke, UUID, aspectRatio, aspectValue, infoFor, moodboardOf, parseTags,
  projectAddToPalette, scenes, setInfo, shotIsEmpty, shotSummary, storyboardOf, timelineIndex, timelineStart, timelineTotal, uuid,
} from '../shared/model'
import { Corner, addSwatches, corners, maxY, midX, rect, rh, rw, rx, ry, strokeTouches } from '../shared/board'
import { announce, edit, endCoalescing, redo, undo, useApp } from './store'
import { FloatingBar, Icon, IconButton, MenuButton, Sheet, copyText, setUI } from './ui'
import { assetUrl, firstPicture } from './media'
import { MediaView } from './MediaView'
import { DrawBar, eraserRadius, getTools, useTools } from './DrawBar'
import { paintStrokes } from './strokes'
import { dominantColours } from './colours'

function find(lib: Library, sectionID: UUID): { project: Project; section: BoardSection } | undefined {
  for (const project of lib.projects) { const section = project.sections.find(s => s.id === sectionID); if (section) return { project, section } }
  return undefined
}
function boardOf(lib: Library, sectionID: UUID): Storyboard | undefined {
  const found = find(lib, sectionID)
  return found && storyboardOf(found.section)
}
const frameOf = (lib: Library, sectionID: UUID, frameID: UUID) => boardOf(lib, sectionID)?.frames.find(x => x.id === frameID)
function editFrame(sectionID: UUID, frameID: UUID, change: (f: StoryboardFrame) => void, coalesce?: string) {
  edit(lib => { const f = frameOf(lib, sectionID, frameID); if (f) change(f) }, { coalesce })
}

const done = (onClick: () => void) => <button className="btn primary" onClick={onClick}>{tr('Done')}</button>

// MARK: Details and tags

export function InfoSheet({ asset }: { asset: AssetRef }) {
  const info = infoFor(useApp(s => s.lib), asset)
  const [tags, setTags] = useState((info.tags ?? []).join(', '))
  const close = () => { endCoalescing(); setUI({ info: undefined }) }
  const change = (patch: AssetInfo) => edit(l => {
    const next = { ...infoFor(l, asset), ...patch }
    for (const k of Object.keys(next) as (keyof AssetInfo)[]) if (!next[k]?.length) delete next[k]
    setInfo(l, asset.fileName, next)
  }, { coalesce: `info-${asset.fileName}` })
  const field = (key: 'title' | 'author' | 'source', placeholder: string) =>
    <input placeholder={placeholder} aria-label={placeholder} value={info[key] ?? ''} onChange={e => change({ [key]: e.target.value })} />
  return (
    <Sheet title={tr('Details & Tags')} onClose={close} width={400}>
      <div className="column">
        {field('title', 'Title')}{field('author', 'Author')}{field('source', 'Source')}
        <input placeholder={tr('Tags, separated by commas')} aria-label={tr('Tags, separated by commas')} value={tags} onChange={e => { setTags(e.target.value); change({ tags: parseTags(e.target.value) }) }} />
        {/^https?:\/\//.test(info.source ?? '') && <button className="link" onClick={() => void window.studio.openExternal(info.source!)}>{tr('Open source page')}</button>}
      </div>
      <div className="sheet-footer"><span className="caption grow">{asset.pixelWidth} × {asset.pixelHeight}</span>{done(close)}</div>
    </Sheet>
  )
}

// MARK: Shot details

const shotFields: { key: 'size' | 'lens' | 'movement'; label: string; presets: string[] }[] = [
  { key: 'size', label: tr('Shot size'), presets: ['Extreme wide', 'Wide', 'Full', 'Medium wide', 'Medium', 'Medium close-up', 'Close-up', 'Extreme close-up', 'Insert'] },
  { key: 'lens', label: tr('Lens'), presets: ['18mm', '24mm', '35mm', '50mm', '85mm', '135mm'] },
  { key: 'movement', label: tr('Movement'), presets: ['Static', 'Pan', 'Tilt', 'Dolly in', 'Dolly out', 'Tracking', 'Handheld', 'Crane', 'Zoom'] },
]

export function ShotSheet({ sectionID, frameID }: { sectionID: UUID; frameID: UUID }) {
  const frame = useApp(s => frameOf(s.lib, sectionID, frameID))
  const [seconds, setSeconds] = useState(frame?.shot?.duration?.toString() ?? '')
  const close = () => { endCoalescing(); setUI({ shot: undefined }) }
  const change = (patch: Partial<ShotDetails>) => editFrame(sectionID, frameID, f => {
    const shot: ShotDetails = { size: '', lens: '', movement: '', ...f.shot, ...patch }
    if (shot.duration === undefined) delete shot.duration
    if (shotIsEmpty(shot)) delete f.shot; else f.shot = shot
  }, `shot-${frameID}`)
  return (
    <Sheet title={tr('Shot Details')} onClose={close} width={400} footer={done(close)}>
      <div className="form">
        {shotFields.map(({ key, label, presets }) => [
          <label key={`${key}-label`} htmlFor={`shot-${key}`}>{label}</label>,
          <div key={key} className="row">
            <input id={`shot-${key}`} className="grow" value={frame?.shot?.[key] ?? ''} onChange={e => change({ [key]: e.target.value })} />
            <MenuButton className="icon-btn" title={tr('{0} suggestions', label)} items={presets.map(p => ({ label: p, onClick: () => change({ [key]: p }) }))}><Icon name="down" size={11} /></MenuButton>
          </div>,
        ])}
        <label htmlFor="shot-seconds">{tr('Seconds on screen')}</label>
        <input id="shot-seconds" inputMode="decimal" placeholder="3" value={seconds} onChange={e => {
          setSeconds(e.target.value)
          const n = parseFloat(e.target.value.replace(',', '.'))
          change({ duration: Number.isFinite(n) && n > 0 ? n : undefined })
        }} />
      </div>
    </Sheet>
  )
}

// MARK: Colours from a picture

export function PaletteSheet({ asset, sectionID, itemID }: { asset: AssetRef; sectionID: UUID; itemID?: UUID }) {
  const [colours, setColours] = useState<string[]>()
  const [copied, setCopied] = useState<string>()
  const close = () => setUI({ palette: undefined })
  useEffect(() => {
    // A video gives the colours of its first picture.
    const url = assetUrl(asset.fileName)
    const read = asset.duration === undefined ? dominantColours(url) : firstPicture(url).then(dominantColours)
    read.then(setColours).catch(() => setColours([]))
  }, [asset.fileName])

  const add = () => {
    if (!colours?.length) return
    let name = '', onBoard = false
    edit(l => {
      const found = find(l, sectionID)
      if (!found) return
      const mood = moodboardOf(found.section)
      const item = mood?.items.find(i => i.id === itemID)
      if (mood && item) { addSwatches(mood, colours, [midX(item.frame), maxY(item.frame) + 80]); onBoard = true }
      const used = projectAddToPalette(found.project, colours)
      name = found.project.sections.find(s => s.id === used.section)?.name ?? ''
    })
    announce(onBoard ? tr('Colours added next to the picture and to “{0}”', name) : tr('Colours added to “{0}”', name))
    close()
  }
  return (
    <Sheet title={tr('Colour Palette')} onClose={close} width={400}>
      {!colours ? <div className="chips"><span className="spinner" /></div> : !colours.length ? <p className="secondary chips">{tr('This file’s colours couldn’t be read.')}</p> : (
        <div className="chips">
          {colours.map(c => (
            <button key={c} className="chip" title={tr('Copy {0}', c)} onClick={() => { copyText(c); setCopied(c) }}><i style={{ background: c }} />{c}</button>
          ))}
        </div>
      )}
      <p className="caption" style={{ marginTop: 8 }}>{copied ? tr('Copied {0}', copied) : tr('Click a colour to copy it')}</p>
      <div className="sheet-footer">
        <button className="btn" disabled={!colours?.length} onClick={add}>{tr('Add to Palette')}</button>
        <span className="grow" />
        {done(close)}
      </div>
    </Sheet>
  )
}

const clamp = (v: number, lo: number, hi: number) => Math.min(Math.max(v, lo), hi)

// MARK: Sketch and annotate

/** Draws strokes stored as fractions of a frame over that frame. */
function Strokes({ strokes, w, h }: { strokes: Stroke[]; w: number; h: number }) {
  const ref = useRef<HTMLCanvasElement>(null)
  const dpr = window.devicePixelRatio || 1
  useEffect(() => {
    const c = ref.current!, ctx = c.getContext('2d')!
    ctx.clearRect(0, 0, c.width, c.height)
    paintStrokes(ctx, strokes, c.width, c.height)
  }, [strokes, w, h, dpr])
  return <canvas ref={ref} width={Math.round(w * dpr)} height={Math.round(h * dpr)} style={{ position: 'absolute', inset: 0, width: w, height: h }} />
}

function useWindowSize(): [number, number] {
  const [size, setSize] = useState<[number, number]>([innerWidth, innerHeight])
  useEffect(() => {
    const on = () => setSize([innerWidth, innerHeight])
    addEventListener('resize', on)
    return () => removeEventListener('resize', on)
  }, [])
  return size
}

export function SketchSheet({ sectionID, frameID }: { sectionID: UUID; frameID: UUID }) {
  const frame = useApp(s => frameOf(s.lib, sectionID, frameID))
  const aspect = useApp(s => aspectValue[boardOf(s.lib, sectionID)?.aspect ?? 'widescreen'])
  const [live, setLive] = useState<Stroke>()
  const current = useRef<Stroke | undefined>(undefined)
  const down = useRef(false)
  const [vw, vh] = useWindowSize()
  useTools()
  const close = () => { endCoalescing(); setUI({ sketch: undefined }) }

  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if (!(e.ctrlKey || e.metaKey)) return
      const k = e.key.toLowerCase()
      if (k === 'z') { e.preventDefault(); if (e.shiftKey) redo(); else undo() }
      else if (k === 'y') { e.preventDefault(); redo() }
    }
    addEventListener('keydown', key)
    return () => removeEventListener('keydown', key)
  }, [])
  if (!frame) return null

  const width = Math.max(240, Math.min(860, vw - 200, (vh - 320) * aspect)), height = width / aspect
  // Strokes are stored as fractions of the frame, widths as fractions of its width.
  const change = (fn: (list: Stroke[]) => Stroke[], coalesce?: string) => editFrame(sectionID, frameID, f => {
    const next = fn(f.strokes ?? [])
    if (next.length) f.strokes = next; else delete f.strokes
  }, coalesce)
  const point = (e: React.PointerEvent): [number, number] => { const r = e.currentTarget.getBoundingClientRect(); return [(e.clientX - r.left) / r.width, (e.clientY - r.top) / r.height] }
  const erase = (p: [number, number]) => change(list => list.filter(s => !strokeTouches(s, [p[0] * width, p[1] * height], eraserRadius, width, height)), `erase-${frameID}`)
  const show = (s?: Stroke) => { current.current = s; setLive(s) }
  const start = (e: React.PointerEvent) => {
    if (e.button !== 0) return
    e.currentTarget.setPointerCapture(e.pointerId); down.current = true
    const t = getTools(), p = point(e)
    if (t.mode === 'eraser') return erase(p)
    show({ id: uuid(), tool: t.mode, color: t.color, width: t.width / width, points: [p] })
  }
  const move = (e: React.PointerEvent) => {
    if (!down.current) return
    const p = point(e)
    if (getTools().mode === 'eraser') return erase(p)
    const s = current.current
    if (s) show({ ...s, points: s.tool === 'line' || s.tool === 'arrow' ? [s.points[0], p] : [...s.points, p] })
  }
  const end = () => {
    down.current = false
    const s = current.current
    if (s) {
      const stroke = s.points.length > 1 ? s : { ...s, points: [s.points[0], [s.points[0][0] + 0.0005, s.points[0][1]] as [number, number]] }
      change(list => [...list, stroke])
      show(undefined)
    }
    endCoalescing()
  }
  return (
    <Sheet onClose={close} width={width + 28} className="sketch">
      <div className="sketch-stage" style={{ width, height }}>
        <MediaView asset={frame.asset} w={0} h={0} style={{ objectFit: frame.showsWholeImage ? 'contain' : 'cover' }} />
        <Strokes strokes={live ? [...(frame.strokes ?? []), live] : frame.strokes ?? []} w={width} h={height} />
        <canvas style={{ width, height }} onPointerDown={start} onPointerMove={move} onPointerUp={end} onPointerCancel={end} />
      </div>
      <div className="sketch-controls">
        <button className="btn" disabled={!frame.strokes?.length} onClick={() => change(() => [])}>{tr('Clear')}</button>
        <button className="btn" onClick={undo}>{tr('Undo')}</button>
        <DrawBar done={close} />
      </div>
    </Sheet>
  )
}

// MARK: Presentation

export function PresentView({ from, sectionID }: { from: number; sectionID: UUID }) {
  const board = useApp(s => boardOf(s.lib, sectionID))
  const [time, setTime] = useState(() => (board ? timelineStart(board, from) : 0))
  const [playing, setPlaying] = useState(false)
  const [controls, setControls] = useState(true)
  const [moved, setMoved] = useState(0)
  const audio = useRef<HTMLAudioElement>(null)
  const root = useRef<HTMLDivElement>(null)
  const [vw, vh] = useWindowSize()
  const total = board ? timelineTotal(board) : 0
  const index = board ? timelineIndex(board, time) : 0
  const frame = board?.frames[index]
  const close = () => setUI({ present: undefined })

  const startAudio = (at: number) => {
    const a = audio.current
    if (!a) return
    if (a.duration && at >= a.duration) return a.pause()
    a.currentTime = at
    void a.play().catch(() => undefined)
  }
  const toggle = () => {
    if (playing) { audio.current?.pause(); return setPlaying(false) }
    const at = time >= total - 0.05 ? 0 : time
    setTime(at); setPlaying(true); startAudio(at)
  }
  const step = (delta: number) => {
    if (!board) return
    const at = timelineStart(board, clamp(index + delta, 0, board.frames.length - 1))
    setTime(at)
    if (playing) startAudio(at)
  }

  useEffect(() => {
    endCoalescing()
    void root.current?.requestFullscreen().catch(() => undefined)
    return () => { if (document.fullscreenElement) void document.exitFullscreen().catch(() => undefined) }
  }, [])
  useEffect(() => {
    if (!playing) return
    let last = performance.now()
    const clock = window.setInterval(() => {
      const now = performance.now(), passed = (now - last) / 1000
      last = now
      setTime(t => Math.min(t + passed, total))
    }, 33)
    return () => window.clearInterval(clock)
  }, [playing, total])
  useEffect(() => { if (playing && time >= total) { setPlaying(false); audio.current?.pause() } }, [time, total, playing])
  // While playing, the controls leave after two seconds of stillness.
  useEffect(() => {
    setControls(true)
    if (!playing) return
    const t = window.setTimeout(() => setControls(false), 2000)
    return () => window.clearTimeout(t)
  }, [playing, moved])
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if (e.key === 'Escape') close()
      else if (e.key === ' ') toggle()
      else if (e.key === 'ArrowRight' || e.key === 'ArrowDown' || e.key === 'PageDown') step(1)
      else if (e.key === 'ArrowLeft' || e.key === 'ArrowUp' || e.key === 'PageUp') step(-1)
      else return
      e.preventDefault()
    }
    // Leaving full screen with Escape closes the presentation with it.
    const full = () => { if (!document.fullscreenElement) close() }
    addEventListener('keydown', key); document.addEventListener('fullscreenchange', full)
    return () => { removeEventListener('keydown', key); document.removeEventListener('fullscreenchange', full) }
  })

  if (!board || !frame) return null
  const ratio = aspectValue[board.aspect]
  const width = Math.max(100, Math.min(vw - 80, (vh - 190) * ratio)), height = Math.max(100, width / ratio)
  const scene = scenes(board).find(s => index >= s.from && index < s.to)?.title
  const shot = frame.shot && !shotIsEmpty(frame.shot) ? shotSummary(frame.shot) : ''
  return (
    <div ref={root} className="present" onMouseMove={() => setMoved(m => m + 1)}>
      <div className="present-frame" key={frame.id} style={{ width, height }}>
        <PresentMedia frame={frame} playing={playing} muted={!!board.soundtrack} />
        {!!frame.strokes?.length && <Strokes strokes={frame.strokes} w={width} h={height} />}
      </div>
      <div className="present-caption" style={{ width }}>
        {scene && <span className="scene">{scene}</span>}
        {shot && <span className="shot">{shot}</span>}
        <span className="note">{frame.note}</span>
      </div>
      <div className="present-controls" style={{ opacity: controls ? 1 : 0 }}>
        <div className="progress"><i style={{ width: `${Math.min(time / Math.max(total, 0.1), 1) * 100}%` }} /></div>
        <FloatingBar>
          <IconButton name="back" title={tr('Previous frame')} onClick={() => step(-1)} />
          <IconButton name={playing ? 'pause' : 'play'} title={tr('Play animatic (Space)')} onClick={toggle} />
          <IconButton name="forward" title={tr('Next frame')} onClick={() => step(1)} />
          <span style={{ fontVariantNumeric: 'tabular-nums' }}>{index + 1} / {board.frames.length}</span>
          {board.soundtrack && <span className="row target"><Icon name="music" size={12} /><span className="ellipsis">{board.soundtrack.title}</span></span>}
          <IconButton name="x" title={tr('Close (Esc)')} onClick={close} />
        </FloatingBar>
      </div>
      {board.soundtrack && <audio ref={audio} src={assetUrl(board.soundtrack.fileName)} />}
    </div>
  )
}

function PresentMedia({ frame, playing, muted }: { frame: StoryboardFrame; playing: boolean; muted: boolean }) {
  const video = useRef<HTMLVideoElement>(null)
  useEffect(() => {
    const v = video.current
    if (!v) return
    if (playing) void v.play().catch(() => undefined); else v.pause()
  }, [playing])
  const style: React.CSSProperties = { width: '100%', height: '100%', objectFit: frame.showsWholeImage ? 'contain' : 'cover' }
  return frame.asset.duration === undefined
    ? <img src={assetUrl(frame.asset.fileName)} alt="" draggable={false} style={style} />
    : <video ref={video} src={assetUrl(frame.asset.fileName)} muted={muted} loop playsInline style={style} />
}
