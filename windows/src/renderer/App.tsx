import { tr } from '../shared/i18n'
import { useEffect, useState } from 'react'
import { boot, edit, getState, redo, setActivity, undo, useApp, warn } from './store'
import { getSettings, setSettings, useSettings } from './settings'
import { Sidebar, createProject } from './Sidebar'
import { AreasView } from './Areas'
import { addPreset, reveal, selectPresetAt, showNotes, toggleBrowse, toggleNotes } from './areaState'
import { toggleFloating, useWindowFloat } from './WindowFloat'
import { newNote } from './Notes'
export { newNote }
import { Sheets } from './Sheets'
import { backgroundUrl } from './media'
import { Sheet, isTyping, modalOpen, setUI } from './ui'
import { openProjectFile, backUp } from './files'
import { exportSection } from './exporting'
import { addSection, selectedProject, storyboardOf } from '../shared/model'

import { inkOn } from './colours'
import { Tour, startTour, startTourIfFirstLaunch } from './Tour'

/** Presents the project's first storyboard, as Ctrl+Enter does on the Mac. */
function presentStoryboard() {
  const section = selectedProject(getState().lib)?.sections.find(s => storyboardOf(s)?.frames.length)
  if (section) setUI({ present: { from: 0, sectionID: section.id } })
}

function menuCommand(c: string) {
  const p = selectedProject(getState().lib)
  switch (c) {
    case 'new-project': createProject(); break
    case 'undo': case 'redo':
      if (isTyping(document.activeElement)) document.execCommand(c)
      else if (!modalOpen()) (c === 'undo' ? undo : redo)()
      break
    case 'new-section': if (p) {
      // A new section is brought on screen.
      let id = ''
      edit(l => { id = addSection(l.projects.find(x => x.id === p.id)!, 'moodboard', tr('Moodboard')) })
      reveal(id)
    } break
    case 'new-note': newNote(); break
    case 'notes': toggleNotes(); break
    case 'new-preset': addPreset(); break
    case 'float': toggleFloating(); break
    case 'export': void exportSection(); break
    case 'present': presentStoryboard(); break
    case 'save-template': if (p) setUI({ saveTemplate: p.id }); break
    case 'deck': if (p) setUI({ deck: true }); break
    case 'back-up': void backUp(); break
    case 'open-project': void openProjectFile(); break
    case 'recover': setUI({ recovery: true }); break
    case 'templates': setUI({ templates: true }); break
    case 'settings': setUI({ settings: true }); break
    case 'shortcuts': setUI({ shortcuts: true }); break
    case 'tour': setUI({ settings: false }); startTour(); break
    case 'find': setUI({ search: true }); break
    case 'browser': toggleBrowse(); break
    case 'sidebar': setSettings({ sidebarHidden: !getSettings().sidebarHidden }); break
  }
}

// Registered once: the preload has no way to take a listener away again.
window.studio.onOpenFile(p => { void openProjectFile(p) })
window.studio.onMenu(menuCommand)
// While a new version downloads, the progress is shown like any other activity.
window.studio.onUpdateProgress(percent => setActivity(percent < 100 ? tr('Downloading the update… {0}%', String(percent)) : undefined))

function Projectless() {
  const project = useApp(s => selectedProject(s.lib))
  if (project) return <AreasView key={project.id} project={project} />
  return (
    <main className="main areas-main"><div className="preset-bar drag" /><div className="board"><div className="no-projects"><span className="secondary">{tr('No projects')}</span><button className="btn" onClick={() => createProject()}>{tr('New Project')}</button></div></div></main>
  )
}

export function App() {
  const ready = useApp(s => s.ready)
  const warning = useApp(s => s.warning)
  const notice = useApp(s => s.notice)
  const activity = useApp(s => s.activity)
  const settings = useSettings()
  const [system, setSystem] = useState(matchMedia('(prefers-color-scheme: dark)').matches)
  const [systemAccent, setSystemAccent] = useState('#0A84FF')
  const win = window.studio.platform === 'win32'

  useEffect(() => { void boot() }, [])
  useEffect(() => {
    if (!ready) return
    const timer = setTimeout(startTourIfFirstLaunch, 600)
    return () => clearTimeout(timer)
  }, [ready])
  useWindowFloat()
  useEffect(() => {
    const m = matchMedia('(prefers-color-scheme: dark)'), on = () => setSystem(m.matches)
    m.addEventListener('change', on)
    return () => m.removeEventListener('change', on)
  }, [])
  useEffect(() => {
    const read = () => void window.studio.systemAccent().then(setSystemAccent)
    read()
    addEventListener('focus', read)
    return () => removeEventListener('focus', read)
  }, [])
  useEffect(() => { void window.studio.setTheme(settings.theme) }, [settings.theme])
  const scheme = settings.theme === 'system' ? (system ? 'dark' : 'light') : settings.theme === 'black' ? 'dark' : settings.theme
  const black = settings.theme === 'black'
  useEffect(() => {
    document.documentElement.dataset.scheme = scheme
    if (black) document.documentElement.dataset.black = ''; else delete document.documentElement.dataset.black
    const accent = /^#[0-9a-f]{6}$/i.test(settings.accent) ? settings.accent : systemAccent
    document.documentElement.style.setProperty('--accent', accent)
    document.documentElement.style.setProperty('--accent-ink', inkOn(accent))
    void window.studio.setTitleBarColors(scheme === 'dark' ? '#ffffff' : '#000000')
  }, [scheme, black, settings.accent, systemAccent])

  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      // Ctrl+1 to Ctrl+9 switch layout presets, even while typing, like a menu shortcut.
      if ((e.ctrlKey || e.metaKey) && !e.shiftKey && !e.altKey && /^[1-9]$/.test(e.key) && !modalOpen()) { e.preventDefault(); selectPresetAt(Number(e.key) - 1); return }
      if (isTyping(e.target) || modalOpen() || !(e.ctrlKey || e.metaKey)) return
      const k = e.key.toLowerCase()
      if (k === 'z') { e.preventDefault(); if (e.shiftKey) redo(); else undo() }
      else if (k === 'y') { e.preventDefault(); redo() }
    }
    addEventListener('keydown', key)
    return () => removeEventListener('keydown', key)
  }, [])

  if (!ready) return <div className="window" />
  return (
    <div className={`window ${win ? 'win' : ''}`}>
      {settings.background && <>
        <div className="bg-layer" style={{ backgroundImage: `url("${backgroundUrl(settings.background)}")` }} />
        <div className="bg-dim" style={{ opacity: settings.dim }} />
      </>}
      {!settings.sidebarHidden && <Sidebar />}
      <Projectless />
      {(notice || activity) && <div className="notice">{!notice && <span className="spinner" />}{notice ?? activity}</div>}
      <Sheets />
      <Tour />
      {warning && <Sheet title="Frames" width={340} onClose={() => warn(undefined)} footer={<button className="btn primary" autoFocus onClick={() => warn(undefined)}>{tr('OK')}</button>}>
        <p className="secondary">{warning}</p>
      </Sheet>}
    </div>
  )
}
