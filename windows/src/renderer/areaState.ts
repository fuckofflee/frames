import { tr } from '../shared/i18n'
import { useSyncExternalStore } from 'react'
import {
  Area, AreaAxis, AreaKind, AreaNode, LayoutPreset, leaf, leaves, removing, renewed, replacing, settingFraction, split, starterPresets, updating, validNode,
} from '../shared/areas'
import { BoardSection, Project, selectedSection } from '../shared/model'

// The window's layout presets, kept between launches, like AreaStore on the Mac.

interface State { presets: LayoutPreset[]; currentID: string; maximized?: string; lastBoard?: string }
const presetsKey = 'frames.layoutPresets', currentKey = 'frames.layoutPreset'

function load(): State {
  let presets: LayoutPreset[] = []
  try {
    const saved = JSON.parse(localStorage.getItem(presetsKey) ?? '[]')
    if (Array.isArray(saved)) presets = saved.filter(p => p && typeof p.id === 'string' && typeof p.name === 'string' && validNode(p.root))
  } catch { /* unreadable: start again */ }
  if (!presets.length) {
    presets = starterPresets({ board: tr('Board'), research: tr('Research'), writing: tr('Writing') })
    // Research used to be a panel on the right: keep it open if it was.
    try { if (JSON.parse(localStorage.getItem('frames.settings') ?? '{}').showsBrowser) presets[0].root = split('horizontal', 0.62, presets[0].root, leaf('browse')) } catch { /* no settings yet */ }
  }
  const saved = localStorage.getItem(currentKey)
  return { presets, currentID: presets.find(p => p.id === saved)?.id ?? presets[0].id }
}

let state = load()
const listeners = new Set<() => void>()
function set(next: Partial<State>) {
  state = { ...state, ...next }
  localStorage.setItem(presetsKey, JSON.stringify(state.presets))
  localStorage.setItem(currentKey, state.currentID)
  listeners.forEach(l => l())
}
set({})

export const getAreas = () => state
export function useAreas(): State { return useSyncExternalStore(cb => { listeners.add(cb); return () => listeners.delete(cb) }, () => state) }

export const currentPreset = (s = state) => s.presets.find(p => p.id === s.currentID) ?? s.presets[0]
const root = () => currentPreset().root
function setRoot(node: AreaNode) {
  const id = currentPreset().id
  set({ presets: state.presets.map(p => (p.id === id ? { ...p, root: node } : p)) })
}

// MARK: Presets

export function selectPreset(id: string) {
  if (id === state.currentID || !state.presets.some(p => p.id === id)) return
  set({ currentID: id, maximized: undefined })
}
export function selectPresetAt(index: number) { const p = state.presets[index]; if (p) selectPreset(p.id) }

/** A new preset, starting as a copy of the one showing. Returns its id. */
export function addPreset(): string {
  const names = new Set(state.presets.map(p => p.name))
  let n = state.presets.length + 1
  let name = tr('Layout {0}', n)
  while (names.has(name)) name = tr('Layout {0}', ++n)
  const preset: LayoutPreset = { id: crypto.randomUUID().toUpperCase(), name, root: renewed(root()) }
  set({ presets: [...state.presets, preset], currentID: preset.id, maximized: undefined })
  return preset.id
}
export function duplicatePreset(id: string) {
  const i = state.presets.findIndex(p => p.id === id)
  if (i < 0) return
  const copy: LayoutPreset = { id: crypto.randomUUID().toUpperCase(), name: tr('{0} Copy', state.presets[i].name), root: renewed(state.presets[i].root) }
  const presets = [...state.presets]
  presets.splice(i + 1, 0, copy)
  set({ presets, currentID: copy.id, maximized: undefined })
}
export function renamePreset(id: string, name: string) {
  const trimmed = name.trim()
  if (trimmed) set({ presets: state.presets.map(p => (p.id === id ? { ...p, name: trimmed } : p)) })
}
/** Removes a preset; the last one stays. */
export function deletePreset(id: string) {
  const i = state.presets.findIndex(p => p.id === id)
  if (state.presets.length < 2 || i < 0) return
  const presets = state.presets.filter(p => p.id !== id)
  set(id === state.currentID ? { presets, currentID: presets[Math.min(i, presets.length - 1)].id, maximized: undefined } : { presets })
}
export function movePreset(id: string, before: string) {
  if (id === before) return
  const moving = state.presets.find(p => p.id === id)
  if (!moving) return
  const presets = state.presets.filter(p => p.id !== id)
  const to = presets.findIndex(p => p.id === before)
  presets.splice(to < 0 ? presets.length : to, 0, moving)
  set({ presets })
}

// MARK: Areas

export const isSingle = () => leaves(root()).length === 1

/** Halves the area: the new half, right or below, shows the same thing. */
export function splitArea(id: string, axis: AreaAxis) {
  const area = leaves(root()).find(a => a.id === id)
  if (!area) return
  const copy: AreaNode = { leaf: { _0: { ...area, id: crypto.randomUUID().toUpperCase() } } }
  state = { ...state, maximized: undefined }
  setRoot(replacing(root(), id, split(axis, 0.5, { leaf: { _0: area } }, copy)))
}
/** Joins the area into its neighbour. The last area stays. */
export function closeArea(id: string) {
  const rest = removing(root(), id)
  if (!rest) return
  if (state.maximized === id) state = { ...state, maximized: undefined }
  setRoot(rest)
}
export function setAreaKind(id: string, kind: AreaKind) {
  setRoot(updating(root(), id, a => { const next: Area = { ...a, kind }; if (kind !== 'board') delete next.sectionID; return next }))
}
/** Shows a section in an area, or with no section, whatever the sidebar picks. */
export function setAreaSection(id: string, sectionID?: string) {
  setRoot(updating(root(), id, a => { const next: Area = { ...a, kind: 'board' }; if (sectionID) next.sectionID = sectionID; else delete next.sectionID; return next }))
}
export function setFraction(splitID: string, fraction: number) { setRoot(settingFraction(root(), splitID, fraction)) }
export function toggleMaximized(id: string) { set({ maximized: state.maximized === id ? undefined : id }) }

function toggleKind(kind: AreaKind, fraction: number) {
  state = { ...state, maximized: undefined }
  const found = leaves(root()).filter(a => a.kind === kind)
  if (!found.length) { setRoot(split('horizontal', fraction, root(), leaf(kind))); return }
  let node = root()
  for (const a of found) node = removing(node, a.id) ?? updating(node, a.id, x => ({ id: x.id, kind: 'board' }))
  setRoot(node)
}
/** Ctrl+Shift+A: closes every Research area, or opens one on the right. */
export const toggleBrowse = () => toggleKind('browse', 0.62)
/** Ctrl+Shift+N: closes every Notes area, or opens one on the right. */
export const toggleNotes = () => toggleKind('notes', 0.62)
/** Makes sure a Notes area is on screen, opening one on the right when there is none. */
export function showNotes() {
  state = { ...state, maximized: undefined }
  if (!leaves(root()).some(a => a.kind === 'notes')) setRoot(split('horizontal', 0.62, root(), leaf('notes')))
  else set({})
}
/** Shows a section in a new area on the right, keeping what is on screen. */
export function openInNewArea(sectionID: string) {
  state = { ...state, maximized: undefined }
  setRoot(split('horizontal', 0.5, root(), leaf('board', sectionID)))
}

/** Makes sure a section picked in the sidebar is on screen: the areas following the sidebar show it already; with none, the first board area switches to it. */
export function reveal(sectionID: string) {
  // Picked in the sidebar: what the browser adds goes there now.
  if (state.lastBoard) set({ lastBoard: undefined })
  const all = leaves(root())
  const showing = (a: Area) => a.kind === 'board' && (!a.sectionID || a.sectionID === sectionID)
  if (all.some(showing)) {
    const max = all.find(a => a.id === state.maximized)
    if (max && !showing(max)) set({ maximized: undefined })
    return
  }
  const target = all.find(a => a.kind === 'board') ?? all.find(a => a.kind !== 'browse') ?? all[0]
  state = { ...state, maximized: undefined }
  setRoot(updating(root(), target.id, a => ({ id: a.id, kind: 'board' })))
}

// MARK: The area being worked in

let active: string | undefined
/** Called when an area is clicked or focused: it takes the keyboard. */
export const setActiveArea = (id: string) => {
  active = id
  if (id !== state.lastBoard && leaves(root()).some(a => a.id === id && a.kind === 'board')) set({ lastBoard: id })
}

/** Where the browser adds a pin, block or video: the board area clicked last, else the section open in the sidebar. */
export function addTarget(project: Project, s = state): BoardSection {
  const area = leaves(currentPreset(s).root).find(a => a.id === s.lastBoard && a.kind === 'board')
  return project.sections.find(x => x.id === area?.sectionID) ?? selectedSection(project)
}
/** Whether the board in this area should answer the keyboard: the area last clicked, or with none, the first board. */
export function isActiveArea(id: string | undefined): boolean {
  if (!id) return true
  if (state.maximized) return id === state.maximized
  const all = leaves(root())
  if (all.some(a => a.id === active)) return active === id
  return (all.find(a => a.kind === 'board') ?? all[0])?.id === id
}
