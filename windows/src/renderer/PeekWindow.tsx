import { tr } from '../shared/i18n'
import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import type { PeekItem } from './global.d'
import { assetUrl } from './media'
import { inkOn } from './colours'
import { Icon } from './ui'

const MAX_ZOOM = 16
/** Shown and zoomed: `zoom` multiplies the size that fits the window; `x` and `y` move the picture from the centre. */
interface View { zoom: number; x: number; y: number }
const fitted: View = { zoom: 1, x: 0, y: 0 }

/** Follows the theme and accent chosen in Frames, as the main window does. */
function useLook() {
  useEffect(() => {
    const apply = async () => {
      const s = JSON.parse(localStorage.getItem('frames.settings') ?? '{}') as { theme?: string; accent?: string }
      const theme = s.theme ?? 'system'
      const dark = theme === 'system' ? matchMedia('(prefers-color-scheme: dark)').matches : theme !== 'light'
      const root = document.documentElement
      root.dataset.scheme = dark ? 'dark' : 'light'
      if (theme === 'black') root.dataset.black = ''; else delete root.dataset.black
      const accent = /^#[0-9a-f]{6}$/i.test(s.accent ?? '') ? s.accent! : await window.studio.systemAccent().catch(() => '#0a84ff')
      root.style.setProperty('--accent', accent)
      root.style.setProperty('--accent-ink', inkOn(accent))
      void window.studio.setTitleBarColors?.(dark ? '#ffffff' : '#000000')
    }
    void apply()
    const m = matchMedia('(prefers-color-scheme: dark)')
    m.addEventListener('change', apply)
    addEventListener('storage', apply)
    return () => { m.removeEventListener('change', apply); removeEventListener('storage', apply) }
  }, [])
}

/**
 * Quick Look for Windows, made to do what the Mac's does: the picture alone in a window sized to it, the arrow keys
 * to go through several, an index of them all, zoom (Ctrl+wheel, pinch, double-click, Ctrl+= and Ctrl+-) with the
 * picture dragged around, full screen, open with the app Windows uses for the file, and Space or Escape to close.
 */
export function PeekWindow() {
  useLook()
  const [items, setItems] = useState<PeekItem[]>([])
  const [index, setIndex] = useState(0)
  const [grid, setGrid] = useState(false)
  const [view, setView] = useState<View>(fitted)
  const [stage, setStage] = useState({ w: 0, h: 0 })
  const [failed, setFailed] = useState(false)
  const [notice, setNotice] = useState<string>()
  const [fullScreen, setFullScreen] = useState(false)
  const stageRef = useRef<HTMLDivElement>(null)
  const drag = useRef<{ x: number; y: number; view: View; moved: boolean } | undefined>(undefined)
  const win = window.studio.platform === 'win32'

  useEffect(() => {
    const take = (list: PeekItem[], at: number) => { setItems(list); setIndex(at); setGrid(false); setView(fitted); setFailed(false) }
    window.studio.onPeekItems?.(take)
    void window.studio.peekGet?.().then(s => take(s.items, s.index))
    window.studio.onFullScreen(setFullScreen)
  }, [])
  const item = items[index] as PeekItem | undefined
  useEffect(() => { document.title = item?.title ?? 'Frames' }, [item?.title])

  useLayoutEffect(() => {
    const el = stageRef.current
    if (!el) return
    const measure = () => setStage({ w: el.clientWidth, h: el.clientHeight })
    measure()
    const o = new ResizeObserver(measure)
    o.observe(el)
    return () => o.disconnect()
  }, [grid])

  const go = (at: number) => {
    if (!items.length) return
    const next = Math.min(Math.max(at, 0), items.length - 1)
    setGrid(false)
    if (next === index) return
    setIndex(next); setView(fitted); setFailed(false)
    void window.studio.peekCurrent?.(next)
  }
  const flash = (text: string) => { setNotice(text); setTimeout(() => setNotice(n => (n === text ? undefined : n)), 1600) }

  // The size that fits the window, and the size shown.
  // As in Quick Look, a small picture is shown at its own size rather than blown up; a video fills the window.
  const base = item ? Math.min(stage.w / item.width, stage.h / item.height, item.video ? Infinity : 1) : 1
  const scale = base * view.zoom
  const shownW = item ? item.width * scale : 0, shownH = item ? item.height * scale : 0
  const percent = Math.round(scale * 100)

  /** Keeps a zoomed picture from being dragged out of sight. */
  const clamp = (v: View): View => {
    if (!item) return v
    const w = item.width * base * v.zoom, h = item.height * base * v.zoom
    const mx = Math.max(0, (w - stage.w) / 2), my = Math.max(0, (h - stage.h) / 2)
    return { zoom: v.zoom, x: Math.min(mx, Math.max(-mx, v.x)), y: Math.min(my, Math.max(-my, v.y)) }
  }
  /** Zooms about a point given from the centre of the window, so the spot under the pointer stays under it. */
  const zoomAbout = (zoom: number, px = 0, py = 0) => setView(v => {
    const z = Math.min(Math.max(zoom, 1), MAX_ZOOM / Math.max(base, 0.0001))
    const k = z / v.zoom
    return clamp({ zoom: z, x: px - (px - v.x) * k, y: py - (py - v.y) * k })
  })
  const actualSize = base > 0 ? 1 / base : 1
  const fromCentre = (e: { clientX: number; clientY: number }) => {
    const r = stageRef.current!.getBoundingClientRect()
    return [e.clientX - r.left - r.width / 2, e.clientY - r.top - r.height / 2] as const
  }

  const copy = async () => {
    if (!item || item.video) return
    try {
      const blob = await (await fetch(assetUrl(item.fileName))).blob()
      let png = blob
      if (blob.type !== 'image/png') {
        const bitmap = await createImageBitmap(blob)
        const canvas = new OffscreenCanvas(bitmap.width, bitmap.height)
        canvas.getContext('2d')!.drawImage(bitmap, 0, 0)
        png = await canvas.convertToBlob({ type: 'image/png' })
      }
      await window.studio.copyImage(await png.arrayBuffer())
      flash(tr('Picture copied'))
    } catch { flash(tr('A picture could not be read.')) }
  }
  const openFile = async () => { if (item && !(await window.studio.peekOpenFile?.(item.fileName))) flash(tr('A picture could not be read.')) }

  // The keyboard, as in Quick Look.
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      const mod = e.ctrlKey || e.metaKey
      const k = e.key
      if ((k === ' ' || k === 'Escape') && e.repeat) e.preventDefault()
      else if (k === ' ' || k === 'Escape') { e.preventDefault(); void window.studio.peekClose?.() }
      else if (!mod && (k === 'ArrowLeft' || k === 'ArrowUp') && !(grid && k === 'ArrowUp')) go(index - 1)
      else if (!mod && (k === 'ArrowRight' || k === 'ArrowDown') && !(grid && k === 'ArrowDown')) go(index + 1)
      else if (grid && (k === 'ArrowUp' || k === 'ArrowDown')) go(index + (k === 'ArrowUp' ? -1 : 1) * gridColumns())
      else if (grid && k === 'Enter') setGrid(false)
      else if (k === 'Home') go(0)
      else if (k === 'End') go(items.length - 1)
      else if (mod && k === 'Enter' && items.length > 1) setGrid(g => !g)
      else if (mod && (k === '=' || k === '+')) zoomAbout(view.zoom * 1.25)
      else if (mod && k === '-') zoomAbout(view.zoom / 1.25)
      else if (mod && k === '0') setView(fitted)
      else if (mod && k === '1') zoomAbout(actualSize)
      else if (mod && k.toLowerCase() === 'c') void copy()
      else if (mod && k.toLowerCase() === 'o') void openFile()
      else if (k === 'F11' || (!mod && k.toLowerCase() === 'f')) void window.studio.peekFullScreen?.()
      else return
      e.preventDefault()
    }
    addEventListener('keydown', key, true)
    return () => removeEventListener('keydown', key, true)
  })
  const gridColumns = () => {
    const el = stageRef.current?.querySelector('.peek-grid')
    if (!el) return 1
    return Math.max(1, getComputedStyle(el).gridTemplateColumns.split(' ').length)
  }

  // Ctrl+wheel and the touchpad's pinch zoom; the wheel alone moves a zoomed picture.
  useEffect(() => {
    const el = stageRef.current
    if (!el || grid) return
    const wheel = (e: WheelEvent) => {
      e.preventDefault()
      if (e.ctrlKey || e.metaKey) {
        const [px, py] = fromCentre(e)
        setView(v => {
          const z = Math.min(Math.max(v.zoom * Math.exp(-e.deltaY * 0.01), 1), MAX_ZOOM / Math.max(base, 0.0001))
          const k = z / v.zoom
          return clamp({ zoom: z, x: px - (px - v.x) * k, y: py - (py - v.y) * k })
        })
      } else if (view.zoom > 1) setView(v => clamp({ ...v, x: v.x - e.deltaX, y: v.y - e.deltaY }))
      else if (Math.abs(e.deltaX) > 30 && Math.abs(e.deltaX) > Math.abs(e.deltaY)) go(index + (e.deltaX > 0 ? 1 : -1))
    }
    el.addEventListener('wheel', wheel, { passive: false })
    return () => el.removeEventListener('wheel', wheel)
  })

  const many = items.length > 1
  const name = item ? (many ? tr('{0} ({1} of {2})', item.title, String(index + 1), String(items.length)) : item.title) : ''
  return (
    <div className={`peek ${win ? 'win' : ''} ${fullScreen ? 'full-screen' : ''}`}>
      <div className="peek-bar drag">
        <div className="peek-tools no-drag">
          {!win && <button className="icon-btn" title={tr('Close (Space)')} aria-label={tr('Close (Space)')} onClick={() => void window.studio.peekClose?.()}><Icon name="x" /></button>}
          {many && <>
            <button className="icon-btn" title={tr('Previous (←)')} aria-label={tr('Previous (←)')} disabled={index === 0} onClick={() => go(index - 1)}><Icon name="left" /></button>
            <button className="icon-btn" title={tr('Next (→)')} aria-label={tr('Next (→)')} disabled={index === items.length - 1} onClick={() => go(index + 1)}><Icon name="right" /></button>
            <button className={`icon-btn ${grid ? 'on' : ''}`} title={tr('Index Sheet (Ctrl+Enter)')} aria-label={tr('Index Sheet (Ctrl+Enter)')} onClick={() => setGrid(g => !g)}><Icon name="grid" /></button>
          </>}
        </div>
        <div className="peek-title ellipsis" title={name}>{name}{!grid && view.zoom > 1.001 && <span className="peek-zoom">{percent} %</span>}</div>
        <div className="peek-tools no-drag">
          {!item?.video && <button className="icon-btn" title={tr('Copy Image')} aria-label={tr('Copy Image')} onClick={() => void copy()}><Icon name="copy" /></button>}
          <button className="icon-btn" title={tr('Show in Folder')} aria-label={tr('Show in Folder')} onClick={() => item && void window.studio.peekReveal?.(item.fileName)}><Icon name="folder" /></button>
          <button className="peek-open" title={tr('Open in the default app (Ctrl+O)')} onClick={() => void openFile()}>{tr('Open')}</button>
          <button className="icon-btn" title={tr('Full Screen (F)')} aria-label={tr('Full Screen (F)')} onClick={() => void window.studio.peekFullScreen?.()}><Icon name={fullScreen ? 'shrink' : 'expand'} /></button>
        </div>
      </div>
      <div className={`peek-stage ${view.zoom > 1.001 ? 'zoomed' : ''}`} ref={stageRef}
        onDoubleClick={e => { if (grid || item?.video) return; const [px, py] = fromCentre(e); if (view.zoom > 1.001) setView(fitted); else zoomAbout(Math.max(actualSize, 2), px, py) }}
        onPointerDown={e => {
          if (grid || e.button !== 0 || view.zoom <= 1.001 || item?.video) return
          drag.current = { x: e.clientX, y: e.clientY, view, moved: false }
          e.currentTarget.setPointerCapture(e.pointerId)
        }}
        onPointerMove={e => {
          const d = drag.current
          if (!d) return
          d.moved = true
          setView(clamp({ ...d.view, x: d.view.x + e.clientX - d.x, y: d.view.y + e.clientY - d.y }))
        }}
        onPointerUp={() => { drag.current = undefined }}>
        {grid ? (
          <div className="peek-grid">
            {items.map((it, i) => (
              <button key={i} className={`peek-cell ${i === index ? 'on' : ''}`} title={it.title}
                onClick={() => { setIndex(i); setView(fitted); setFailed(false); setGrid(false); void window.studio.peekCurrent?.(i) }}>
                {it.video ? <video src={assetUrl(it.fileName)} muted preload="metadata" /> : <img src={assetUrl(it.fileName)} alt="" draggable={false} />}
              </button>
            ))}
          </div>
        ) : item && (failed ? <p className="peek-failed secondary">{tr('A picture could not be read.')}</p>
          : item.video ? (
            <video key={item.fileName} className="peek-media" src={assetUrl(item.fileName)} controls autoPlay loop
              style={{ width: shownW, height: shownH, transform: `translate(${view.x}px, ${view.y}px)` }} onError={() => setFailed(true)} />
          ) : (
            <img key={item.fileName} className="peek-media" src={assetUrl(item.fileName)} alt="" draggable={false} onError={() => setFailed(true)}
              style={{ width: shownW, height: shownH, transform: `translate(${view.x}px, ${view.y}px)`, imageRendering: scale > 2 && /\.gif$/i.test(item.fileName) ? 'pixelated' : undefined }} />
          ))}
      </div>
      {notice && <div className="notice">{notice}</div>}
    </div>
  )
}
