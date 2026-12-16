import { tr } from '../shared/i18n'
import { CSSProperties, ReactNode, useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore } from 'react'
import { createPortal } from 'react-dom'
import type { AssetRef, SectionKind, UUID } from '../shared/model'
import { ColorPanel } from './ColorPanel'

// MARK: Sheets and passing UI state

export interface UIState {
  search: boolean
  templates: boolean
  saveTemplate?: UUID
  deck: boolean
  recovery: boolean
  settings: boolean
  shortcuts?: boolean
  saveLayout?: boolean
  present?: { from: number; sectionID: UUID }
  sketch?: { sectionID: UUID; frameID: UUID }
  shot?: { sectionID: UUID; frameID: UUID }
  info?: AssetRef
  palette?: { asset: AssetRef; sectionID: UUID; itemID?: UUID }
  installedFonts?: { sectionID: UUID }
  /** An element to select and bring into view: a board item, a group, a frame or a colour. */
  reveal?: UUID
  /** A note the notes area should open. */
  openNote?: UUID
  /** What is selected on a board now, offered first when a note links to the board. */
  boardSelection?: { project: UUID; section: UUID; ids: UUID[] }
}
let ui: UIState = { search: false, templates: false, deck: false, recovery: false, settings: false }
const listeners = new Set<() => void>()
export const getUI = () => ui
export function setUI(change: Partial<UIState>) { ui = { ...ui, ...change }; listeners.forEach(l => l()) }
export function useUI<T>(select: (s: UIState) => T): T { return useSyncExternalStore(cb => { listeners.add(cb); return () => listeners.delete(cb) }, () => select(ui)) }

/** True while a dialog is up, when the workspace should ignore the keyboard. */
export const modalOpen = () => !!document.querySelector('.scrim, .present, .tour')
export const isTyping = (t: EventTarget | null) => t instanceof HTMLInputElement && t.type !== 'range' && t.type !== 'checkbox' || t instanceof HTMLTextAreaElement || t instanceof HTMLElement && t.isContentEditable
export const endTextEditing = () => { (document.activeElement as HTMLElement | null)?.blur() }
export const copyText = (text: string) => { void navigator.clipboard.writeText(text) }

// MARK: Icons, drawn to look like the symbols the Mac app uses

const rr = (x: number, y: number, w: number, h: number, r = 2) =>
  `M${x + r} ${y}h${w - 2 * r}a${r} ${r} 0 0 1 ${r} ${r}v${h - 2 * r}a${r} ${r} 0 0 1 ${-r} ${r}h${-(w - 2 * r)}a${r} ${r} 0 0 1 ${-r} ${-r}v${-(h - 2 * r)}a${r} ${r} 0 0 1 ${r} ${-r}z`
const circle = (x: number, y: number, r: number) => `M${x - r} ${y}a${r} ${r} 0 1 0 ${2 * r} 0a${r} ${r} 0 1 0 ${-2 * r} 0`
const star = 'M12 3.2l2.6 5.5 6 .8-4.4 4.2 1.1 6-5.3-3-5.3 3 1.1-6-4.4-4.2 6-.8z'

const paths: Record<string, string> = {
  alignCenterText: 'M4 6h16M7 10h10M4 14h16M7 18h10', alignRightText: 'M4 6h16M10 10h10M4 14h16M10 18h10',
  crop: 'M7 3v14h14M3 7h14v14', info: circle(12, 12, 8.5) + 'M12 11v5.5M12 7.5h.01', sliders: 'M4 7h10M18 7h2M4 17h4M12 17h8' + circle(16, 7, 2) + circle(10, 17, 2),
  textSmaller: 'M3 18l4-10 4 10M4.500 14.500h5M15 12h6', textLarger: 'M3 18l5-12 5 12M5 13.500h6M15 12h6M18 9v6',
  scissors: circle(6, 7, 2.500) + circle(6, 17, 2.500) + 'M8 8.500L20 18M8 15.500L20 6', copy: rr(8, 8, 12, 12, 2) + 'M16 8V5.500A1.500 1.500 0 0 0 14.500 4H5.500A1.500 1.500 0 0 0 4 5.500v9A1.500 1.500 0 0 0 5.500 16H8',
  plus: 'M12 5v14M5 12h14', minus: 'M5 12h14', x: 'M6 6l12 12M18 6L6 18', check: 'M5 12.5l4.5 4.5L19 7', ellipsis: 'M5 12h.01M12 12h.01M19 12h.01',
  search: circle(10.5, 10.5, 6.5) + 'M15.5 15.5L20 20',
  gear: circle(12, 12, 3) + 'M10.3 3h3.4l.5 2.6 1.5.9 2.5-.9 1.7 3-2 1.7v1.8l2 1.7-1.7 3-2.5-.9-1.5.9-.5 2.6h-3.4l-.5-2.6-1.5-.9-2.5.9-1.7-3 2-1.7v-1.8l-2-1.7 1.7-3 2.5.9 1.5-.9z',
  sidebar: rr(3, 5, 18, 14, 3) + 'M9.5 5v14', sidebarRight: rr(3, 5, 18, 14, 3) + 'M14.5 5v14',
  down: 'M6 9.5l6 6 6-6', left: 'M14.5 5l-7 7 7 7', right: 'M9.5 5l7 7-7 7',
  refresh: 'M19.5 12.5a7.5 7.5 0 1 1-2-5.6M18 2.8v4.4h-4.4', home: 'M3.5 11.5L12 4l8.5 7.5M6 10v10h4.5v-5.5h3V20H18V10',
  expand: 'M14 5h5v5M19 5l-6 6M10 19H5v-5M5 19l6-6', shrink: 'M19 10h-5V5M14 10l6-6M5 14h5v5M10 14l-6 6',
  photoPlus: rr(3, 5, 15, 12.5, 2) + 'M3.5 15l4-4 4 4 2-2 4 4' + circle(18, 17, 4) + 'M18 15v4M16 17h4',
  photo: rr(3, 5, 18, 14, 2.5) + 'M3.5 17l5-5 4.5 4.5 2.5-2.5 5 5' + circle(15.5, 9.5, 1.3),
  scribble: 'M4 17c2-6 5-11 7-10s-2 9 0 10 3-6 5-5-1 5 1 5 2-2 3-3',
  eyedropper: 'M13 7.5l3.5 3.5M14.5 9l2.6-5.2a2 2 0 0 1 3.1 3.1L15 9.5M13 7.5L5 15.5 4 20l4.5-1 8-8',
  tidy: rr(3, 6, 7, 5, 1) + rr(3, 14, 7, 4, 1) + rr(13, 6, 8, 12, 1),
  align: 'M4 4v16' + rr(7, 7, 13, 4, 1) + rr(7, 14, 8, 4, 1),
  share: 'M12 15V3.5M8.5 7L12 3.5 15.5 7M8 10H6v10.5h12V10h-2',
  external: 'M14 4h6v6M20 4l-9 9M18 14v6H4V6h6',
  zoomFit: circle(10.5, 10.5, 6.5) + 'M15.5 15.5L20 20M8.5 12.5l4-4M9.5 8.5h3v3M11.5 12.5h-3v-3',
  play: 'M8 5l11 7-11 7z', pause: 'M8.5 5v14M15.5 5v14', back: 'M18 6l-8 6 8 6zM6 6v12', forward: 'M6 6l8 6-8 6zM18 6v12',
  playRect: rr(3, 5, 18, 14, 2.5) + 'M10 9l5.5 3-5.5 3z', plusRect: rr(3, 5, 18, 14, 2.5) + 'M12 9v6M9 12h6',
  plusSquare: rr(4, 4, 16, 16, 3) + 'M12 8v8M8 12h8',
  music: 'M10 18V6l9-2v12' + circle(7.5, 18, 2.5) + circle(16.5, 16, 2.5), musicList: 'M11 18V8l6-1.5V16M3 6h8M3 10h5M3 14h4' + circle(8.5, 18, 2.5) + circle(14.5, 16, 2.5),
  grid: rr(4, 4, 7, 7, 1.5) + rr(13, 4, 7, 7, 1.5) + rr(4, 13, 7, 7, 1.5) + rr(13, 13, 7, 7, 1.5),
  film: rr(3, 5, 18, 14, 2) + 'M7 5v14M17 5v14M3 9.5h4M3 14.5h4M17 9.5h4M17 14.5h4',
  swatches: rr(4, 4, 6, 16, 1.5) + 'M10 9l4-4 4 4-8 8M10 20h10v-6h-4' + circle(7, 17, .6),
  notes: rr(5, 3, 14, 10, 2) + 'M5.5 11l3.5-3 3 2.5 2-1.5 4 3M5 17h14M5 21h9',
  camera: 'M3 8.5a2 2 0 0 1 2-2h2.5l1.5-2h6l1.5 2H19a2 2 0 0 1 2 2V17a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z' + circle(12, 12.5, 3.5),
  folder: 'M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z',
  folderPlus: 'M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2zM12 10.5v5M9.5 13h5',
  filePlus: 'M6 3h8l4 4v14H6zM14 3v4h4M12 11v6M9 14h6', alignLeft: 'M4 6h16M4 10h10M4 14h16M4 18h10',
  categoryPlus: rr(4, 11, 13, 9, 2) + 'M7 8h10M9 5h6M20 12v6M17 15h6', handle: 'M5 8h14M5 12h14M5 16h14',
  pen: 'M12 3L7 20M12 3l5 17M8.5 14h7', pencil: 'M4 20l1-4L16 5l3 3L8 19z', marker: 'M8 15l8-10 3 2.5-8 10-4 .5zM4 21h16',
  crayon: 'M20 4c-3 0-8 5-10 8l2.5 2.5c3-2.500 7.5-7.5 7.5-10.5zM9 13c-3 0-2 5-6 7 4 1 9 0 8.500-5', line: 'M5 19L19 5', arrow: 'M6 18L18 6M9 6h9v9',
  eraser: 'M4 15l9.5-9.500 6.500 6.500-7.500 7.500H8zM9 10l6.500 6.500M12.500 19.500H21',
  star, starFill: star, globe: circle(12, 12, 8.5) + 'M3.5 12h17M12 3.5c3 3 3 14 0 17M12 3.5c-3 3-3 14 0 17',
  speaker: 'M4 9.500h4l5-4v13l-5-4H4zM16.500 9a4 4 0 0 1 0 6', speakerOff: 'M4 9.500h4l5-4v13l-5-4H4zM16 9.500l5 5M21 9.500l-5 5',
  text: 'M5 6h14M12 6v13M9 19h6',
  pin: 'M9 3.5h6M10 3.5v6l-3 4h10l-3-4v-6M12 13.5V21', pinFill: 'M9 3.5h6M10 3.5v6l-3 4h10l-3-4v-6zM12 13.5V21',
  lock: rr(5, 11, 14, 9, 2) + 'M8 11V8a4 4 0 0 1 8 0v3', unlock: rr(5, 11, 14, 9, 2) + 'M8 11V8a4 4 0 0 1 7.6-1.7',
  splitRight: rr(3, 5, 18, 14, 2.5) + 'M12 5v14', splitDown: rr(3, 5, 18, 14, 2.5) + 'M3 12h18',
  note: rr(5, 3, 14, 18, 2.5) + 'M8.5 8h7M8.5 12h7M8.5 16h4',
  mindmap: circle(12, 12, 2.6) + circle(4.5, 6, 1.8) + circle(19.5, 6, 1.8) + circle(4.5, 18, 1.8) + circle(19.5, 18, 1.8) + 'M9.8 10.7L6 7.2M14.2 10.7L18 7.2M9.8 13.3L6 16.8M14.2 13.3L18 16.8',
  link: 'M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1.2 1.2M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1.2-1.2',
  bold: 'M7 4.5h6a3.5 3.5 0 0 1 0 7H7zM7 11.5h7a3.5 3.5 0 0 1 0 7H7z', italic: 'M10 4.5h8M6 19.5h8M14.5 4.5l-5 15',
  strike: 'M4 12h16M16.5 7.5c-.8-1.8-2.6-3-4.7-3-2.8 0-4.8 1.6-4.8 3.7M7.5 16.5c.8 1.8 2.6 3 4.700 3 2.800 0 4.800-1.600 4.800-3.700',
  highlight: 'M9 15l-3 3h5l1.5-1.5M9 15l7.5-7.5 3 3L12 18M9 15l3 3M14.5 5.5l3-1.5 2.5 2.500-1.500 3', heading: 'M5 5v14M13 5v14M5 12h8M16.500 9.500l2.500-1.500v11',
  checklist: rr(3.5, 4.5, 5, 5, 1) + 'M4.800 7l1.200 1.200 2-2.200M12 7h9M12 17h9' + rr(3.5, 14.5, 5, 5, 1),
  repeat: 'M17 2.500l3 3-3 3M4 11.500v-1A5 5 0 0 1 9 5.500h11M7 21.500l-3-3 3-3M20 12.500v1a5 5 0 0 1-5 5H4',
  wand: 'M4 20L15 9M14 5l1-2 1 2 2 1-2 1-1 2-1-2-2-1zM19 11l.6-1.200 1.200-.6-1.200-.6L19 7.400l-.6 1.200-1.200.6 1.200.6z',
  fill: circle(12, 12, 8) + 'M12 4v16M12 6.5h5.5M12 10h7.5M12 14h7.5M12 17.5h5.5',
  rename: 'M4 7h9M4 12h6M4 17h5M14 20l1-4 5.5-5.5 3 3L18 19z',
  ungroup: 'M4 7V5.500A1.500 1.500 0 0 1 5.500 4H7M17 4h1.500A1.500 1.500 0 0 1 20 5.500V7M20 17v1.500a1.500 1.500 0 0 1-1.500 1.500H17M7 20H5.500A1.500 1.500 0 0 1 4 18.500V17M9 9l6 6M15 9l-6 6',
  dashedRect: 'M4 7V5.500A1.500 1.500 0 0 1 5.500 4H7M10 4h4M17 4h1.500A1.500 1.500 0 0 1 20 5.500V7M20 10v4M20 17v1.500a1.500 1.500 0 0 1-1.500 1.500H17M14 20h-4M7 20H5.500A1.500 1.500 0 0 1 4 18.500V17M4 14v-4',
  branch: 'M6 4v7a4 4 0 0 0 4 4h9M15 11l4 4-4 4', sibling: rr(8, 3, 13, 13, 2.5) + 'M14.500 6.500v6M11.500 9.500h6M5 8v10.500A2.500 2.500 0 0 0 7.500 21H16',
  spacing: 'M3 12h18M6 9l-3 3 3 3M18 9l3 3-3 3M12 4v4M12 16v4', compose: 'M12 4H6.500A2.500 2.500 0 0 0 4 6.500v11A2.500 2.500 0 0 0 6.500 20h11a2.500 2.500 0 0 0 2.500-2.500V12M10 14l.5-3L18 3.500l2.500 2.500L13 13.500z',
  maximize: 'M14 4h6v6M20 4l-6.500 6.500M10 20H4v-6M4 20l6.500-6.500', restore: 'M20 4l-6 6M14 5v5h5M4 20l6-6M10 19v-5H5',
}
const filled = new Set(['starFill', 'pinFill'])

export const sectionIcon: Record<SectionKind, string> = { moodboard: 'grid', storyboard: 'film', palette: 'swatches', typography: 'aa', mindmap: 'mindmap' }

export function Icon({ name, size = 16, className }: { name: string; size?: number; className?: string }) {
  if (name === 'aa') return <span className={`aa ${className ?? ''}`} style={{ fontSize: size * 0.8, width: size }} aria-hidden>Aa</span>
  return (
    <svg className={className} width={size} height={size} viewBox="0 0 24 24" fill={filled.has(name) ? 'currentColor' : 'none'}
      stroke="currentColor" strokeWidth={size < 12 ? 2.4 : 1.6} strokeLinecap="round" strokeLinejoin="round" aria-hidden style={{ flex: 'none' }}>
      <path d={paths[name] ?? paths.plus} />
    </svg>
  )
}
export function IconButton({ name, title, onClick, size = 16, disabled, className = '' }: {
  name: string; title: string; onClick?: (e: React.MouseEvent) => void; size?: number; disabled?: boolean; className?: string
}) {
  return <button className={`icon-btn ${className}`} title={title} aria-label={title} onClick={onClick} disabled={disabled}><Icon name={name} size={size} /></button>
}

// MARK: Text fields

/** A name being edited in place. Return or clicking away keeps it; Escape does not. */
export function Rename({ initial, onDone, style }: { initial: string; onDone: (name: string | null) => void; style?: CSSProperties }) {
  const [text, setText] = useState(initial)
  const done = useRef(false)
  const finish = (v: string | null) => { if (!done.current) { done.current = true; onDone(v) } }
  return <input className="rename" autoFocus value={text} style={style} spellCheck={false} onFocus={e => e.target.select()} onChange={e => setText(e.target.value)}
    onBlur={() => finish(text)} onKeyDown={e => { e.stopPropagation(); if (e.key === 'Enter') finish(text); if (e.key === 'Escape') finish(null) }}
    onClick={e => e.stopPropagation()} onDoubleClick={e => e.stopPropagation()} />
}

// MARK: Menus, popovers and sheets

export interface MenuItem { label: string; onClick?: () => void; disabled?: boolean; danger?: boolean; checked?: boolean; icon?: string; items?: MenuItem[]; divider?: boolean }
export const divider: MenuItem = { label: '', divider: true }

export function Menu({ items, x, y, onClose }: { items: MenuItem[]; x: number; y: number; onClose: () => void }) {
  const ref = useRef<HTMLDivElement>(null)
  const [pos, setPos] = useState({ x, y })
  useLayoutEffect(() => {
    const el = ref.current
    if (el) setPos({ x: Math.max(4, Math.min(x, innerWidth - el.offsetWidth - 4)), y: Math.max(4, y + el.offsetHeight > innerHeight - 4 ? y - el.offsetHeight : y) })
  }, [x, y])
  useEffect(() => {
    const close = (e: Event) => { if (!(e.target as HTMLElement).closest?.('.menu')) onClose() }
    const key = (e: KeyboardEvent) => { if (e.key === 'Escape') { e.stopPropagation(); onClose() } }
    addEventListener('pointerdown', close, true); addEventListener('keydown', key, true); addEventListener('blur', onClose)
    return () => { removeEventListener('pointerdown', close, true); removeEventListener('keydown', key, true); removeEventListener('blur', onClose) }
  }, [onClose])
  // Drawn at the top of the page, so a menu opened from a bar or a row isn't clipped or clicked through to it.
  return createPortal(
    <div className="menu no-drag" ref={ref} style={{ left: pos.x, top: pos.y }} role="menu"
      onPointerDown={e => e.stopPropagation()} onClick={e => e.stopPropagation()} onContextMenu={e => { e.preventDefault(); e.stopPropagation() }}>
      <MenuList items={items} onClose={onClose} />
    </div>, document.body)
}
function MenuList({ items, onClose }: { items: MenuItem[]; onClose: () => void }) {
  const [open, setOpen] = useState<number>()
  return <>{items.map((it, i) => it.divider ? <div key={i} className="menu-divider" /> : (
    <div key={i} className="menu-row-wrap" onMouseEnter={() => setOpen(it.items ? i : undefined)}>
      <button className={`menu-row ${open === i ? 'open' : ''}`} disabled={it.disabled} role="menuitem" onClick={() => { if (it.items) return; onClose(); it.onClick?.() }}>
        <span className="menu-check">{it.checked ? <Icon name="check" size={12} /> : it.icon ? <Icon name={it.icon} size={13} /> : null}</span>
        <span className="menu-label">{it.label}</span>
        {it.items && <Icon name="right" size={10} />}
      </button>
      {it.items && open === i && !it.disabled && <Submenu items={it.items} onClose={onClose} />}
    </div>
  ))}</>
}
function Submenu({ items, onClose }: { items: MenuItem[]; onClose: () => void }) {
  const ref = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    const el = ref.current!, r = el.getBoundingClientRect()
    if (r.right > innerWidth - 4) { el.style.left = 'auto'; el.style.right = 'calc(100% - 4px)' }
    if (r.bottom > innerHeight - 4) el.style.top = `${innerHeight - 4 - r.bottom - 5}px`
  }, [])
  return <div className="menu submenu" ref={ref}><MenuList items={items} onClose={onClose} /></div>
}

/** A button that opens a menu below it, or above it near the bottom of the window. */
export function MenuButton({ items, children, className = '', title, style }: { items: MenuItem[] | (() => MenuItem[]); children: ReactNode; className?: string; title?: string; style?: CSSProperties }) {
  const [at, setAt] = useState<{ x: number; y: number }>()
  return (
    <>
      <button className={className} title={title} aria-label={title} style={style} onClick={e => {
        e.stopPropagation()
        const r = e.currentTarget.getBoundingClientRect()
        setAt({ x: r.left, y: r.bottom + 60 > innerHeight ? r.top - 4 : r.bottom + 4 })
      }}>{children}</button>
      {at && <Menu items={typeof items === 'function' ? items() : items} x={at.x} y={at.y} onClose={() => setAt(undefined)} />}
    </>
  )
}

export function useContextMenu() {
  const [at, setAt] = useState<{ x: number; y: number; items: MenuItem[] }>()
  return {
    open: (e: React.MouseEvent, items: MenuItem[]) => { e.preventDefault(); e.stopPropagation(); setAt({ x: e.clientX, y: e.clientY, items }) },
    openAt: (x: number, y: number, items: MenuItem[]) => setAt({ x, y, items }),
    element: at ? <Menu items={at.items} x={at.x} y={at.y} onClose={() => setAt(undefined)} /> : null,
  }
}

export interface Anchor { left: number; right: number; top: number; bottom: number }
export const anchorOf = (e: { currentTarget: Element }): Anchor => e.currentTarget.getBoundingClientRect()

/** A bubble with an arrow pointing at what it belongs to. */
export function Popover({ at, onClose, children, width = 240, className = '' }: { at: Anchor; onClose: () => void; children: ReactNode; width?: number; className?: string }) {
  const ref = useRef<HTMLDivElement>(null)
  const [pos, setPos] = useState<{ left: number; top: number; arrow: number; above: boolean }>()
  useLayoutEffect(() => {
    const el = ref.current!
    const middle = (at.left + at.right) / 2
    const left = Math.max(8, Math.min(middle - width / 2, innerWidth - width - 8))
    const above = at.bottom + el.offsetHeight + 14 > innerHeight && at.top - el.offsetHeight - 14 > 0
    setPos({ left, above, top: above ? at.top - el.offsetHeight - 10 : at.bottom + 10, arrow: Math.max(18, Math.min(middle - left, width - 18)) })
  }, [at.left, at.right, at.top, at.bottom, width])
  useEffect(() => {
    const close = (e: Event) => { const t = e.target as HTMLElement; if (!ref.current?.contains(t) && !t.closest?.('.menu, .color-panel')) onClose() }
    const key = (e: KeyboardEvent) => { if (e.key === 'Escape' && !document.querySelector('.color-panel')) { e.stopPropagation(); onClose() } }
    addEventListener('pointerdown', close, true); addEventListener('keydown', key, true)
    return () => { removeEventListener('pointerdown', close, true); removeEventListener('keydown', key, true) }
  }, [onClose])
  return createPortal(
    <div className={`popover no-drag ${pos?.above ? 'above' : ''} ${className}`} ref={ref} onPointerDown={e => e.stopPropagation()} onClick={e => e.stopPropagation()}
      style={{ width, left: pos?.left ?? 0, top: pos?.top ?? 0, visibility: pos ? 'visible' : 'hidden', ['--arrow' as string]: `${pos?.arrow ?? 0}px` }}>
      {children}
    </div>, document.body)
}

/** A dialog. Like a sheet on the Mac, only its own buttons and Escape close it. */
export function Sheet({ title, children, onClose, width = 400, footer, className = '' }: { title?: string; children: ReactNode; onClose: () => void; width?: number; footer?: ReactNode; className?: string }) {
  const close = useRef(onClose)
  close.current = onClose
  useEffect(() => {
    const key = (e: KeyboardEvent) => { if (e.key === 'Escape' && !document.querySelector('.color-panel')) close.current() }
    addEventListener('keydown', key)
    return () => removeEventListener('keydown', key)
  }, [])
  return createPortal(
    <div className="scrim">
      <div className={`sheet no-drag ${className}`} style={{ width }} role="dialog" aria-label={title}>
        {title && <h2>{title}</h2>}
        {children}
        {footer && <div className="sheet-footer">{footer}</div>}
      </div>
    </div>, document.body)
}

export function Toggle({ on, onChange, label }: { on: boolean; onChange: (v: boolean) => void; label: string }) {
  return <button className={`switch ${on ? 'on' : ''}`} role="switch" aria-checked={on} aria-label={label} onClick={() => onChange(!on)}><i /></button>
}

export const SWATCHES = ['#111111', '#FFFFFF', '#8C8C8C', '#E0402F', '#F08C1E', '#F5D90A', '#2FA25A', '#2B6BE4', '#8E5CD9', '#E8508B']
export function ColorRow({ selected, onPick }: { selected?: string; onPick: (hex: string) => void }) {
  const value = selected && /^#[0-9a-f]{6}$/i.test(selected) ? selected : '#111111'
  return (
    <div className="color-row">
      {SWATCHES.map(h => <button key={h} className={`dot ${selected?.toUpperCase() === h ? 'on' : ''}`} style={{ background: h }} title={h} aria-label={h} onClick={() => onPick(h)} />)}
      <ColorWell value={value} onPick={onPick} />
    </div>
  )
}
/** The oblong well that opens the colour chooser. */
export function ColorWell({ value, onPick }: { value: string; onPick: (hex: string) => void }) {
  const [at, setAt] = useState<Anchor>()
  return <>
    <button className="well" title={tr('Custom colour')} aria-label={tr('Custom colour')} style={{ background: value }} onClick={e => setAt(at ? undefined : anchorOf(e))} />
    {at && <ColorPanel at={at} value={value} onPick={onPick} onClose={() => setAt(undefined)} />}
  </>
}

export function FloatingBar({ children, className = '' }: { children: ReactNode; className?: string }) {
  // Clicks on the bar must not reach the board underneath.
  return <div className={`floating-bar no-drag ${className}`} onPointerDown={e => e.stopPropagation()} onDoubleClick={e => e.stopPropagation()} onContextMenu={e => { e.preventDefault(); e.stopPropagation() }}>{children}</div>
}
export const BarSep = () => <span className="sep" />
