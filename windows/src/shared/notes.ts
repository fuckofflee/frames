// Notes kept with a project, and the links in them to boards. Mirrors FramesCore/Notes.swift.
import { plainBoardText } from './boardText'
import { AssetRef, Note, Project, UUID, isVideo, moodboardOf, paletteOf, storyboardOf, uuid } from './model'

/** Seconds since 1 January 2001, the way Swift writes a date. */
export const noteNow = () => Date.now() / 1000 - 978307200
export const noteDate = (seconds: number) => new Date((seconds + 978307200) * 1000)

/** Where a link in a note leads: a section, something in one, or another note. */
export type NoteLink =
  | { kind: 'section'; section: UUID }
  | { kind: 'element'; section: UUID; element: UUID }
  | { kind: 'note'; note: UUID }

export const linkScheme = 'frames'
export function linkURL(l: NoteLink): string {
  switch (l.kind) {
    case 'section': return `frames://section/${l.section}`
    case 'element': return `frames://element/${l.section}/${l.element}`
    default: return `frames://note/${l.note}`
  }
}
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
export function parseLink(url: string): NoteLink | undefined {
  const m = /^frames:\/\/([a-z]+)((?:\/[^/\s]+)*)\/?$/i.exec(url.trim())
  if (!m) return undefined
  const ids = m[2].split('/').filter(Boolean).filter(x => uuidPattern.test(x)).map(x => x.toUpperCase())
  const host = m[1].toLowerCase()
  if (host === 'section' && ids.length === 1) return { kind: 'section', section: ids[0] }
  if (host === 'element' && ids.length === 2) return { kind: 'element', section: ids[0], element: ids[1] }
  if (host === 'note' && ids.length === 1) return { kind: 'note', note: ids[0] }
  return undefined
}
export const sameLink = (a: NoteLink, b: NoteLink) => linkURL(a) === linkURL(b)

// MARK: Markdown

export interface FoundLink { start: number; end: number; text: string; url: string; link: NoteLink }
const linkPattern = /\[([^\]\n]+)\]\((frames:\/\/[^)\s]+)\)/g
const tagPattern = /(?<![\p{L}\p{N}_#/&])#([\p{L}_][\p{L}\p{N}_/-]*)/gu

/** Links to Frames itself written as `[words](frames://…)`. */
export function findLinks(text: string): FoundLink[] {
  const out: FoundLink[] = []
  for (const m of text.matchAll(linkPattern)) {
    const link = parseLink(m[2])
    if (link) out.push({ start: m.index!, end: m.index! + m[0].length, text: m[1], url: m[2], link })
  }
  return out
}

/** A picture from the library shown in a note: `![caption](frames-asset:<file> "<width>x<height>")`. */
export const imageScheme = 'frames-asset'
export const imagePattern = /!\[([^\]\n]*)\]\(frames-asset:([A-Za-z0-9][A-Za-z0-9._-]*)(?: "(\d+)x(\d+)")?\)/g
export interface FoundImage { start: number; end: number; markdown: string; caption: string; fileName: string; width?: number; height?: number }
export function findImages(text: string): FoundImage[] {
  if (!text.includes(imageScheme)) return []
  return [...text.matchAll(imagePattern)].map(m => ({
    start: m.index!, end: m.index! + m[0].length, markdown: m[0], caption: m[1], fileName: m[2],
    width: m[3] ? Number(m[3]) : undefined, height: m[4] ? Number(m[4]) : undefined,
  }))
}
/** How a picture is written in a note. */
export const imageMarkdown = (asset: { fileName: string; pixelWidth: number; pixelHeight: number }, caption: string) =>
  `![${caption.replace(/]/g, '').replace(/\n/g, ' ')}](${imageScheme}:${asset.fileName} "${asset.pixelWidth}x${asset.pixelHeight}")`
export const noteAssetNames = (n: Note) => findImages(n.text).map(i => i.fileName)

/** "#FFAA00" is a colour, not a tag. */
const isColour = (word: string) => (word.length === 3 || word.length === 6) && /^[0-9a-f]+$/i.test(word)

/** `#tags`, as in Bear: a hash followed by a word, not a heading's "# ". */
export function tagsIn(text: string): string[] {
  const seen = new Set<string>(), out: string[] = []
  for (const m of text.matchAll(tagPattern)) {
    const tag = m[1].replace(/^[/-]+|[/-]+$/g, '')
    if (!tag || isColour(tag) || seen.has(tag.toLowerCase())) continue
    seen.add(tag.toLowerCase()); out.push(tag)
  }
  return out
}
export function tagRanges(text: string): [number, number][] {
  return [...text.matchAll(tagPattern)].filter(m => !isColour(m[1])).map(m => [m.index!, m.index! + m[0].length])
}

/** A line without its block marks (heading, list, quote, checkbox) and inline marks. */
export function plainLine(line: string): string {
  let s = line.trim()
  for (const prefix of ['- [ ] ', '- [x] ', '- [X] ', '###### ', '##### ', '#### ', '### ', '## ', '# ', '> ', '- ', '* ', '+ ']) {
    if (s.startsWith(prefix)) { s = s.slice(prefix.length); break }
  }
  if (s === '---' || s === '```') return ''
  let out = s.replace(imagePattern, '$1').replace(linkPattern, '$1')
  for (const mark of ['**', '__', '~~', '==', '`']) out = out.split(mark).join('')
  return out.trim()
}

export function noteTitle(n: Note): string {
  for (const line of n.text.split('\n')) { const p = plainLine(line); if (p) return p }
  return ''
}
export function notePreview(n: Note): string {
  const lines = n.text.split('\n').map(plainLine).filter(Boolean)
  return lines.slice(1, 4).join(' ')
}
export const noteTags = (n: Note) => tagsIn(n.text)
export const noteLinks = (n: Note) => findLinks(n.text).map(f => f.link)

// MARK: Block marks, shared by the editor

const prefixPattern = /^(\s*)(- \[[ xX]\] |[-*+] |\d+[.)] |> |#{1,6} )/
/** The block mark a line starts with, such as "- ", "1. ", "- [ ] " or "## ". */
export function blockPrefix(line: string): string | undefined { return prefixPattern.exec(line)?.[0] }
/** The mark the next line of a list starts with: numbers count up, ticked boxes start empty. */
export function nextPrefix(prefix: string): string {
  const indent = /^ */.exec(prefix)![0]
  const mark = prefix.slice(indent.length)
  if (mark.startsWith('- [')) return indent + '- [ ] '
  const n = /^(\d+)([.)])/.exec(mark)
  if (n) return `${indent}${Number(n[1]) + 1}${n[2]} `
  return prefix
}

// MARK: Projects

export function sortedNotes(p: Project): Note[] {
  return [...(p.notes ?? [])].sort((a, b) => (!!a.pinned !== !!b.pinned ? (a.pinned ? -1 : 1) : b.modified - a.modified))
}
export function addNote(p: Project, text = ''): UUID {
  const now = noteNow()
  const note: Note = { id: uuid(), text, created: now, modified: now }
  p.notes = [...(p.notes ?? []), note]
  return note.id
}
export function updateNote(p: Project, id: UUID, change: (n: Note) => void) {
  const n = p.notes?.find(x => x.id === id)
  if (!n) return
  const before = n.text
  change(n)
  if (n.text !== before) n.modified = noteNow()
}
export function deleteNote(p: Project, id: UUID) {
  if (!p.notes) return
  p.notes = p.notes.filter(n => n.id !== id)
  if (!p.notes.length) delete p.notes
}
/** The note whose title is `title`, ignoring case, for `[[wiki links]]`. */
export function noteTitled(p: Project, title: string): Note | undefined {
  const wanted = title.trim().toLowerCase()
  return (p.notes ?? []).find(n => noteTitle(n).toLowerCase() === wanted)
}
/** Notes with a link to this element, group or section. */
export function notesLinkingTo(p: Project, id: UUID): Note[] {
  return sortedNotes(p).filter(n => noteLinks(n).some(l =>
    l.kind === 'section' ? l.section === id : l.kind === 'element' ? l.element === id || l.section === id : l.note === id))
}

export type TargetKind = 'section' | 'image' | 'video' | 'text' | 'swatch' | 'drawing' | 'font' | 'group' | 'frame' | 'colour' | 'note'
/** What a link points at, described for the reader. */
export interface LinkTarget { kind: TargetKind; title: string; sectionName?: string; asset?: AssetRef }

/** Describes where a link leads, or undefined when that is gone. */
export function linkTarget(p: Project, l: NoteLink): LinkTarget | undefined {
  if (l.kind === 'note') {
    const n = p.notes?.find(x => x.id === l.note)
    return n && { kind: 'note', title: noteTitle(n) }
  }
  const section = p.sections.find(s => s.id === l.section)
  if (!section) return undefined
  if (l.kind === 'section') return { kind: 'section', title: section.name, sectionName: section.name }
  const mood = moodboardOf(section), board = storyboardOf(section), palette = paletteOf(section)
  if (mood) {
    const item = mood.items.find(i => i.id === l.element)
    if (item) {
      const c = item.content
      const asset = 'image' in c ? c.image._0 : undefined
      const [kind, title]: [TargetKind, string] = 'image' in c ? [isVideo(c.image._0) ? 'video' : 'image', item.note]
        : 'text' in c ? ['text', plainBoardText(c.text._0)] : 'swatch' in c ? ['swatch', c.swatch._0] : 'drawing' in c ? ['drawing', item.note]
        : ['font', c.font._0.style && c.font._0.style !== 'Regular' ? `${c.font._0.family} ${c.font._0.style}` : c.font._0.family]
      return { kind, title, sectionName: section.name, asset }
    }
    if (mood.items.some(i => i.groupID === l.element)) {
      const name = mood.groupStyles?.find(g => g.id === l.element)?.name ?? ''
      const first = mood.items.find(i => i.groupID === l.element && 'image' in i.content)
      return { kind: 'group', title: name, sectionName: section.name, asset: first && 'image' in first.content ? first.content.image._0 : undefined }
    }
  }
  if (board) {
    const i = board.frames.findIndex(f => f.id === l.element)
    if (i >= 0) { const f = board.frames[i]; return { kind: 'frame', title: f.note || String(i + 1), sectionName: section.name, asset: f.asset } }
  }
  if (palette) for (const c of palette.categories) {
    const colour = c.colors.find(k => k.id === l.element)
    if (colour) return { kind: 'colour', title: colour.name ?? colour.hex, sectionName: section.name }
  }
  return undefined
}

export const kindNames: Record<TargetKind, string> = {
  section: 'Section', image: 'Image', video: 'Video', text: 'Text', swatch: 'Colour', colour: 'Colour', drawing: 'Sketch',
  font: 'Font', group: 'Group', frame: 'Frame', note: 'Note',
}
