import { tr } from './i18n'
// The data model. Its JSON shape is exactly what the Mac app writes (library.json and
// .framesproject files), so a library or a project file opens in either app. Swift encodes
// an enum case as { "case": { "_0": value, "_1": value } }, a rectangle as [[x, y], [w, h]]
// and a point or size as [a, b]; this file keeps those shapes rather than converting them.

export type UUID = string
export type Point = [number, number]
export type Size = [number, number]
export type Rect = [Point, Size]

export const uuid = (): UUID => crypto.randomUUID().toUpperCase()

// MARK: Assets and information

export interface AssetRef { fileName: string; pixelWidth: number; pixelHeight: number; duration?: number }
export const isVideo = (a: AssetRef) => a.duration !== undefined
export const aspectRatio = (a: AssetRef) => (a.pixelHeight > 0 ? a.pixelWidth / a.pixelHeight : 1)

/** original: where the full picture can be downloaded again, when the Mac app keeps only a preview of it. */
export interface AssetInfo { source?: string; author?: string; title?: string; tags?: string[]; video?: string; original?: string }
export const infoIsEmpty = (i: AssetInfo) => !i.source && !i.author && !i.title && !(i.tags?.length) && !i.video && !i.original
export function parseTags(text: string): string[] {
  const seen = new Set<string>()
  return text.split(',').map(t => t.trim()).filter(t => t && !seen.has(t.toLowerCase()) && seen.add(t.toLowerCase()))
}

export interface ShotDetails { size: string; lens: string; movement: string; duration?: number }
export const shotIsEmpty = (s: ShotDetails) => !s.size && !s.lens && !s.movement && s.duration === undefined
export function shotSummary(s: ShotDetails): string {
  const parts = [s.size, s.lens, s.movement].filter(Boolean)
  if (s.duration !== undefined) parts.push(`${+s.duration.toFixed(2)}s`)
  return parts.join(' · ')
}

export interface Soundtrack { fileName: string; title: string }

// MARK: Drawing

export type PenTool = 'pen' | 'pencil' | 'marker' | 'crayon' | 'line' | 'arrow'
export const penWidths: Record<PenTool, number> = { pen: 3, pencil: 3, marker: 18, crayon: 12, line: 5, arrow: 5 }
export interface Stroke { id: UUID; tool: PenTool; color: string; width: number; points: Point[] }
export interface Drawing { size: Size; strokes: Stroke[] }

// MARK: Storyboard

export type FrameAspect = 'widescreen' | 'scope' | 'classic' | 'square' | 'vertical'
export const aspectValue: Record<FrameAspect, number> = { widescreen: 16 / 9, scope: 2.39, classic: 4 / 3, square: 1, vertical: 9 / 16 }
export const aspectLabel: Record<FrameAspect, string> = { widescreen: '16:9', scope: '2.39:1', classic: '4:3', square: '1:1', vertical: '9:16' }
export type FrameSize = 'small' | 'medium' | 'large'
export const frameWidth: Record<FrameSize, number> = { small: 170, medium: 260, large: 400 }

export interface StoryboardFrame {
  id: UUID; asset: AssetRef; note: string; showsWholeImage: boolean
  shot?: ShotDetails; strokes?: Stroke[]; scene?: string
}
export interface Storyboard {
  frames: StoryboardFrame[]; aspect: FrameAspect; frameSize: FrameSize; showsNotes: boolean; soundtrack?: Soundtrack
}

// MARK: Moodboard

export type TextSize = 'small' | 'medium' | 'large'
export const textPoints: Record<TextSize, number> = { small: 13, medium: 20, large: 36 }
export const fontScaleRange = [0.25, 12] as const
/** The size a text item is drawn at: the chosen size times its own scale. */
export const textSizeOf = (i: CanvasItem): number => ('text' in i.content ? textPoints[i.content.text._1] * (i.fontScale ?? 1) : 0)
export interface FontSpecimen {
  postScript: string; family: string; style: string; path?: string; sample: string; points: number
}
export type CanvasContent =
  | { image: { _0: AssetRef } }
  | { text: { _0: string; _1: TextSize } }
  | { swatch: { _0: string } }
  | { drawing: { _0: Drawing } }
  | { font: { _0: FontSpecimen } }
export interface CanvasItem {
  id: UUID; content: CanvasContent; frame: Rect; note: string
  rotation?: number; crop?: Rect; groupID?: UUID; color?: string
  /** Pictures only: drawn to fill the frame whatever its proportions (Shift while resizing). */
  stretch?: boolean
  /** Text only: multiplies the size chosen in `content`. Absent means 1. */
  fontScale?: number
  /** Text only: typeface family (absent is the app font), weight, slant and alignment. */
  font?: string; bold?: boolean; italic?: boolean; align?: TextAlign
  /** Text only: the style it follows. Changing that style changes this text. */
  textStyle?: UUID
}
export type TextAlign = 'left' | 'center' | 'right'
/** A saved look for text, shared by every board of the library. */
export interface TextStyle { id: UUID; name: string; font?: string; points: number; color?: string; bold?: boolean; italic?: boolean; align?: TextAlign }
export interface Viewport { offset: Point; scale: number }
/** typography: font specimens. mindmap: ideas joined by branches around a central one. */
export type MoodboardPurpose = 'typography' | 'mindmap'
/** A branch of a mind map: `child` hangs from `parent`. */
export interface MindLink { parent: UUID; child: UUID }
/** How a group looks when it is drawn as a frame. `id` is the items' `groupID`. */
export interface GroupStyle {
  id: UUID; name: string; color: string
  /** How strongly the frame is filled with its colour, 0...1. Missing is the light default. */
  opacity?: number
}
export interface Moodboard {
  items: CanvasItem[]; viewport: Viewport; purpose?: MoodboardPurpose; lineMode?: boolean
  /** Mind map branches between items. */
  links?: MindLink[]
  /** Groups drawn as a named, coloured frame around their items. */
  groupStyles?: GroupStyle[]
  /** Mind map items whose branches are folded away. */
  collapsed?: UUID[]
  /** Mind map only: absent or true keeps branches spaced automatically. */
  autoLayout?: boolean
}

// MARK: Notes

/** A page of writing kept with a project. Markdown; its first line is its title. Dates are seconds since 2001-01-01, as Swift writes them. */
export interface Note { id: UUID; text: string; created: number; modified: number; pinned?: boolean }

// MARK: Palette

export interface PaletteColor { id: UUID; hex: string; name?: string }
export interface PaletteCategory { id: UUID; name: string; colors: PaletteColor[] }
export interface ColourPalette { categories: PaletteCategory[] }

// MARK: Sections, projects, library

export type SectionContent =
  | { storyboard: { _0: Storyboard } }
  | { moodboard: { _0: Moodboard } }
  | { palette: { _0: ColourPalette } }
export type SectionKind = 'moodboard' | 'storyboard' | 'palette' | 'typography' | 'mindmap'
export const kindTitle: Record<SectionKind, string> = {
  moodboard: 'Moodboard', storyboard: 'Storyboard', palette: 'Colour Palette', typography: 'Typography', mindmap: 'Mind Map',
}
export interface BoardSection { id: UUID; name: string; content: SectionContent }
/** `closedSectionIDs`: sections whose tab is closed. They stay in the project and the sidebar. `notes`: writing kept with the project. */
export interface Project { id: UUID; name: string; sections: BoardSection[]; selectedSectionID: UUID; color?: string; closedSectionIDs?: UUID[]; notes?: Note[] }
export interface UserTemplate { id: UUID; name: string; project: Project }
export interface Library {
  version: number; projects: Project[]; selectedProjectID?: UUID
  info?: Record<string, AssetInfo>; templates?: UserTemplate[]
  /** Saved looks for text. Absent means the five defaults. */
  textStyles?: TextStyle[]
}

export const storyboardOf = (s: BoardSection): Storyboard | undefined => ('storyboard' in s.content ? s.content.storyboard._0 : undefined)
export const moodboardOf = (s: BoardSection): Moodboard | undefined => ('moodboard' in s.content ? s.content.moodboard._0 : undefined)
export const paletteOf = (s: BoardSection): ColourPalette | undefined => ('palette' in s.content ? s.content.palette._0 : undefined)
export function kindOf(s: BoardSection): SectionKind {
  if ('storyboard' in s.content) return 'storyboard'
  if ('palette' in s.content) return 'palette'
  const purpose = s.content.moodboard._0.purpose
  return purpose === 'typography' ? 'typography' : purpose === 'mindmap' ? 'mindmap' : 'moodboard'
}

export const emptyMoodboard = (): Moodboard => ({ items: [], viewport: { offset: [0, 0], scale: 1 } })
/** An empty mind map with its central idea in the middle. */
export const newMindMap = (): Moodboard => ({
  ...emptyMoodboard(), purpose: 'mindmap',
  items: [{ id: uuid(), content: { text: { _0: tr('Central idea'), _1: 'medium' } }, frame: [[-80, -20], [160, 40]], note: '', fontScale: 1.3 }],
})
export const emptyStoryboard = (): Storyboard => ({ frames: [], aspect: 'widescreen', frameSize: 'medium', showsNotes: true })
export const starterPalette = (): ColourPalette => ({
  categories: [{ id: uuid(), name: 'Main colours', colors: [] }, { id: uuid(), name: 'Accents', colors: [] }],
})

export function contentFor(kind: SectionKind): SectionContent {
  switch (kind) {
    case 'storyboard': return { storyboard: { _0: emptyStoryboard() } }
    case 'palette': return { palette: { _0: starterPalette() } }
    case 'typography': return { moodboard: { _0: { ...emptyMoodboard(), purpose: 'typography' } } }
    case 'mindmap': return { moodboard: { _0: newMindMap() } }
    default: return { moodboard: { _0: emptyMoodboard() } }
  }
}

export function newSection(kind: SectionKind, name?: string): BoardSection {
  return { id: uuid(), name: name ?? kindTitle[kind], content: contentFor(kind) }
}

export function newProject(name: string): Project {
  const first = newSection('moodboard')
  return { id: uuid(), name, sections: [first], selectedSectionID: first.id }
}

export const emptyLibrary = (): Library => ({ version: 1, projects: [] })

/** Copies the library, lets `change` edit the copy, and returns it. */
export function edit<T>(value: T, change: (draft: T) => void): T {
  const draft = structuredClone(value)
  change(draft)
  return draft
}

export const selectedProject = (lib: Library) => lib.projects.find(p => p.id === lib.selectedProjectID)
export const selectedSection = (p: Project) => p.sections.find(s => s.id === p.selectedSectionID) ?? p.sections[0]
export const referencedFiles = (lib: Library): Set<string> => {
  const names = new Set<string>()
  for (const p of [...lib.projects, ...(lib.templates ?? []).map(t => t.project)]) {
    for (const n of projectFiles(p)) names.add(n)
  }
  return names
}
/** Every stored file a project depends on: its sections' and the pictures in its notes. */
export function projectFiles(p: Project): string[] {
  const names = p.sections.flatMap(sectionFiles)
  for (const n of p.notes ?? []) for (const m of n.text.matchAll(/\]\(frames-asset:([A-Za-z0-9][A-Za-z0-9._-]*)/g)) names.push(m[1])
  return names
}
export function sectionAssets(s: BoardSection): AssetRef[] {
  const board = storyboardOf(s)
  if (board) return board.frames.map(f => f.asset)
  const mood = moodboardOf(s)
  if (mood) return mood.items.flatMap(i => ('image' in i.content ? [i.content.image._0] : []))
  return []
}
export function sectionFiles(s: BoardSection): string[] {
  const names = sectionAssets(s).map(a => a.fileName)
  const board = storyboardOf(s)
  if (board?.soundtrack) names.push(board.soundtrack.fileName)
  return names
}

// MARK: Colour

export interface RGB { r: number; g: number; b: number }
export function parseHex(text: string): RGB | undefined {
  const m = /^#?([0-9a-fA-F]{6})$/.exec(text.trim())
  if (!m) return undefined
  const v = parseInt(m[1], 16)
  return { r: ((v >> 16) & 255) / 255, g: ((v >> 8) & 255) / 255, b: (v & 255) / 255 }
}
export function toHex({ r, g, b }: RGB): string {
  const h = (x: number) => Math.round(Math.min(Math.max(x, 0), 1) * 255).toString(16).padStart(2, '0')
  return `#${h(r)}${h(g)}${h(b)}`.toUpperCase()
}
export const normaliseHex = (t: string) => { const c = parseHex(t); return c ? toHex(c) : undefined }
export const isLight = (hex: string) => { const c = parseHex(hex); return c ? 0.299 * c.r + 0.587 * c.g + 0.114 * c.b > 0.6 : true }

// MARK: Sections and projects

export function addSection(project: Project, kind: SectionKind, name?: string): UUID {
  const section = newSection(kind, name)
  project.sections.push(section)
  project.selectedSectionID = section.id
  return section.id
}
export function renameSection(project: Project, id: UUID, name: string) {
  const trimmed = name.trim()
  const s = project.sections.find(x => x.id === id)
  if (trimmed && s) s.name = trimmed
}
/** Any section can go, but a project always keeps at least one. */
export function deleteSection(project: Project, id: UUID) {
  if (project.sections.length < 2) return
  const i = project.sections.findIndex(s => s.id === id)
  if (i < 0) return
  project.sections.splice(i, 1)
  setClosed(project, (project.closedSectionIDs ?? []).filter(c => c !== id))
  if (project.selectedSectionID === id) {
    const open = openSections(project), before = open.filter(s => project.sections.indexOf(s) < i)
    selectSection(project, (before[before.length - 1] ?? open[0] ?? project.sections[0]).id)
  }
}

const setClosed = (project: Project, ids: UUID[]) => { if (ids.length) project.closedSectionIDs = ids; else delete project.closedSectionIDs }
/** The sections that have a tab: all but the closed ones, and always the one being shown. */
export const openSections = (project: Project): BoardSection[] => {
  const closed = new Set(project.closedSectionIDs ?? [])
  return project.sections.filter(s => s.id === project.selectedSectionID || !closed.has(s.id))
}
/** Shows a section, opening its tab again if it was closed. */
export function selectSection(project: Project, id: UUID) {
  if (!project.sections.some(s => s.id === id)) return
  project.selectedSectionID = id
  setClosed(project, (project.closedSectionIDs ?? []).filter(c => c !== id))
}
/** Closes a section's tab. The section itself stays in the project; only deleting it removes it. At least one tab stays open. */
export function closeSection(project: Project, id: UUID) {
  const open = openSections(project)
  const i = open.findIndex(s => s.id === id)
  if (i < 0 || open.length < 2) return
  setClosed(project, [...(project.closedSectionIDs ?? []).filter(c => c !== id), id])
  if (project.selectedSectionID === id) project.selectedSectionID = (open[i + 1] ?? open[i - 1]).id
}
export function moveItem<T>(list: T[], from: number, to: number) {
  if (from < 0 || from >= list.length) return
  const [item] = list.splice(from, 1)
  list.splice(Math.min(Math.max(to, 0), list.length), 0, item)
}
export function moveSection(project: Project, id: UUID, to: number) {
  moveItem(project.sections, project.sections.findIndex(s => s.id === id), to)
}

export interface TemplateSection { id?: UUID; name: string; kind: SectionKind }

export function setSections(project: Project, list: TemplateSection[]) {
  const existing = new Map(project.sections.map(s => [s.id, s]))
  const result: BoardSection[] = []
  for (const entry of list) {
    const name = entry.name.trim()
    if (!name) continue
    const old = entry.id ? existing.get(entry.id) : undefined
    if (old) { old.name = name; result.push(old) } else result.push(newSection(entry.kind, name))
  }
  if (!result.length) result.push(newSection('moodboard'))
  project.sections = result
  setClosed(project, (project.closedSectionIDs ?? []).filter(c => result.some(s => s.id === c)))
  selectSection(project, result[0].id)
}

export type BuiltInTemplate = 'Music Video' | 'Short Film' | 'Brand Shoot' | 'Photo Editorial'
const moods = (names: string[]): TemplateSection[] => names.map(name => ({ name, kind: 'moodboard' }))
export const builtInTemplates: Record<BuiltInTemplate, TemplateSection[]> = {
  'Music Video': [{ name: 'Storyboard', kind: 'storyboard' }, ...moods(['Visual References', 'Colour Grading', 'Lighting References', 'Styling', 'Locations'])],
  'Short Film': [{ name: 'Storyboard', kind: 'storyboard' }, ...moods(['Characters', 'Locations', 'Lighting References']),
    { name: 'Colour Palette', kind: 'palette' }, ...moods(['Visual References'])],
  'Brand Shoot': [...moods(['General Moodboard']), { name: 'Colour Palette', kind: 'palette' }, { name: 'Typography', kind: 'typography' },
    ...moods(['Graphic Inspiration', 'Products'])],
  'Photo Editorial': moods(['General Moodboard', 'Styling', 'Hair and Make-up', 'Lighting References', 'Locations']),
}

export function renewIdentifiers(project: Project) {
  const selected = Math.max(project.sections.findIndex(s => s.id === project.selectedSectionID), 0)
  project.id = uuid()
  // Old id to new, so links in notes follow.
  const map = new Map<UUID, UUID>()
  const renew = (old: UUID) => { const id = uuid(); map.set(old, id); return id }
  for (const s of project.sections) {
    s.id = renew(s.id)
    const board = storyboardOf(s)
    if (board) for (const f of board.frames) f.id = renew(f.id)
    const mood = moodboardOf(s)
    if (mood) {
      const own = new Map<UUID, UUID>()
      for (const i of mood.items) { const id = renew(i.id); own.set(i.id, id); i.id = id }
      if (mood.links) mood.links = mood.links.flatMap(l => (own.has(l.parent) && own.has(l.child) ? [{ parent: own.get(l.parent)!, child: own.get(l.child)! }] : []))
      if (mood.collapsed) mood.collapsed = mood.collapsed.flatMap(c => (own.has(c) ? [own.get(c)!] : []))
    }
    const palette = paletteOf(s)
    if (palette) for (const c of palette.categories) { c.id = renew(c.id); for (const k of c.colors) k.id = renew(k.id) }
  }
  project.selectedSectionID = project.sections[selected].id
  delete project.closedSectionIDs
  if (project.notes) {
    for (const n of project.notes) n.id = renew(n.id)
    for (const n of project.notes) n.text = renameIDs(n.text, map)
  }
  // Links written in board texts follow too.
  for (const s of project.sections) {
    const mood = moodboardOf(s)
    if (mood) for (const i of mood.items) if ('text' in i.content) i.content.text._0 = renameIDs(i.content.text._0, map)
  }
}

/** Writes ids in note links again after they changed, as when a project is copied. */
export function renameIDs(text: string, ids: Map<UUID, UUID>): string {
  if (!ids.size || !text.includes('frames://')) return text
  let out = text
  for (const [old, now] of ids) out = out.split(old).join(now)
  return out
}

export function removeContent(project: Project) {
  delete project.notes
  for (const s of project.sections) {
    const board = storyboardOf(s)
    if (board) { board.frames = []; delete board.soundtrack }
    const mood = moodboardOf(s)
    if (mood) {
      const purpose = mood.purpose
      s.content = { moodboard: { _0: { ...emptyMoodboard(), ...(purpose ? { purpose } : {}) } } }
    }
    const palette = paletteOf(s)
    if (palette) for (const c of palette.categories) c.colors = []
  }
}

// MARK: Library

export function addProject(lib: Library, name: string, sections?: TemplateSection[] | UserTemplate): UUID {
  let project: Project
  if (sections && !Array.isArray(sections)) {
    project = structuredClone(sections.project)
    renewIdentifiers(project)
    project.name = name
    project.selectedSectionID = project.sections[0].id
  } else {
    project = newProject(name)
    if (sections) setSections(project, sections)
  }
  lib.projects.push(project)
  lib.selectedProjectID = project.id
  return project.id
}
export function deleteProject(lib: Library, id: UUID) {
  const i = lib.projects.findIndex(p => p.id === id)
  if (i < 0) return
  lib.projects.splice(i, 1)
  if (lib.selectedProjectID === id) lib.selectedProjectID = lib.projects[Math.min(i, lib.projects.length - 1)]?.id
}
export function uniqueName(existing: string[], base: string): string {
  const names = new Set(existing)
  let name = base, n = 2
  while (names.has(name)) name = `${base} ${n++}`
  return name
}
export function saveTemplate(lib: Library, projectID: UUID, name: string, includeContent: boolean): UUID | undefined {
  const source = lib.projects.find(p => p.id === projectID)
  if (!source) return undefined
  const project = structuredClone(source)
  if (!includeContent) removeContent(project)
  renewIdentifiers(project)
  project.selectedSectionID = project.sections[0].id
  const template: UserTemplate = { id: uuid(), name, project }
  lib.templates = [...(lib.templates ?? []), template]
  return template.id
}
export function setTemplate(lib: Library, id: UUID | undefined, name: string, sections: TemplateSection[]) {
  const all = lib.templates ?? []
  const found = all.find(t => t.id === id)
  if (found) { found.name = name; setSections(found.project, sections) }
  else { const project = newProject(name); setSections(project, sections); all.push({ id: uuid(), name, project }) }
  lib.templates = all
}
export function deleteTemplate(lib: Library, id: UUID) {
  lib.templates = (lib.templates ?? []).filter(t => t.id !== id)
}
export function setInfo(lib: Library, fileName: string, info: AssetInfo) {
  const all = { ...(lib.info ?? {}) }
  if (infoIsEmpty(info)) delete all[fileName]; else all[fileName] = info
  lib.info = Object.keys(all).length ? all : undefined
}
export const infoFor = (lib: Library, a: AssetRef): AssetInfo => lib.info?.[a.fileName] ?? {}

export function updateSection<T extends keyof SectionContent>(project: Project, id: UUID, kind: T,
  change: (value: SectionContent[T] extends { _0: infer V } ? V : never) => void) {
  const s = project.sections.find(x => x.id === id)
  if (s && kind in s.content) change((s.content as any)[kind]._0)
}

// MARK: Palette

export function paletteAdd(p: ColourPalette, hexes: string[], category?: UUID): UUID {
  if (!p.categories.length) p.categories.push({ id: uuid(), name: 'Colours', colors: [] })
  const target = p.categories.find(c => c.id === category) ?? p.categories[0]
  for (const h of hexes) {
    const hex = normaliseHex(h)
    if (hex && !target.colors.some(c => c.hex === hex)) target.colors.push({ id: uuid(), hex })
  }
  return target.id
}
export function paletteMove(p: ColourPalette, colour: UUID, to: UUID, at?: number) {
  const from = p.categories.find(c => c.colors.some(k => k.id === colour))
  const target = p.categories.find(c => c.id === to)
  if (!from || !target) return
  const [moved] = from.colors.splice(from.colors.findIndex(k => k.id === colour), 1)
  target.colors.splice(Math.min(Math.max(at ?? target.colors.length, 0), target.colors.length), 0, moved)
}
export function paletteRemove(p: ColourPalette, colour: UUID) { for (const c of p.categories) c.colors = c.colors.filter(k => k.id !== colour) }
export function paletteSlots(c: PaletteCategory, row = 6) { return Math.max(row, (Math.floor(c.colors.length / row) + 1) * row) }
/** Colours go to the open palette, else the first, else a new one. */
export function projectAddToPalette(project: Project, hexes: string[], category?: UUID): { section: UUID; category: UUID } {
  const open = project.sections.find(s => s.id === project.selectedSectionID && paletteOf(s))
  let target = open ?? project.sections.find(s => paletteOf(s))
  if (!target) { const keep = project.selectedSectionID; const id = addSection(project, 'palette'); project.selectedSectionID = keep; target = project.sections.find(s => s.id === id)! }
  const used = paletteAdd(paletteOf(target)!, hexes, category)
  return { section: target.id, category: used }
}

// MARK: Storyboard operations

export function boardInsert(b: Storyboard, assets: AssetRef[], at?: number) {
  const i = Math.min(Math.max(at ?? b.frames.length, 0), b.frames.length)
  b.frames.splice(i, 0, ...assets.map(asset => ({ id: uuid(), asset, note: '', showsWholeImage: false })))
}
export function boardMove(b: Storyboard, id: UUID, to: number) {
  const from = b.frames.findIndex(f => f.id === id)
  if (from < 0 || from === Math.min(Math.max(to, 0), b.frames.length - 1)) return
  const [frame] = b.frames.splice(from, 1)
  // A scene's heading stays where it is when its first frame leaves.
  if (frame.scene !== undefined && from < b.frames.length && b.frames[from].scene === undefined) b.frames[from].scene = frame.scene
  delete frame.scene
  b.frames.splice(Math.min(Math.max(to, 0), b.frames.length), 0, frame)
}
/** Copies of the frames, each placed right after the last of them, without scene headings. Returns the new ids. */
export function boardDuplicate(b: Storyboard, ids: Set<UUID>): UUID[] {
  const picked = b.frames.filter(f => ids.has(f.id))
  if (!picked.length) return []
  const copies = picked.map(f => { const c = { ...structuredClone(f), id: uuid() }; delete c.scene; return c })
  const last = Math.max(...picked.map(f => b.frames.indexOf(f)))
  b.frames.splice(last + 1, 0, ...copies)
  return copies.map(c => c.id)
}
export function boardRemove(b: Storyboard, ids: Set<UUID>) {
  let heading: string | undefined
  const kept: StoryboardFrame[] = []
  for (const f of b.frames) {
    if (ids.has(f.id)) { if (f.scene !== undefined) heading = f.scene; continue }
    if (f.scene === undefined && heading !== undefined) f.scene = heading
    heading = undefined
    kept.push(f)
  }
  b.frames = kept
}
export const defaultDuration = 3
export const frameDuration = (f: StoryboardFrame) => Math.max(f.shot?.duration ?? defaultDuration, 0.1)
export interface SceneRange { title?: string; from: number; to: number; duration: number }
export function scenes(b: Storyboard): SceneRange[] {
  if (!b.frames.length) return []
  const starts = [0, ...b.frames.map((f, i) => (i > 0 && f.scene !== undefined ? i : -1)).filter(i => i > 0)]
  return starts.map((start, n) => {
    const end = n + 1 < starts.length ? starts[n + 1] : b.frames.length
    return { title: b.frames[start].scene, from: start, to: end, duration: b.frames.slice(start, end).reduce((t, f) => t + frameDuration(f), 0) }
  })
}
export function timelineStart(b: Storyboard, index: number) { return b.frames.slice(0, Math.max(index, 0)).reduce((t, f) => t + frameDuration(f), 0) }
export function timelineIndex(b: Storyboard, time: number) {
  let end = 0
  for (let i = 0; i < b.frames.length; i++) { end += frameDuration(b.frames[i]); if (time < end - 0.0001) return i }
  return Math.max(b.frames.length - 1, 0)
}
export const timelineTotal = (b: Storyboard) => b.frames.reduce((t, f) => t + frameDuration(f), 0)

export function shotListCSV(b: Storyboard, lib: Library): string {
  const field = (v: string) => {
    const safe = v && '=+-@\t'.includes(v[0]) ? "'" + v : v
    return /[",\n\r]/.test(safe) ? '"' + safe.replace(/"/g, '""') + '"' : safe
  }
  const rows = [['Shot', 'Scene', 'Shot size', 'Lens', 'Movement', 'Seconds', 'Description', 'Source']]
  let scene = ''
  b.frames.forEach((f, i) => {
    scene = f.scene ?? scene
    const s = f.shot
    rows.push([String(i + 1), scene, s?.size ?? '', s?.lens ?? '', s?.movement ?? '', String(+(s?.duration ?? defaultDuration).toFixed(2)),
      f.note, infoFor(lib, f.asset).source ?? ''])
  })
  return rows.map(r => r.map(field).join(',')).join('\r\n') + '\r\n'
}

// MARK: Search

export interface SearchResult { projectID: UUID; sectionID: UUID; itemID: UUID; asset?: AssetRef; title: string; location: string }
export function search(lib: Library, query: string, limit = 200): SearchResult[] {
  const words = query.toLowerCase().split(/\s+/).filter(Boolean)
  if (!words.length) return []
  const results: SearchResult[] = []
  for (const p of lib.projects) for (const s of p.sections) {
    const consider = (id: UUID, asset: AssetRef | undefined, texts: string[]) => {
      const d = asset ? infoFor(lib, asset) : {}
      const own = [...texts, ...(d.tags ?? []), d.title ?? '', d.author ?? '', d.source ?? '']
      const hay = [...own, p.name, s.name].join('\n').toLowerCase()
      if (results.length < limit && words.every(w => hay.includes(w)))
        results.push({ projectID: p.id, sectionID: s.id, itemID: id, asset, title: own.find(Boolean) ?? '', location: `${p.name} › ${s.name}` })
    }
    const board = storyboardOf(s), mood = moodboardOf(s), pal = paletteOf(s)
    if (board) for (const f of board.frames) consider(f.id, f.asset, [f.note, f.shot ? shotSummary(f.shot) : '', f.scene ?? ''])
    if (mood) for (const i of mood.items) {
      const c = i.content
      if ('image' in c) consider(i.id, c.image._0, [i.note])
      else if ('text' in c) consider(i.id, undefined, [c.text._0, i.note])
      else if ('swatch' in c) consider(i.id, undefined, [c.swatch._0, i.note])
      else if ('font' in c) consider(i.id, undefined, [c.font._0.family, c.font._0.style, i.note])
      else consider(i.id, undefined, [i.note])
    }
    if (pal) for (const cat of pal.categories) for (const k of cat.colors) consider(k.id, undefined, [k.name ?? k.hex, k.hex, cat.name])
  }
  return results
}
