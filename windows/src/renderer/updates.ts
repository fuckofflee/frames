import { useSyncExternalStore } from 'react'

/**
 * The newer Frames the last update check found, so the Settings button can show a dot until it is installed.
 * Kept between launches: choosing “Later” leaves the dot on.
 */
const key = 'frames.availableUpdate'
let available: string | null = localStorage.getItem(key)
const listeners = new Set<() => void>()

function set(version: string | null) {
  available = version
  if (version) localStorage.setItem(key, version)
  else localStorage.removeItem(key)
  listeners.forEach(l => l())
}

/** Whether `a` is a later version than `b` (“1.10.0” > “1.9.2”). */
export function isNewer(a: string, b: string): boolean {
  const parts = (v: string) => v.replace(/^v/i, '').split(/[.-]/).map(n => parseInt(n, 10) || 0)
  const x = parts(a), y = parts(b)
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    if ((x[i] ?? 0) !== (y[i] ?? 0)) return (x[i] ?? 0) > (y[i] ?? 0)
  }
  return false
}

window.studio.onUpdateAvailable(version => set(version))
// Once this version is installed, a remembered update is no longer new.
if (available) void window.studio.appVersion().then(current => { if (available && !isNewer(available, String(current))) set(null) }).catch(() => undefined)

export function useAvailableUpdate(): string | null {
  return useSyncExternalStore(cb => { listeners.add(cb); return () => listeners.delete(cb) }, () => available)
}
