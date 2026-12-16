import { tr } from '../shared/i18n'
import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { AssetRef, BoardSection, Note, Project, UUID, kindOf, moodboardOf, paletteOf, storyboardOf } from '../shared/model'
import {
  LinkTarget, NoteLink, TargetKind, addNote, blockPrefix, deleteNote, kindNames, linkTarget, linkURL, nextPrefix, noteDate, noteLinks, notePreview,
  noteTags, noteTitle, noteTitled, notesLinkingTo, parseLink, findImages, imageMarkdown, sameLink, sortedNotes, tagRanges, updateNote,
} from '../shared/notes'
import { announce, edit, getState, navigate } from './store'
import { Icon, IconButton, Menu, MenuButton, MenuItem, copyText, divider, getUI, sectionIcon, setUI, useUI } from './ui'
import { reveal, showNotes } from './areaState'
import { assetUrl } from './media'
import { htmlToMarkdown } from './richPaste'
import { selectedProject } from '../shared/model'

/** Starts a note in the open project and shows it. */
/** Writes a note to a .md file, named after its first line. Pictures in it stay as Frames links. */
async function saveMarkdown(n: Note) {
  const name = (noteTitle(n) || tr('New Note')).replace(/[\\/:*?"<>|]+/g, ' ').trim().slice(0, 80) || 'Note'
  const path = await window.studio.saveFile(`${name}.md`, new TextEncoder().encode(n.text).buffer as ArrayBuffer, [{ name: 'Markdown', extensions: ['md'] }])
  if (path) announce(tr('Saved'))
}

export function newNote(text = '') {
  const p = selectedProject(getState().lib)
  if (!p) return
  let id = ''
  edit(l => { const q = l.projects.find(x => x.id === p.id); if (q) id = addNote(q, text) })
  showNotes()
  setUI({ openNote: id })
}

// MARK: Describing and following links

const targetIcon: Record<TargetKind, string> = {
  section: 'grid', image: 'photo', video: 'playRect', text: 'text', swatch: 'swatches', colour: 'swatches', drawing: 'scribble',
  font: 'aa', group: 'dashedRect', frame: 'film', note: 'note',
}
export const kindName = (t: LinkTarget) => tr(kindNames[t.kind])
/** A name to show for it: its own words when it has some, else what it is. */
export function displayTitle(t: LinkTarget): string {
  const words = t.title.trim().split('\n')[0] ?? ''
  if (t.kind === 'frame' && /^\d+$/.test(words)) return tr('Frame {0}', words)
  return words ? words.slice(0, 60) : kindName(t)
}
/** "Image · Moodboard", shown when the pointer rests on a link. */
export function summary(t: LinkTarget): string {
  const shown = displayTitle(t)
  const parts = [t.kind === 'section' ? kindName(t) : shown === kindName(t) ? kindName(t) : `${kindName(t)} “${shown}”`]
  if (t.kind !== 'section' && t.kind !== 'note' && t.sectionName) parts.push(t.sectionName)
  if (t.kind === 'section') parts.push(t.title)
  return parts.join(' · ')
}

const projectNow = (id: UUID) => getState().lib.projects.find(p => p.id === id)

/** Follows a link from a note: to a board element, a section or another note. */
export function openLink(link: NoteLink, projectID: UUID) {
  if (link.kind === 'note') { showNotes(); setUI({ openNote: link.note }); return }
  navigate(l => { const p = l.projects.find(x => x.id === projectID); if (p && p.sections.some(s => s.id === link.section)) { p.selectedSectionID = link.section; if (p.closedSectionIDs) p.closedSectionIDs = p.closedSectionIDs.filter(c => c !== link.section) } })
  reveal(link.section)
  if (link.kind === 'element') setUI({ reveal: link.element })
}

/** The notes part of a board element's menu: start a note about it, copy a link to it, open the notes that link to it. */
export function noteLinkMenu(projectID: UUID, link: NoteLink): MenuItem {
  const project = projectNow(projectID)
  const id = link.kind === 'element' ? link.element : link.kind === 'section' ? link.section : link.note
  // A section link counts only for the section itself.
  const linked = project ? notesLinkingTo(project, id).filter(n => link.kind !== 'element' || noteLinks(n).some(l => sameLink(l, link))) : []
  return { label: tr('Notes'), items: [
    { label: tr('New Note About This'), onClick: () => {
      const target = project && linkTarget(project, link)
      const words = (target ? displayTitle(target) : tr('link')).replace(/]/g, '')
      let noteID = ''
      edit(l => { const p = l.projects.find(x => x.id === projectID); if (p) noteID = addNote(p, `# ${words}\n\n[${words}](${linkURL(link)})\n\n`) })
      showNotes(); setUI({ openNote: noteID })
    } },
    { label: tr('Copy Link for Notes'), onClick: () => { copyText(linkURL(link)); announce(tr('Link copied: select words in a note or a text and paste')) } },
    ...(linked.length ? [divider, ...linked.map(n => ({ label: noteTitle(n) || tr('New Note'), onClick: () => { showNotes(); setUI({ openNote: n.id }) } }))] : []),
  ] }
}

// MARK: Dropping board elements on a note

interface DropTarget {
  el: HTMLElement
  over(x: number, y: number): boolean
  preview(link: NoteLink, title: string, x: number, y: number): void
  clear(): void
  drop(link: NoteLink, title: string, x: number, y: number, picture?: AssetRef): void
}
const dropTargets = new Set<DropTarget>()
let hovered: DropTarget | undefined

/** Lets something dragged on a board be dropped on a note in another area: on selected words it links them, elsewhere it writes the element's name as a link. */
export const noteDrops = {
  /** Follows a drag: says whether it is over a note, and shows there what a drop would do. */
  hover(x: number, y: number, link?: { link: NoteLink; title: string }): boolean {
    const t = [...dropTargets].find(d => d.el.isConnected && d.over(x, y))
    if (hovered && hovered !== t) hovered.clear()
    hovered = t
    if (t && link) t.preview(link.link, link.title, x, y)
    return !!t
  },
  end() { hovered?.clear(); hovered = undefined },
  /** Drops at the pointer. True when a note took it. With a picture, a menu asks for a link or the picture itself. */
  drop(x: number, y: number, link: NoteLink, title: string, picture?: AssetRef): boolean {
    const t = [...dropTargets].find(d => d.el.isConnected && d.over(x, y))
    if (!picture) noteDrops.end()
    if (!t) { noteDrops.end(); return false }
    t.drop(link, title, x, y, picture)
    return true
  },
}

/** Sections dragged from the sidebar and colours from a palette say what they are only when the drag starts. */
let dragging: string | undefined
addEventListener('dragstart', e => { dragging = e.dataTransfer?.getData('text/plain') || undefined })
addEventListener('dragend', () => { dragging = undefined })

/** A section from the sidebar, or a colour from a palette, as a link. */
function dropLink(project: Project, text: string | undefined): { link: NoteLink; title: string } | undefined {
  if (!text) return undefined
  if (text.startsWith('section:')) {
    const s = project.sections.find(x => x.id === text.slice(8))
    return s && { link: { kind: 'section', section: s.id }, title: s.name }
  }
  if (text.startsWith('swatch:')) {
    const id = text.slice(7)
    for (const s of project.sections) for (const c of paletteOf(s)?.categories ?? []) {
      const k = c.colors.find(x => x.id === id)
      if (k) return { link: { kind: 'element', section: s.id, element: id }, title: k.name ?? k.hex }
    }
  }
  return undefined
}

// MARK: The notes area

/** A project's notes: a list and the note being written, side by side when there is room, one at a time when narrow. */
export function NotesArea({ project }: { project: Project }) {
  const root = useRef<HTMLDivElement>(null)
  const [wide, setWide] = useState(true)
  const [selectedID, setSelectedID] = useState<UUID | undefined>(() => sortedNotes(project)[0]?.id)
  const [query, setQuery] = useState('')
  const [tag, setTag] = useState<string>()
  const [showsList, setShowsList] = useState(false)
  const [focusOnLoad, setFocusOnLoad] = useState(false)
  const openNote = useUI(s => s.openNote)
  const selected = project.notes?.find(n => n.id === selectedID)

  useLayoutEffect(() => {
    const el = root.current!
    const measure = () => setWide(el.clientWidth >= 600)
    measure()
    const ro = new ResizeObserver(measure)
    ro.observe(el)
    return () => ro.disconnect()
  }, [])
  useEffect(() => {
    if (!openNote || !project.notes?.some(n => n.id === openNote)) return
    select(openNote, true)
    setUI({ openNote: undefined })
  }, [openNote, project.notes])

  const mutate = (fn: (p: Project) => void, coalesce?: string) => edit(l => { const p = l.projects.find(x => x.id === project.id); if (p) fn(p) }, { coalesce })
  /** Bear's way: a note left without words disappears when another is opened. */
  const dropIfEmpty = (except?: UUID) => {
    const current = projectNow(project.id)?.notes?.find(n => n.id === selectedID)
    if (current && current.id !== except && !current.text.trim()) navigate(l => { const p = l.projects.find(x => x.id === project.id); if (p) deleteNote(p, current.id) })
  }
  const select = (id: UUID, focus = false) => { dropIfEmpty(id); setFocusOnLoad(focus); setSelectedID(id); setShowsList(false) }
  const newNote = () => {
    dropIfEmpty()
    let id = ''
    mutate(p => { id = addNote(p) })
    setQuery(''); setTag(undefined); setFocusOnLoad(true); setSelectedID(id); setShowsList(false)
  }
  const togglePin = (id: UUID) => mutate(p => updateNote(p, id, n => { if (n.pinned) delete n.pinned; else n.pinned = true }))
  const remove = (id: UUID) => {
    const next = sortedNotes(project).find(n => n.id !== id)?.id
    mutate(p => deleteNote(p, id))
    if (selectedID === id) setSelectedID(next)
  }
  const follow = (url: string) => {
    const link = parseLink(url)
    if (link) { openLink(link, project.id); if (link.kind === 'note' && project.notes?.some(n => n.id === link.note)) select(link.note); return }
    if (url.startsWith('frameswiki:')) {
      const title = decodeURIComponent(url.slice(11))
      const found = noteTitled(project, title)
      if (found) { select(found.id); return }
      let id = ''
      mutate(p => { id = addNote(p, `# ${title}\n\n`) })
      setFocusOnLoad(true); setSelectedID(id); setShowsList(false)
      return
    }
    if (url.startsWith('framestag:')) { setTag(decodeURIComponent(url.slice(10))); setShowsList(true); return }
    void window.studio.openExternal(url)
  }

  const words = query.toLowerCase().split(' ').filter(Boolean)
  const filtered = sortedNotes(project).filter(n => (!tag || noteTags(n).some(t => t.toLowerCase() === tag.toLowerCase())) && words.every(w => n.text.toLowerCase().includes(w)))
  const seen = new Set<string>()
  const allTags = sortedNotes(project).flatMap(noteTags).filter(t => !seen.has(t.toLowerCase()) && seen.add(t.toLowerCase())).sort((a, b) => a.localeCompare(b, undefined, { sensitivity: 'base' }))
  const menu = (n: Note): MenuItem[] => [
    { label: n.pinned ? tr('Unpin') : tr('Pin to Top'), onClick: () => togglePin(n.id) },
    { label: tr('Copy as Markdown'), onClick: () => copyText(n.text) },
    { label: tr('Save as Markdown…'), onClick: () => void saveMarkdown(n) },
    divider,
    { label: tr('Delete Note'), danger: true, onClick: () => remove(n.id) },
  ]
  const [rowMenu, setRowMenu] = useState<{ x: number; y: number; items: MenuItem[] }>()

  const list = (
    <div className="notes-list" style={wide ? { width: Math.min(260, (root.current?.clientWidth ?? 800) * 0.34) } : undefined}>
      <div className="notes-search">
        <label className="search-field"><Icon name="search" size={11} />
          <input placeholder={tr('Search notes')} value={query} onChange={e => setQuery(e.target.value)} spellCheck={false} />
          {query && <button onClick={() => setQuery('')} aria-label={tr('Clear')}><Icon name="x" size={9} /></button>}
        </label>
        <IconButton name="compose" title={tr('New note')} size={15} onClick={newNote} />
      </div>
      {allTags.length > 0 && <div className="note-tags">
        {allTags.map(name => {
          const on = tag?.toLowerCase() === name.toLowerCase()
          return <button key={name} className={`tag-chip ${on ? 'sel' : ''}`} onClick={() => setTag(on ? undefined : name)}>#{name}</button>
        })}
      </div>}
      <div className="hairline" />
      {filtered.length === 0
        ? <div className="notes-empty"><Icon name="note" size={26} /><span>{project.notes?.length ? tr('No matching notes') : tr('No notes yet')}</span>{!project.notes?.length && <button className="btn" onClick={newNote}>{tr('New Note')}</button>}</div>
        : <div className="notes-rows">{filtered.map(n => (
          <button key={n.id} className={`note-row ${n.id === selectedID ? 'sel' : ''}`} onClick={() => select(n.id)}
            onContextMenu={e => { e.preventDefault(); setRowMenu({ x: e.clientX, y: e.clientY, items: menu(n) }) }}>
            <span className="note-row-title">{n.pinned && <Icon name="pinFill" size={9} className="accent" />}<b className="ellipsis">{noteTitle(n) || tr('New Note')}</b>{noteLinks(n).length > 0 && <Icon name="link" size={9} />}</span>
            {notePreview(n) && <span className="note-row-preview">{notePreview(n)}</span>}
            <span className="note-row-date">{relative(n.modified)}</span>
          </button>
        ))}</div>}
    </div>
  )

  const page = selected ? (
    <div className="note-page">
      <NoteToolbar key={selected.id} note={selected} wide={wide} back={() => setShowsList(true)} togglePin={() => togglePin(selected.id)} menu={menu(selected)} />
      <div className="hairline" />
      <NoteEditor key={selected.id} project={project} note={selected} focusOnLoad={focusOnLoad} onOpen={follow}
        onChange={text => mutate(p => updateNote(p, selected.id, n => { n.text = text }), `note-${selected.id}`)} />
      <LinkStrip project={project} note={selected} onOpen={l => follow(linkURL(l))} />
    </div>
  ) : (
    <div className="note-page notes-empty"><Icon name="compose" size={26} /><button className="btn" onClick={newNote}>{tr('New Note')}</button></div>
  )

  return (
    <div ref={root} className="notes-area">
      {wide ? <>{list}<div className="vline" />{page}</> : showsList || !selected ? list : page}
      {rowMenu && <Menu items={rowMenu.items} x={rowMenu.x} y={rowMenu.y} onClose={() => setRowMenu(undefined)} />}
    </div>
  )
}

function relative(seconds: number): string {
  const diff = (noteDate(seconds).getTime() - Date.now()) / 1000
  const f = new Intl.RelativeTimeFormat(document.documentElement.lang || undefined, { numeric: 'auto' })
  const units: [Intl.RelativeTimeFormatUnit, number][] = [['year', 31536000], ['month', 2592000], ['week', 604800], ['day', 86400], ['hour', 3600], ['minute', 60]]
  for (const [unit, size] of units) if (Math.abs(diff) >= size) return f.format(Math.round(diff / size), unit)
  return f.format(0, 'minute')
}

/** Lets buttons outside the editor act on it: marks, blocks, the link menu. */
interface EditorCommands { wrap(mark: string): void; toggleBlock(prefix: string): void; showLinkMenu(): void }
let commands: EditorCommands | undefined

function NoteToolbar({ note, wide, back, togglePin, menu }: { note: Note; wide: boolean; back: () => void; togglePin: () => void; menu: MenuItem[] }) {
  const keep = (e: React.MouseEvent) => e.preventDefault() // the editor keeps its selection
  return (
    <div className="note-toolbar" onMouseDown={keep}>
      {!wide && <button className="note-back" onClick={back}><Icon name="left" size={11} />{tr('Notes')}</button>}
      <IconButton name="bold" size={14} title={tr('Bold (Ctrl+B)')} onClick={() => commands?.wrap('**')} />
      <IconButton name="italic" size={14} title={tr('Italic (Ctrl+I)')} onClick={() => commands?.wrap('*')} />
      <IconButton name="strike" size={14} title={tr('Strikethrough (Ctrl+Shift+X)')} onClick={() => commands?.wrap('~~')} />
      <IconButton name="highlight" size={14} title={tr('Highlight (Ctrl+Shift+H)')} onClick={() => commands?.wrap('==')} />
      <MenuButton className="icon-btn" title={tr('Turn the line into a heading, a list or a quote (or type /)')} items={() => blockItems(p => commands?.toggleBlock(p))}><Icon name="heading" size={14} /></MenuButton>
      <IconButton name="checklist" size={14} title={tr('To-do (Ctrl+Shift+L)')} onClick={() => commands?.toggleBlock('- [ ] ')} />
      <div className="push" />
      <button className="link-btn sel" title={tr('Link the selected words to a picture, a group, anything on a board, or another note (Ctrl+K)')} onClick={() => commands?.showLinkMenu()}>
        <Icon name="link" size={12} />{tr('Link')}
      </button>
      <IconButton name={note.pinned ? 'pinFill' : 'pin'} size={14} title={note.pinned ? tr('Unpin') : tr('Pin to Top')} onClick={togglePin} />
      <MenuButton className="icon-btn" title={tr('More')} items={menu.filter(m => m.label !== tr('Pin to Top') && m.label !== tr('Unpin'))}><Icon name="ellipsis" size={14} /></MenuButton>
    </div>
  )
}

const blockItems = (apply: (prefix: string) => void): MenuItem[] => [
  { label: tr('Heading 1'), onClick: () => apply('# ') }, { label: tr('Heading 2'), onClick: () => apply('## ') }, { label: tr('Heading 3'), onClick: () => apply('### ') },
  divider,
  { label: tr('Bulleted List'), onClick: () => apply('- ') }, { label: tr('Numbered List'), onClick: () => apply('1. ') },
  { label: tr('To-do List'), onClick: () => apply('- [ ] ') }, { label: tr('Quote'), onClick: () => apply('> ') },
]

/** What the note links to, as small cards to jump to. */
function LinkStrip({ project, note, onOpen }: { project: Project; note: Note; onOpen: (l: NoteLink) => void }) {
  const seen = new Set<string>()
  const links = noteLinks(note).filter(l => !seen.has(linkURL(l)) && seen.add(linkURL(l)))
  const shown = links.flatMap(l => { const t = linkTarget(project, l); return t ? [{ l, t }] : [] })
  if (!shown.length) return null
  return (
    <div className="link-strip">
      <span className="caption">{tr('Linked')}</span>
      {shown.map(({ l, t }) => (
        <button key={linkURL(l)} className={`link-card ${t.asset ? 'with-picture' : ''}`} title={summary(t)} onClick={() => onOpen(l)}>
          {t.asset ? <img src={assetUrl(t.asset.fileName)} alt="" draggable={false} /> : <Icon name={targetIcon[t.kind]} size={11} />}
          <span className="ellipsis">{displayTitle(t)}</span>
        </button>
      ))}
    </div>
  )
}

// MARK: The editor
//
// Writes Markdown and shows it styled as it is typed, the way Bear does: marks stay in the text, faded, so nothing
// is hidden. Links to the board are shown as their words only and kept as `[words](frames://…)` in the note.
// While editing, the note is its visible text with, for each character, the board link it belongs to, if any.

interface Doc { text: string; links: (string | undefined)[] }
const framesLink = /\[([^\]\n]+)\]\((frames:\/\/[^)\s]+)\)/g

export function toDoc(markdown: string): Doc {
  // Pictures are one character each, carrying the Markdown they are written as.
  let text = '', links: (string | undefined)[] = [], cursor = 0
  for (const img of findImages(markdown)) {
    const part = linkedDoc(markdown.slice(cursor, img.start))
    text += part.text + '\uFFFC'; links.push(...part.links, img.markdown)
    cursor = img.end
  }
  const rest = linkedDoc(markdown.slice(cursor))
  return { text: text + rest.text, links: [...links, ...rest.links] }
}
const isPicture = (href?: string) => !!href && href.startsWith('![')
function linkedDoc(markdown: string): Doc {
  let text = '', links: (string | undefined)[] = [], cursor = 0
  for (const m of markdown.matchAll(framesLink)) {
    if (!parseLink(m[2])) continue
    const before = markdown.slice(cursor, m.index)
    text += before; links.push(...Array(before.length).fill(undefined))
    text += m[1]; links.push(...Array(m[1].length).fill(m[2]))
    cursor = m.index! + m[0].length
  }
  const rest = markdown.slice(cursor)
  return { text: text + rest, links: [...links, ...Array(rest.length).fill(undefined)] }
}
export function toMarkdown(doc: Doc): string {
  let out = '', i = 0
  while (i < doc.text.length) {
    const href = doc.links[i]
    let j = i + 1
    while (j < doc.text.length && doc.links[j] === href) j++
    const piece = doc.text.slice(i, j)
    if (isPicture(href)) { out += [...piece].map(c => (c === '\uFFFC' ? href : c)).join(''); i = j; continue }
    // A link can't hold a line break: each line keeps its own.
    out += href ? piece.split('\n').map(line => { const words = line.replace(/]/g, ''); return words.trim() ? `[${words}](${href})` : line }).join('\n') : piece
    i = j
  }
  return out
}
/** Replaces visible characters a to b with `insert`, which takes the link given, or inside a link's words, that link. */
function replace(doc: Doc, a: number, b: number, insert: string, href?: string | null): Doc {
  const inside = href === undefined && a > 0 && a < doc.text.length && doc.links[a - 1] !== undefined && doc.links[a - 1] === doc.links[b] ? doc.links[a - 1] : undefined
  const link = href === null ? undefined : href ?? (isPicture(inside) ? undefined : inside)
  return {
    text: doc.text.slice(0, a) + insert + doc.text.slice(b),
    links: [...doc.links.slice(0, a), ...[...insert].map(c => (c === '\n' ? undefined : link)), ...doc.links.slice(b)],
  }
}
const setLinks = (doc: Doc, a: number, b: number, href?: string): Doc => ({
  text: doc.text, links: doc.links.map((l, i) => (i >= a && i < b ? (doc.text[i] === '\n' ? undefined : href) : l)),
})
const lineStart = (text: string, at: number) => text.lastIndexOf('\n', at - 1) + 1
const lineEnd = (text: string, at: number) => { const e = text.indexOf('\n', at); return e < 0 ? text.length : e }

const esc = (s: string) => s.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]!)
const bold = /(\*\*|__)(?=\S)(.+?)(?<=\S)\1/g
const italic = /(?<![*\w])\*(?=[^\s*])([^*\n]+?)(?<=\S)\*(?![*\w])|(?<![_\w])_(?=[^\s_])([^_\n]+?)(?<=\S)_(?![_\w])/g
const strike = /~~(?=\S)(.+?)(?<=\S)~~/g
const highlight = /==(?=\S)(.+?)(?<=\S)==/g
const code = /`([^`\n]+)`/g
const wiki = /\[\[([^\]\n]+)\]\]/g
const webLink = /\[([^\]\n]+)\]\((https?:\/\/[^)\s]+)\)/g
const bareURL = /(?<![(\[])\bhttps?:\/\/[^\s)\]]+/g

interface Extra { highlight?: [number, number]; ghost?: { at: number; text: string } }
interface Look { cls: Set<string>; data?: Record<string, string>; title?: string }

/** The note as HTML: one block per line, the marks faded, board links as their words. */
function render(doc: Doc, describe: (href: string) => LinkTarget | undefined, extra: Extra = {}): string {
  const lines = doc.text.split('\n')
  let offset = 0, fence = false
  const html: string[] = []
  for (const line of lines) {
    const start = offset
    offset += line.length + 1
    const looks: Look[] = [...line].map(() => ({ cls: new Set<string>() }))
    const add = (a: number, b: number, c: string) => { for (let i = Math.max(a, 0); i < Math.min(b, line.length); i++) looks[i].cls.add(c) }
    const data = (a: number, b: number, d: Record<string, string>, title?: string) => { for (let i = a; i < b; i++) { looks[i].data = d; if (title) looks[i].title = title } }
    const lineClass: string[] = ['nl']
    let style = ''
    const trimmed = line.trim()
    const codeRanges: [number, number][] = []
    if (trimmed.startsWith('```')) { fence = !fence; lineClass.push('fence'); codeRanges.push([0, line.length]) }
    else if (fence) { lineClass.push('code-block'); codeRanges.push([0, line.length]) }
    else if (trimmed === '---' || trimmed === '***') lineClass.push('hr')
    else {
      const prefix = blockPrefix(line)
      if (prefix) {
        const body = prefix.trim()
        if (body.startsWith('#')) { lineClass.push(`h${Math.min(body.length, 6)}`); add(0, prefix.length, 'hmark'); add(0, prefix.length, 'hm') }
        else {
          style = ` style="padding-left:${prefix.length * 0.62}em;text-indent:-${prefix.length * 0.62}em"`
          if (body === '>') { lineClass.push('quote'); add(0, prefix.length, 'accent') }
          else if (body.startsWith('- [')) {
            add(0, prefix.length, 'mark')
            add(prefix.length - 4, prefix.length - 1, 'box')
            data(prefix.length - 4, prefix.length - 1, { box: String(start + prefix.length - 3) })
            if (body !== '- [ ]') add(prefix.length, line.length, 'done')
          } else add(0, prefix.length, 'bullet')
        }
      }
    }
    const outside = (a: number, b: number) => !codeRanges.some(([x, y]) => a < y && b > x)
    const each = (re: RegExp, body: (m: RegExpMatchArray) => void) => { for (const m of line.matchAll(re)) if (outside(m.index!, m.index! + m[0].length)) body(m) }
    // `hm`: marks hidden away from the caret's line.
    const fadeEnds = (m: RegExpMatchArray, n: number) => {
      for (const [a, b] of [[m.index!, m.index! + n], [m.index! + m[0].length - n, m.index! + m[0].length]]) { add(a, b, 'mark'); add(a, b, 'hm') }
    }
    if (!fence && !lineClass.includes('fence')) {
      each(code, m => { add(m.index!, m.index! + m[0].length, 'code'); fadeEnds(m, 1); codeRanges.push([m.index!, m.index! + m[0].length]) })
      each(bold, m => { add(m.index!, m.index! + m[0].length, 'b'); fadeEnds(m, 2) })
      each(italic, m => { add(m.index!, m.index! + m[0].length, 'i'); fadeEnds(m, 1) })
      each(strike, m => { add(m.index!, m.index! + m[0].length, 's'); fadeEnds(m, 2) })
      each(highlight, m => { add(m.index!, m.index! + m[0].length, 'hl'); fadeEnds(m, 2) })
      each(webLink, m => {
        add(m.index!, m.index! + m[0].length, 'mark')
        const a = m.index! + 1, b = a + m[1].length
        add(m.index!, m.index! + m[0].length, 'hm')
        add(a, b, 'web'); looks.slice(a, b).forEach(l => { l.cls.delete('mark'); l.cls.delete('hm') }); data(a, b, { url: m[2] }, m[2])
      })
      each(bareURL, m => { add(m.index!, m.index! + m[0].length, 'web'); data(m.index!, m.index! + m[0].length, { url: m[0] }) })
      each(wiki, m => { add(m.index!, m.index! + m[0].length, 'wiki'); fadeEnds(m, 2); data(m.index!, m.index! + m[0].length, { url: `frameswiki:${encodeURIComponent(m[1])}` }, tr('Open the note “{0}”', m[1])) })
      for (const [a, b] of tagRanges(line)) if (outside(a, b)) { add(a, b, 'tag'); data(a, b, { url: `framestag:${encodeURIComponent(line.slice(a + 1, b))}` }, tr('Show notes tagged #{0}', line.slice(a + 1, b))) }
    }
    // Links to the board: accent and underlined, or struck through when what they lead to is gone.
    for (let i = 0; i < line.length; i++) {
      const href = doc.links[start + i]
      if (!href) continue
      if (isPicture(href)) { looks[i].cls = new Set(['nimg']); looks[i].data = { picture: href }; continue }
      const target = describe(href)
      looks[i].cls.add(target ? 'flink' : 'flink gone')
      looks[i].data = { href }
      looks[i].title = target ? summary(target) : tr('What this linked to is gone')
    }
    if (extra.highlight) add(extra.highlight[0] - start, extra.highlight[1] - start, 'drop-hl')
    const ghostAt = extra.ghost && extra.ghost.at >= start && extra.ghost.at <= start + line.length ? extra.ghost.at - start : -1
    const ghost = ghostAt >= 0 ? `<span class="ghost" contenteditable="false">${esc(extra.ghost!.text)}</span>` : ''
    let out = ''
    let i = 0
    while (i < line.length) {
      if (i === ghostAt) out += ghost
      const key = (k: number) => `${[...looks[k].cls].sort().join(' ')}|${JSON.stringify(looks[k].data ?? null)}`
      let j = i + 1
      while (j < line.length && j !== ghostAt && key(j) === key(i)) j++
      const l = looks[i]
      const picture = l.data?.picture
      if (picture) {
        const found = findImages(picture)[0]
        const ratio = found?.width && found.height ? `${found.width} / ${found.height}` : '4 / 3'
        const url = found ? assetUrl(found.fileName) : ''
        for (let k = i; k < j; k++) out += `<span class="nimg" data-href="${esc(picture)}" title="${esc(found?.caption ?? '')}" style="aspect-ratio:${ratio};background-image:url('${esc(url)}')">${esc(line[k])}</span>`
        i = j
        continue
      }
      const attrs = [l.cls.size ? ` class="${[...l.cls].join(' ')}"` : '', ...Object.entries(l.data ?? {}).map(([k, v]) => ` data-${k}="${esc(v)}"`), l.title ? ` title="${esc(l.title)}"` : '']
      out += attrs.join('') ? `<span${attrs.join('')}>${esc(line.slice(i, j))}</span>` : esc(line.slice(i, j))
      i = j
    }
    if (ghostAt === line.length) out += ghost
    html.push(`<div class="${lineClass.join(' ')}"${style}>${out || '<br>'}</div>`)
  }
  return html.join('')
}

/** The visible text of the editor and its board links, read back from the page after typing the browser handled itself. */
function readDOM(root: HTMLElement): Doc {
  let text = '', links: (string | undefined)[] = []
  const walk = (node: Node, href?: string) => {
    for (const child of node.childNodes) {
      if (child.nodeType === Node.TEXT_NODE) {
        const t = (child.textContent ?? '').replace(/ /g, ' ')
        text += t; links.push(...Array(t.length).fill(href))
      } else if (child instanceof HTMLElement) {
        if (child.classList.contains('ghost')) continue
        if (child.tagName === 'BR') { if (child.nextSibling) { text += '\n'; links.push(undefined) } continue }
        if (child.tagName === 'DIV' || child.tagName === 'P') { if (text.length && !text.endsWith('\n')) { text += '\n'; links.push(undefined) } }
        walk(child, child.dataset.href ?? href)
      }
    }
  }
  const blocks = [...root.childNodes]
  blocks.forEach((b, k) => {
    if (k > 0) { text += '\n'; links.push(undefined) }
    if (b.nodeType === Node.TEXT_NODE) { const t = (b.textContent ?? '').replace(/ /g, ' '); text += t; links.push(...Array(t.length).fill(undefined)) } else walk(b)
  })
  return { text, links }
}

/** Where a point in the page is, counted in visible characters. */
function offsetOf(root: HTMLElement, node: Node, offset: number): number {
  let total = 0
  for (const line of root.children) {
    if (line === node || line.contains(node)) {
      const r = document.createRange()
      r.setStart(line, 0)
      try { r.setEnd(node, offset) } catch { return total }
      const part = r.cloneContents()
      part.querySelectorAll('.ghost').forEach(g => g.remove())
      return total + (part.textContent ?? '').length
    }
    total += lineLength(line) + 1
  }
  if (node === root) return [...root.children].slice(0, offset).reduce((t, l) => t + lineLength(l) + 1, 0) - (offset ? 1 : 0)
  return total
}
const lineLength = (line: Element) => { let n = (line.textContent ?? '').length; line.querySelectorAll('.ghost').forEach(g => { n -= (g.textContent ?? '').length }); return n }

function pointAt(root: HTMLElement, at: number): [Node, number] {
  let left = at
  for (const line of root.children) {
    const n = lineLength(line)
    if (left <= n) {
      const walker = document.createTreeWalker(line, NodeFilter.SHOW_TEXT, { acceptNode: t => (t.parentElement?.closest('.ghost') ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT) })
      let last: Text | undefined
      for (let t = walker.nextNode() as Text | null; t; t = walker.nextNode() as Text | null) {
        if (left <= t.length) return [t, left]
        left -= t.length; last = t
      }
      return last ? [last, last.length] : [line, 0]
    }
    left -= n + 1
  }
  const lastLine = root.lastElementChild
  return lastLine ? [lastLine, lastLine.childNodes.length] : [root, 0]
}

function NoteEditor({ project, note, focusOnLoad, onChange, onOpen }: {
  project: Project; note: Note; focusOnLoad: boolean; onChange: (markdown: string) => void; onOpen: (url: string) => void
}) {
  const root = useRef<HTMLDivElement>(null)
  const doc = useRef<Doc>(toDoc(note.text))
  const sent = useRef(note.text)
  const history = useRef<{ past: { doc: Doc; at: number }[]; future: { doc: Doc; at: number }[]; last: number }>({ past: [], future: [], last: 0 })
  const kept = useRef<[number, number]>([0, 0])
  const preview = useRef<Extra & { key?: string }>({})
  const composing = useRef(false)
  const [popup, setPopup] = useState<{ x: number; y: number; items: MenuItem[] }>()
  const live = useRef({ project, onChange, onOpen })
  live.current = { project, onChange, onOpen }

  const describe = (href: string) => { const l = parseLink(href); return l ? linkTarget(live.current.project, l) : undefined }
  const draw = (extra: Extra = {}) => { root.current!.innerHTML = render(doc.current, describe, extra); markCaret() }
  /** The lines the caret or selection is on show their marks; the others hide them. */
  const markCaret = () => {
    const el = root.current
    if (!el) return
    const focused = document.activeElement === el
    const [a, b] = focused ? selection() : [-1, -1]
    const t = doc.current.text
    const first = a < 0 ? -1 : t.slice(0, a).split('\n').length - 1, last = b < 0 ? -1 : t.slice(0, b).split('\n').length - 1
    ;[...el.children].forEach((line, i) => line.classList.toggle('caret', i >= first && i <= last))
  }
  useEffect(() => {
    const changed = () => markCaret()
    document.addEventListener('selectionchange', changed)
    return () => document.removeEventListener('selectionchange', changed)
  }, [])
  const selection = (): [number, number] => {
    const s = getSelection(), el = root.current!
    if (!s?.rangeCount || !el.contains(s.anchorNode)) return kept.current
    const r = s.getRangeAt(0)
    const a = offsetOf(el, r.startContainer, r.startOffset), b = offsetOf(el, r.endContainer, r.endOffset)
    return [Math.min(a, b), Math.max(a, b)]
  }
  const select = (a: number, b = a) => {
    const el = root.current!
    const s = getSelection()
    if (!s) return
    const [n1, o1] = pointAt(el, a), [n2, o2] = pointAt(el, b)
    const r = document.createRange()
    r.setStart(n1, o1); r.setEnd(n2, o2)
    s.removeAllRanges(); s.addRange(r)
    kept.current = [a, b]
    markCaret()
  }
  /** Changes the note: redraws it, puts the selection back, keeps a step to undo, and saves. */
  const commit = (next: Doc, a: number, b = a, step = false) => {
    const h = history.current, now = Date.now()
    if (step || now - h.last > 1200 || !h.past.length) h.past.push({ doc: doc.current, at: kept.current[0] })
    if (h.past.length > 200) h.past.shift()
    h.future = []
    h.last = now
    doc.current = next
    draw(preview.current)
    if (document.activeElement === root.current) select(a, b); else kept.current = [a, b]
    const markdown = toMarkdown(next)
    sent.current = markdown
    live.current.onChange(markdown)
  }
  const restore = (from: 'past' | 'future') => {
    const h = history.current
    const entry = h[from].pop()
    if (!entry) return
    h[from === 'past' ? 'future' : 'past'].push({ doc: doc.current, at: selection()[0] })
    doc.current = entry.doc
    draw()
    select(Math.min(entry.at, entry.doc.text.length))
    const markdown = toMarkdown(entry.doc)
    sent.current = markdown
    live.current.onChange(markdown)
    h.last = 0
  }

  // MARK: Editing commands

  const insert = (text: string, href?: string | null) => { const [a, b] = selection(); commit(replace(doc.current, a, b, text, href), a + text.length) }
  /** Puts marks around the selection, or takes them off when they are there. */
  const wrap = (mark: string) => {
    const [a, b] = selection(), t = doc.current.text, m = mark.length
    if (a >= m && t.slice(a - m, a) === mark && t.slice(b, b + m) === mark) {
      let d = replace(doc.current, b, b + m, '', null)
      d = replace(d, a - m, a, '', null)
      commit(d, a - m, b - m, true); return
    }
    let d = replace(doc.current, b, b, mark, null)
    d = replace(d, a, a, mark, null)
    commit(d, a + m, b + m, true)
  }
  /** Adds a block mark to the start of the line, or removes it. */
  const toggleBlock = (prefix: string) => {
    const [a] = selection(), t = doc.current.text
    const start = lineStart(t, a)
    if (t.slice(start).startsWith(prefix)) commit(replace(doc.current, start, start + prefix.length, '', null), Math.max(start, a - prefix.length), undefined, true)
    else commit(replace(doc.current, start, start, prefix, null), a + prefix.length, undefined, true)
  }
  /** The target's name as a link, kept apart from the words around it by a space outside the link. */
  const linkWords = (at: number, title: string) => {
    const t = doc.current.text
    const space = (i: number) => i < 0 || i >= t.length || /\s/.test(t[i])
    const before = space(at - 1) ? '' : ' '
    const after = space(at) || /[.,;:!?)\]}'"’”»]/.test(t[at] ?? '') ? '' : ' '
    return { before, words: title || tr('link'), after }
  }
  /** Links the selected words, or writes the target's name as a link when nothing is selected. */
  const insertLink = (link: NoteLink, title: string, range = selection()) => {
    const [a, b] = range, href = linkURL(link)
    if (b > a) { commit(setLinks(doc.current, a, b, href), a, b, true); return }
    const { before, words, after } = linkWords(a, title)
    let d = replace(doc.current, a, a, before + words + after, null)
    d = setLinks(d, a + before.length, a + before.length + words.length, href)
    commit(d, a + before.length + words.length + after.length, undefined, true)
  }
  /** Puts a picture from the library on its own line. */
  const insertPicture = (asset: AssetRef, caption: string, range = selection()) => {
    const at = range[1], t = doc.current.text
    const before = at === 0 || t[at - 1] === '\n' ? '' : '\n'
    const after = t[at] === '\n' ? '' : '\n'
    let d = replace(doc.current, at, at, before + '\uFFFC' + after, null)
    d = { text: d.text, links: d.links.map((l, i) => (i === at + before.length ? imageMarkdown(asset, caption) : l)) }
    commit(d, at + before.length + 1 + after.length, undefined, true)
  }
  const removeLink = () => {
    let [a, b] = selection()
    const l = doc.current.links
    const href = l[a] ?? l[a - 1]
    if (a === b && href) { while (a > 0 && l[a - 1] === href) a--; while (b < l.length && l[b] === href) b++ }
    commit(setLinks(doc.current, a, b, undefined), a, b, true)
  }

  /** The menu under the selection or the caret. */
  const popUp = (items: MenuItem[]) => {
    const s = getSelection()
    let rect = s?.rangeCount ? s.getRangeAt(0).getBoundingClientRect() : undefined
    if (!rect || (!rect.width && !rect.height)) {
      const [a] = selection()
      const [node] = pointAt(root.current!, a)
      rect = (node instanceof Element ? node : node.parentElement!).getBoundingClientRect()
    }
    setPopup({ x: rect.left, y: rect.bottom + 4, items })
  }
  const showLinkMenu = () => {
    const range = selection()
    const choices = linkChoices(live.current.project, note.id, (link, title) => insertLink(link, title, range))
    const linked = range[1] > range[0] ? doc.current.links.slice(range[0], range[1]).some(Boolean) : !!doc.current.links[range[0]] && !!doc.current.links[range[0] - 1]
    popUp([...(linked ? [{ label: tr('Remove Link'), icon: 'link', onClick: removeLink }, divider] : []), ...choices])
  }
  /** The "/" menu, as in Notion: turns the line into a heading, a list, a quote… */
  const showBlockMenu = () => {
    const slash = selection()[0] - 1
    const replaceSlash = (text: string, block: boolean, caret?: number) => {
      const t = doc.current.text
      if (t[slash] !== '/') return
      let a = slash
      if (block) {
        // A block mark replaces the whole start of the line: "/", or "- /" typed in a list.
        const start = lineStart(t, slash), before = t.slice(start, slash)
        if (!before.trim() || blockPrefix(before) === before) a = start
      }
      commit(replace(doc.current, a, slash + 1, text, null), a + (caret ?? text.length), undefined, true)
    }
    popUp([
      ...blockItems(p => replaceSlash(p, true)).filter(i => !i.divider),
      { label: tr('Code Block'), onClick: () => replaceSlash('```\n\n```', true, 4) },
      { label: tr('Divider'), onClick: () => replaceSlash('---\n', true) },
      divider,
      { label: tr('Link to the Board…'), icon: 'link', onClick: () => { replaceSlash('', false); setTimeout(showLinkMenu) } },
    ])
  }
  const tick = (box: number) => {
    const t = doc.current.text
    const ticked = t[box] !== ' '
    const [a, b] = selection()
    commit(replace(doc.current, box, box + 1, ticked ? ' ' : 'x', null), a, b, true)
  }

  // MARK: Setting up, and changes from outside (undo, another area)

  useLayoutEffect(() => {
    draw()
    if (focusOnLoad) { root.current!.focus(); select(doc.current.text.length) }
  }, [])
  useEffect(() => {
    if (note.text === sent.current) return
    sent.current = note.text
    doc.current = toDoc(note.text)
    const [a, b] = selection()
    draw()
    if (document.activeElement === root.current) select(Math.min(a, doc.current.text.length), Math.min(b, doc.current.text.length))
  }, [note.text])
  // Links show the current names of what they point to.
  useEffect(() => {
    if (preview.current.ghost) return
    // Redrawing replaces the page, so the caret is put back where it was.
    const focused = document.activeElement === root.current
    const [a, b] = focused ? selection() : kept.current
    draw(preview.current)
    if (focused) select(Math.min(a, doc.current.text.length), Math.min(b, doc.current.text.length))
  }, [project])
  useEffect(() => {
    const own: EditorCommands = { wrap, toggleBlock, showLinkMenu }
    commands = own
    return () => { if (commands === own) commands = undefined }
  })

  // Dropping on the note: the selected words lit up, or the link written in faded where it would go.
  useEffect(() => {
    const el = root.current!
    const rangeAt = (x: number, y: number): [number, number] => {
      const [a, b] = kept.current
      if (b > a) return [a, b]
      const caret = document.caretRangeFromPoint?.(x, y)
      if (!caret || !el.contains(caret.startContainer)) return [doc.current.text.length, doc.current.text.length]
      const at = offsetOf(el, caret.startContainer, caret.startOffset)
      return [at, at]
    }
    const target: DropTarget = {
      el,
      over: (x, y) => { const r = el.closest('.note-page')!.getBoundingClientRect(); return x >= r.left && x <= r.right && y >= r.top && y <= r.bottom },
      preview: (_link, title, x, y) => {
        const [a, b] = rangeAt(x, y)
        if (b > a) {
          const key = `hl|${a}|${b}`
          if (preview.current.key !== key) { preview.current = { key, highlight: [a, b] }; draw(preview.current) }
          return
        }
        const { before, words, after } = linkWords(a, title)
        const key = `${a}|${title}`
        if (preview.current.key !== key) { preview.current = { key, ghost: { at: a, text: before + words + after } }; draw(preview.current) }
      },
      clear: () => { if (preview.current.key) { preview.current = {}; draw() } },
      drop: (link, title, x, y, picture) => {
        const range = rangeAt(x, y)
        const place = (put: () => void) => {
          preview.current = {}
          hovered = undefined
          draw()
          el.focus()
          select(range[0], range[1])
          put()
        }
        if (!picture) { place(() => insertLink(link, title, range)); return }
        // The preview stays while the menu is open, so it is clear where the drop goes.
        setPopup({ x, y, items: [
          { label: tr('Insert a Link'), icon: 'link', onClick: () => place(() => insertLink(link, title, range)) },
          { label: picture.duration !== undefined ? tr('Insert the Video’s Picture') : tr('Insert the Picture'), icon: 'photo', onClick: () => place(() => insertPicture(picture, title, range)) },
        ] })
      },
    }
    dropTargets.add(target)
    return () => { dropTargets.delete(target); if (hovered === target) hovered = undefined }
  }, [])

  // MARK: Typing

  const onBeforeInput = (e: React.FormEvent<HTMLDivElement>) => {
    const ev = e.nativeEvent as InputEvent
    if (composing.current || ev.isComposing) return
    const [a, b] = selection(), t = doc.current.text
    const del = (from: number, to: number) => { e.preventDefault(); if (to > from) commit(replace(doc.current, from, to, '', null), from) }
    switch (ev.inputType) {
      case 'insertText': {
        e.preventDefault()
        const text = ev.data ?? ''
        commit(replace(doc.current, a, b, text), a + text.length, undefined, /\s/.test(text))
        if (text === '/') {
          const before = t.slice(lineStart(t, a), a)
          if (!before.trim() || before.endsWith(' ')) setTimeout(showBlockMenu)
        }
        return
      }
      case 'insertParagraph': case 'insertLineBreak': {
        e.preventDefault()
        // Return continues a list; on an empty item it ends the list.
        const start = lineStart(t, a), head = t.slice(start, a), prefix = a === b ? blockPrefix(head) : undefined
        if (ev.inputType === 'insertParagraph' && prefix && !prefix.trim().startsWith('#')) {
          const rest = t.slice(a, lineEnd(t, a)).trim()
          if (head === prefix && !rest) { commit(replace(doc.current, start, start + prefix.length, '', null), start, undefined, true); return }
          const next = nextPrefix(prefix)
          commit(replace(doc.current, a, b, '\n' + next, null), a + 1 + next.length, undefined, true)
          return
        }
        commit(replace(doc.current, a, b, '\n', null), a + 1, undefined, true)
        return
      }
      case 'deleteContentBackward': return del(a === b ? Math.max(a - 1, 0) : a, b)
      case 'deleteContentForward': return del(a, a === b ? Math.min(b + 1, t.length) : b)
      case 'deleteWordBackward': { if (a !== b) return del(a, b); let i = a; while (i > 0 && /\s/.test(t[i - 1]) && t[i - 1] !== '\n') i--; while (i > 0 && !/\s/.test(t[i - 1])) i--; return del(i === a ? a - 1 : i, a) }
      case 'deleteWordForward': { if (a !== b) return del(a, b); let i = b; while (i < t.length && /\s/.test(t[i]) && t[i] !== '\n') i++; while (i < t.length && !/\s/.test(t[i])) i++; return del(b, i === b ? b + 1 : i) }
      case 'deleteSoftLineBackward': case 'deleteHardLineBackward': return del(a === b ? lineStart(t, a) : a, b)
      case 'deleteByCut': return del(a, b)
      case 'insertFromPaste': case 'insertFromDrop': case 'historyUndo': case 'historyRedo': case 'formatBold': case 'formatItalic': case 'formatUnderline':
        e.preventDefault(); return
    }
  }
  /** Anything the browser changed by itself (accents typed with dead keys, spelling corrections) is read back. */
  const onInput = () => {
    if (composing.current) return
    const [a, b] = selection()
    commit(readDOM(root.current!), a, b)
  }
  const onKeyDown = (e: React.KeyboardEvent) => {
    const mod = e.ctrlKey || e.metaKey, k = e.key.toLowerCase()
    // Ctrl+Shift+V pastes the words without their look.
    if (mod && e.shiftKey && k === 'v') { pastePlain(); return }
    if (mod && !e.altKey) {
      if (!e.shiftKey && k === 'b') { e.preventDefault(); wrap('**') }
      else if (!e.shiftKey && k === 'i') { e.preventDefault(); wrap('*') }
      else if (!e.shiftKey && k === 'k') { e.preventDefault(); showLinkMenu() }
      else if (e.shiftKey && k === 'x') { e.preventDefault(); wrap('~~') }
      else if (e.shiftKey && k === 'h') { e.preventDefault(); wrap('==') }
      else if (e.shiftKey && k === 'c') { e.preventDefault(); wrap('`') }
      else if (e.shiftKey && k === 'l') { e.preventDefault(); toggleBlock('- [ ] ') }
      else if (k === 'z') { e.preventDefault(); restore(e.shiftKey ? 'future' : 'past') }
      else if (k === 'y') { e.preventDefault(); restore('future') }
      else if (k === 'u') e.preventDefault()
      return
    }
    if (k === 'tab') {
      e.preventDefault()
      // Tab moves a list item in; Shift-Tab moves it out.
      const [a] = selection(), t = doc.current.text, start = lineStart(t, a), line = t.slice(start, lineEnd(t, a))
      const list = blockPrefix(line) && !line.startsWith('#') && !line.startsWith('>')
      if (!list) { if (!e.shiftKey) insert('\t', null); return }
      if (!e.shiftKey) { commit(replace(doc.current, start, start, '    ', null), a + 4, undefined, true); return }
      const spaces = /^ {0,4}/.exec(line)![0].length
      if (spaces) commit(replace(doc.current, start, start + spaces, '', null), Math.max(start, a - spaces), undefined, true)
    }
    e.stopPropagation()
  }
  /** The next paste leaves the look of copied text behind. */
  const plainNext = useRef(false)
  const pastePlain = () => { plainNext.current = true; window.setTimeout(() => { plainNext.current = false }, 800) }
  const onPaste = (e: React.ClipboardEvent) => {
    e.preventDefault()
    const plain = plainNext.current
    plainNext.current = false
    const text = e.clipboardData.getData('text/plain')
    const [a, b] = selection(), trimmed = text.trim()
    const link = parseLink(trimmed)
    // Pasting a Frames link over selected words links them; a web address makes them a web link.
    if (b > a && link) { commit(setLinks(doc.current, a, b, linkURL(link)), a, b, true); return }
    if (b > a && /^https?:\/\/\S+$/.test(trimmed)) {
      const words = doc.current.text.slice(a, b)
      const md = `[${words}](${trimmed})`
      commit(replace(doc.current, a, b, md, null), a + md.length, undefined, true); return
    }
    if (link) { const target = linkTarget(live.current.project, link); insertLink(link, target ? displayTitle(target) : '', [a, b]); return }
    // Styled text keeps its look, written as Markdown: headings, bold, italic, links, lists.
    const html = plain ? '' : e.clipboardData.getData('text/html')
    const markdown = html ? htmlToMarkdown(html) : ''
    if (markdown) { commit(replace(doc.current, a, b, markdown, null), a + markdown.length, undefined, true); return }
    commit(replace(doc.current, a, b, text.replace(/\r\n?/g, '\n'), null), a + text.replace(/\r\n?/g, '\n').length, undefined, true)
  }
  const onCopy = (e: React.ClipboardEvent, cut = false) => {
    const [a, b] = selection()
    if (b <= a) return
    e.preventDefault()
    const part = { text: doc.current.text.slice(a, b), links: doc.current.links.slice(a, b) }
    e.clipboardData.setData('text/plain', toMarkdown(part))
    if (cut) commit(replace(doc.current, a, b, '', null), a, undefined, true)
  }
  const onClick = (e: React.MouseEvent) => {
    const el = e.target as HTMLElement
    const s = getSelection()
    if (s && !s.isCollapsed) return
    const box = el.closest<HTMLElement>('[data-box]')
    if (box) { e.preventDefault(); tick(Number(box.dataset.box)); return }
    const href = el.closest<HTMLElement>('[data-href]')?.dataset.href ?? el.closest<HTMLElement>('[data-url]')?.dataset.url
    if (isPicture(href)) return
    if (href) { e.preventDefault(); live.current.onOpen(href) }
  }
  const onDragOver = (e: React.DragEvent) => {
    const found = dropLink(live.current.project, dragging)
    if (!found) return
    e.preventDefault()
    e.dataTransfer.dropEffect = 'link'
    noteDrops.hover(e.clientX, e.clientY, found)
  }
  const onDrop = (e: React.DragEvent) => {
    e.preventDefault()
    const found = dropLink(live.current.project, e.dataTransfer.getData('text/plain') || dragging)
    if (found) noteDrops.drop(e.clientX, e.clientY, found.link, found.title); else noteDrops.end()
  }

  return <>
    <div ref={root} className="note-editor" contentEditable suppressContentEditableWarning spellCheck role="textbox" aria-multiline aria-label={tr('Note')}
      data-placeholder={tr('Start writing… Type / for blocks, Ctrl+K to link, or drop anything from a board.')}
      onBeforeInput={onBeforeInput} onInput={onInput} onKeyDown={onKeyDown} onPaste={onPaste} onCopy={e => onCopy(e)} onCut={e => onCopy(e, true)}
      onContextMenu={e => {
        e.preventDefault()
        const [a, b] = selection(), run = (command: 'cut' | 'copy' | 'paste' | 'pasteAndMatchStyle') => () => { root.current?.focus(); window.studio.editCommand(command) }
        setPopup({ x: e.clientX, y: e.clientY, items: [
          { label: tr('Cut'), disabled: b <= a, onClick: run('cut') },
          { label: tr('Copy'), disabled: b <= a, onClick: run('copy') },
          { label: tr('Paste with Formatting'), onClick: run('paste') },
          { label: tr('Paste without Formatting'), onClick: () => { pastePlain(); run('pasteAndMatchStyle')() } },
        ] })
      }}
      onClick={onClick} onDragOver={onDragOver} onDragLeave={() => noteDrops.end()} onDrop={onDrop}
      onCompositionStart={() => { composing.current = true }} onCompositionEnd={() => { composing.current = false; onInput() }}
      onBlur={() => { kept.current = selection(); window.setTimeout(markCaret) }} onKeyUp={() => { kept.current = selection() }} onMouseUp={() => { kept.current = selection() }} />
    {popup && <Menu items={popup.items} x={popup.x} y={popup.y} onClose={() => { setPopup(undefined); if (preview.current.key) { preview.current = {}; draw() } root.current?.focus() }} />}
  </>
}

// MARK: The link menu

/** Groups first, then single elements. */
function elementLinks(section: BoardSection): NoteLink[] {
  const mood = moodboardOf(section), board = storyboardOf(section), palette = paletteOf(section)
  const at = (element: UUID): NoteLink => ({ kind: 'element', section: section.id, element })
  if (mood) {
    const groups: UUID[] = []
    for (const i of mood.items) if (i.groupID && !groups.includes(i.groupID)) groups.push(i.groupID)
    return [...groups.map(at), ...[...mood.items].reverse().map(i => at(i.id))]
  }
  if (board) return board.frames.map(f => at(f.id))
  if (palette) return palette.categories.flatMap(c => c.colors).map(k => at(k.id))
  return []
}

function linkChoices(project: Project, noteID: UUID, pick: (link: NoteLink, title: string) => void): MenuItem[] {
  const out: MenuItem[] = []
  const choice = (link: NoteLink, label?: string): MenuItem | undefined => {
    const t = linkTarget(project, link)
    return t && { label: label ?? displayTitle(t), icon: targetIcon[t.kind], onClick: () => pick(link, displayTitle(t)) }
  }
  // What is selected on a board of this project, as one link: the element, or its group.
  const picked = getUI().boardSelection
  const pickedSection = picked?.project === project.id ? project.sections.find(s => s.id === picked.section) : undefined
  if (picked && pickedSection && picked.ids.length) {
    let element = picked.ids[0]
    const mood = moodboardOf(pickedSection)
    if (picked.ids.length > 1 && mood) {
      const groups = new Set(picked.ids.map(id => mood.items.find(i => i.id === id)?.groupID))
      const only = groups.size === 1 ? [...groups][0] : undefined
      if (only) element = only
    }
    const link: NoteLink = { kind: 'element', section: pickedSection.id, element }
    const t = linkTarget(project, link)
    const c = t && choice(link, `${displayTitle(t)} — ${pickedSection.name}`)
    if (c) out.push({ label: tr('Selected on the Board'), disabled: true }, c, { label: tr('Sections'), disabled: true })
  }
  for (const section of project.sections) {
    const children = elementLinks(section).slice(0, 150).flatMap(l => { const c = choice(l); return c ? [c] : [] })
    out.push({ label: section.name, icon: sectionIcon[kindOf(section)], items: [
      { label: tr('The Whole Section'), icon: sectionIcon[kindOf(section)], onClick: () => pick({ kind: 'section', section: section.id }, section.name) },
      ...(children.length ? [divider, ...children] : []),
    ] })
  }
  const others = sortedNotes(project).filter(n => n.id !== noteID)
  if (others.length) out.push(
    { label: tr('Notes'), disabled: true },
    { label: tr('Another Note'), icon: 'note', items: others.slice(0, 100).map(n => ({ label: noteTitle(n) || tr('New Note'), icon: 'note', onClick: () => pick({ kind: 'note', note: n.id }, noteTitle(n)) })) },
  )
  return out
}

/** What words in a board text can link to: anything on the same board, the other sections and what is in them, and notes. */
export function boardTextLinkChoices(project: Project, sectionID: UUID, itemID: UUID, pick: (link: NoteLink) => void): MenuItem[] {
  const choice = (link: NoteLink): MenuItem[] => {
    const t = linkTarget(project, link)
    return t ? [{ label: displayTitle(t), icon: targetIcon[t.kind], onClick: () => pick(link) }] : []
  }
  const out: MenuItem[] = []
  const own = project.sections.find(s => s.id === sectionID)
  const here = own ? elementLinks(own).filter(l => l.kind !== 'element' || l.element !== itemID).slice(0, 150).flatMap(choice) : []
  if (here.length) out.push({ label: tr('On This Board'), disabled: true }, ...here)
  const others = project.sections.filter(s => s.id !== sectionID)
  const notes = sortedNotes(project)
  if (others.length || notes.length) out.push(divider)
  for (const section of others) {
    const children = elementLinks(section).slice(0, 150).flatMap(choice)
    out.push({ label: section.name, icon: sectionIcon[kindOf(section)], items: [
      { label: tr('The Whole Section'), icon: sectionIcon[kindOf(section)], onClick: () => pick({ kind: 'section', section: section.id }) },
      ...(children.length ? [divider, ...children] : []),
    ] })
  }
  if (notes.length) out.push({ label: tr('Notes'), icon: 'note', items: notes.slice(0, 100).map(n => ({ label: noteTitle(n) || tr('New Note'), icon: 'note', onClick: () => pick({ kind: 'note', note: n.id }) })) })
  return out
}
