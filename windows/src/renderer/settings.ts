import { useSyncExternalStore } from 'react'
import { sameAddress } from '../shared/web'

export interface Settings {
  theme: 'system' | 'light' | 'dark' | 'black' // black: dark on pure black, as on the Mac
  accent: string // "#RRGGBB", or "" to follow the Windows accent colour
  showTabs: boolean
  background: string // file name in the data folder, or ""
  dim: number
  showsBrowser: boolean
  browseWidth: number
  browseExpanded: boolean
  browseSite: string
  browseTabs: string[] // the sites open as tabs in the browse panel, in order
  sidebarHidden: boolean
  arenaShowsWebsite: boolean
  language: string // "system" or a code such as "fr"
  autoUpdate: boolean // look for a newer Frames when it starts
  floats: boolean // keep the window above other apps
  opacity: number // how see-through the window is, 0.2 to 1, pinned or not
  tourSeen: boolean // the first-launch tour was shown
}
const defaults: Settings = {
  theme: 'system', accent: '', showTabs: true, background: '', dim: 0.35,
  showsBrowser: false, browseWidth: 440, browseExpanded: false, browseSite: 'arena', browseTabs: [], sidebarHidden: false,
  arenaShowsWebsite: true, language: 'system', autoUpdate: true, floats: false, opacity: 1,
  tourSeen: false,
}
let current: Settings = { ...defaults, ...JSON.parse(localStorage.getItem('frames.settings') ?? '{}') }
const listeners = new Set<() => void>()

export function setSettings(change: Partial<Settings>) {
  current = { ...current, ...change }
  localStorage.setItem('frames.settings', JSON.stringify(current))
  listeners.forEach(l => l())
}
export const getSettings = () => current
export function useSettings(): Settings { return useSyncExternalStore(cb => { listeners.add(cb); return () => listeners.delete(cb) }, () => current) }

export interface Favourite { id: string; name: string; url: string }
let favourites: Favourite[] = JSON.parse(localStorage.getItem('frames.favourites') ?? '[]')
const favListeners = new Set<() => void>()
export function toggleFavourite(url: string, name: string) {
  const i = favourites.findIndex(f => sameAddress(f.url, url))
  favourites = i >= 0 ? favourites.filter((_, k) => k !== i) : [...favourites, { id: crypto.randomUUID(), name, url }]
  localStorage.setItem('frames.favourites', JSON.stringify(favourites))
  favListeners.forEach(l => l())
}
export function useFavourites(): Favourite[] { return useSyncExternalStore(cb => { favListeners.add(cb); return () => favListeners.delete(cb) }, () => favourites) }
