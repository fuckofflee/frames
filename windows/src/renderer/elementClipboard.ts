import { Elements, elementsOf, placeElements, TransferSpot } from '../shared/board'
import { BoardSection, UUID, moodboardOf, storyboardOf } from '../shared/model'
import { edit, getState } from './store'

/** Board elements copied with Ctrl+C travel on the clipboard as JSON under this type,
 *  so copying anything else, in Frames or another app, replaces them. */
const type = 'application/x-frames-elements'

interface Copied extends Elements { section: UUID }

/** Writes the chosen elements of a section to the clipboard. Text on them goes along as plain text. */
export function copyElements(e: ClipboardEvent, section: BoardSection, ids: Set<UUID>) {
  if (!e.clipboardData || !ids.size) return false
  const elements = elementsOf(section, ids)
  if (!elements.items.length && !elements.frames.length) return false
  const copied: Copied = { section: section.id, ...elements }
  e.clipboardData.setData(type, JSON.stringify(copied))
  const words = [
    ...elements.items.flatMap(i => ('text' in i.content ? [i.content.text._0] : []).concat(i.note ? [i.note] : [])),
    ...elements.frames.flatMap(f => (f.note ? [f.note] : [])),
  ]
  if (words.length) e.clipboardData.setData('text/plain', words.join('\n\n'))
  e.preventDefault()
  return true
}

/** The elements on the clipboard, if the last thing copied was board elements. */
export function copiedElements(e: ClipboardEvent): Copied | undefined {
  try {
    const raw = e.clipboardData?.getData(type)
    if (!raw) return undefined
    const c = JSON.parse(raw) as Copied
    return Array.isArray(c.items) && Array.isArray(c.frames) ? { ...c, links: Array.isArray(c.links) ? c.links : [] } : undefined
  } catch { return undefined }
}

/** Adds copies of the clipboard's elements to a section. Returns the ids of what was added. */
export function pasteElements(copied: Copied, project: UUID, section: UUID, spot?: TransferSpot): UUID[] {
  const ids = (s?: BoardSection) => new Set<UUID>([
    ...((s && moodboardOf(s)?.items.map(i => i.id)) ?? []),
    ...((s && storyboardOf(s)?.frames.map(f => f.id)) ?? []),
  ])
  const find = () => getState().lib.projects.find(p => p.id === project)?.sections.find(s => s.id === section)
  const before = ids(find())
  edit(l => {
    const s = l.projects.find(p => p.id === project)?.sections.find(x => x.id === section)
    if (s) placeElements(s, copied, spot)
  })
  return [...ids(find())].filter(id => !before.has(id))
}
