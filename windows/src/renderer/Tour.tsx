import { useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore } from 'react'
import { createPortal } from 'react-dom'
import { tr } from '../shared/i18n'
import { getSettings, setSettings } from './settings'

/** One stop of the tour: the part of the window it lights (a CSS selector), and what it says. */
interface Step { target?: string; title: string; text: string }

/** The first-launch walkthrough. Shown once by itself; Help ▸ Show Tour and Settings bring it back. */
export const steps: Step[] = [
  { title: 'Welcome to Frames', text: 'Frames keeps a project’s references, boards and notes in one window. This short tour shows what each part does. Use the arrow keys or Enter to move, Esc to leave.' },
  { target: '.logo-wrap', title: 'Menus', text: 'The Frames mark opens the menus: File, Edit, View and Help. Every command and its shortcut is there.' },
  { target: '.side-scroll', title: 'Projects', text: 'Every project is listed here: click one to open it. Right-click a project to rename it, give it a colour, save it as a template or back it up. New Project starts blank or from a template (Ctrl+N).' },
  { target: '.add-section', title: 'Sections', text: 'A project is made of sections: Moodboard, Storyboard, Colour Palette, Typography and Mind Map. Add one here (Ctrl+T). Drag sections to reorder them, double-click one to rename it.' },
  { target: '.notes-row', title: 'Notes', text: 'Each project has its own notes. Click to open them next to your boards (Ctrl+Shift+N). Ctrl+Alt+N writes a new note.' },
  { target: '.search-row', title: 'Search', text: 'Find tags, descriptions, text and sources in all your projects at once (Ctrl+F).' },
  { target: '.sidebar .float-control', title: 'Keep on top', text: 'The pin keeps Frames above other apps (Ctrl+Alt+P). The slider makes the window see-through, to compare or trace while you work in another app.' },
  { target: '.presets', title: 'Layout presets', text: 'Each tab is a saved layout of areas. Switch with Ctrl+1, Ctrl+2… The + makes a new preset from the current layout. Double-click a tab to rename it, drag it to reorder.' },
  { target: '.area-head', title: 'Areas', text: 'The window is split into areas. The menu at the top left of an area picks what it shows: any board, the notes or Research. Point at an area to split it, enlarge it or close it. Drag the gap between two areas to resize them.' },
  { target: '.area', title: 'Boards', text: 'Drop or paste images, videos, GIFs and links onto a board. Each kind of board has its own tools along its top, such as export. Ctrl+Enter presents the storyboard, Ctrl+E exports the section.' },
  { target: '.browse', title: 'Research', text: 'Research is a browser inside Frames, with Are.na, Pinterest, YouTube and your own favourite sites. Drag what you find straight onto a board. Show or hide it with Ctrl+Shift+A, or pick it in an area’s menu.' },
  { target: '.side-bottom .badge-host', title: 'Settings', text: 'Theme, accent colour, background picture, language, updates and storage. An orange dot here means a new version is ready.' },
  { title: 'You’re all set', text: 'See this tour again any time from Help ▸ Show Tour, or from Settings.' },
]

let index: number | undefined
const listeners = new Set<() => void>()
const set = (i: number | undefined) => { index = i; listeners.forEach(l => l()) }

export function startTour() {
  // The tour points at the sidebar, so it must be showing.
  if (getSettings().sidebarHidden) setSettings({ sidebarHidden: false })
  set(0)
}
export function startTourIfFirstLaunch() { if (!getSettings().tourSeen) startTour() }
export function finishTour() { setSettings({ tourSeen: true }); set(undefined) }
const next = () => { if (index === undefined) return; if (index + 1 < steps.length) set(index + 1); else finishTour() }
const back = () => { if (index) set(index - 1) }

/** Where a target is on screen, if it is showing. */
function rectOf(selector?: string): DOMRect | undefined {
  const el = selector ? document.querySelector(selector) : null
  const r = el?.getBoundingClientRect()
  return r && r.width > 2 && r.height > 2 ? r : undefined
}

const CARD = 330, GAP = 18, MARGIN = 16

/** Next to the lit part where there is room: right, left, below, then above. Centred without one. */
function place(hole: DOMRect | undefined, height: number): { left: number; top: number } {
  const w = innerWidth, h = innerHeight
  const clampX = (x: number) => Math.min(Math.max(x, MARGIN), w - CARD - MARGIN)
  const clampY = (y: number) => Math.min(Math.max(y, MARGIN), h - height - MARGIN)
  if (!hole) return { left: (w - CARD) / 2, top: (h - height) / 2 }
  if (hole.width < w / 2 && hole.right + GAP + CARD + MARGIN <= w) return { left: hole.right + GAP, top: clampY(hole.top) }
  if (hole.width < w / 2 && hole.left - GAP - CARD - MARGIN >= 0) return { left: hole.left - GAP - CARD, top: clampY(hole.top) }
  if (hole.bottom + GAP + height + MARGIN <= h) return { left: clampX(hole.left + hole.width / 2 - CARD / 2), top: hole.bottom + GAP }
  if (hole.top - GAP - height - MARGIN >= 0) return { left: clampX(hole.left + hole.width / 2 - CARD / 2), top: hole.top - GAP - height }
  // A large target, such as a whole area: the card sits inside it.
  return { left: clampX(hole.left + hole.width / 2 - CARD / 2), top: clampY(hole.top + hole.height / 2 - height / 2) }
}

export function Tour() {
  const i = useSyncExternalStore(cb => { listeners.add(cb); return () => listeners.delete(cb) }, () => index)
  const [, redraw] = useState(0)
  const card = useRef<HTMLDivElement>(null)
  const [height, setHeight] = useState(200)

  // Follows the targets as the window is resized or the sidebar scrolls.
  useEffect(() => {
    if (i === undefined) return
    const timer = setInterval(() => redraw(n => n + 1), 200)
    const key = (e: KeyboardEvent) => {
      const k = e.key
      if (k === 'Escape') finishTour()
      else if (k === 'ArrowRight' || k === 'Enter' || k === ' ') next()
      else if (k === 'ArrowLeft') back()
      else return
      e.preventDefault(); e.stopPropagation()
    }
    addEventListener('keydown', key, true)
    return () => { clearInterval(timer); removeEventListener('keydown', key, true) }
  }, [i])
  useLayoutEffect(() => { if (card.current) setHeight(card.current.offsetHeight) })

  if (i === undefined) return null
  const step = steps[i], last = i === steps.length - 1
  const r = rectOf(step.target)
  // A little larger than the target, but kept inside the window so the ring shows all round.
  const hole = r && (() => {
    const left = Math.max(r.left - 6, 2), top = Math.max(r.top - 6, 2)
    return new DOMRect(left, top, Math.min(r.right + 6, innerWidth - 2) - left, Math.min(r.bottom + 6, innerHeight - 2) - top)
  })()
  const { left, top } = place(hole, height)
  return createPortal(
    <div className="tour no-drag" role="dialog" aria-label={tr(step.title)}>
      {/* The lit part is a hole in the dimmed window: a huge shadow around it does the dimming. */}
      {hole ? <div className="tour-hole" style={{ left: hole.left, top: hole.top, width: hole.width, height: hole.height }} /> : <div className="tour-dim" />}
      <div key={i} ref={card} className="tour-card" style={{ left, top, width: CARD }}>
        <div className="tour-head">
          <b>{tr(step.title)}</b>
          <span className="caption">{i + 1}/{steps.length}</span>
        </div>
        <p>{tr(step.text)}</p>
        <div className="tour-buttons">
          {!last && <button className="tour-skip" onClick={finishTour}>{tr('Skip Tour')}</button>}
          <span className="grow" />
          {i > 0 && <button className="btn" onClick={back}>{tr('Back')}</button>}
          <button className="btn primary" autoFocus onClick={next}>{tr(last ? 'Done' : i === 0 ? 'Start' : 'Next')}</button>
        </div>
      </div>
    </div>, document.body)
}
