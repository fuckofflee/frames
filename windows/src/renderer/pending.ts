import { useSyncExternalStore } from 'react'
import type { Rect } from '../shared/model'
import { currentLanguage } from '../shared/i18n'

// Imports on their way to a board, like ImportProgress on the Mac: each shows as a frame where
// it will land, with the download and what happens next, so adding from the browser answers at once.

export type Stage =
  | { kind: 'waiting' }
  | { kind: 'downloading'; got: number; total: number }
  | { kind: 'storing'; size: number }
  | { kind: 'stored'; size: number }

export interface Pending { id: string; section: string; frame: Rect; stage: Stage }

let items: Pending[] = []
const listeners = new Set<() => void>()
const changed = () => listeners.forEach(l => l())

export function startPending(section: string, frame: Rect): string {
  listenForProgress()
  const id = `pending-${Math.random().toString(36).slice(2)}`
  items = [...items, { id, section, frame, stage: { kind: 'waiting' } }]
  changed()
  return id
}
export function setStage(id: string, stage: Stage) {
  const old = items.find(p => p.id === id)
  if (!old) return
  // A download reported late never goes back.
  if (stage.kind === 'downloading' && old.stage.kind !== 'waiting' && old.stage.kind !== 'downloading') return
  items = items.map(p => (p.id === id ? { ...p, stage } : p))
  changed()
}
export function finishPending(id: string) {
  items = items.filter(p => p.id !== id)
  changed()
}

const empty: Pending[] = []
// One answer per section, kept until the list changes: two boards on screen at once (a moodboard beside a
// mind map) must each get the same array back on every read, or React redraws them forever.
let cachedList = items
const cache = new Map<string, Pending[]>()
export function usePending(section: string): Pending[] {
  return useSyncExternalStore(cb => { listeners.add(cb); return () => listeners.delete(cb) }, () => {
    if (cachedList !== items) { cachedList = items; cache.clear() }
    let result = cache.get(section)
    if (!result) {
      const found = items.filter(p => p.section === section)
      result = found.length ? found : empty
      cache.set(section, result)
    }
    return result
  })
}

let wired = false
/** Download progress from the main process, by ticket. */
export function listenForProgress() {
  if (wired) return
  wired = true
  window.studio.onMediaProgress((ticket, got, total) => setStage(ticket, { kind: 'downloading', got, total }))
}

/** A file size in the app's language: 2,4 Mo in French. */
export function sizeText(bytes: number): string {
  const units = ['byte', 'kilobyte', 'megabyte', 'gigabyte']
  let n = bytes, u = 0
  while (n >= 1000 && u < units.length - 1) { n /= 1000; u++ }
  return new Intl.NumberFormat(currentLanguage(), { style: 'unit', unit: units[u], unitDisplay: 'short', maximumFractionDigits: n < 10 && u > 0 ? 1 : 0 }).format(n)
}
