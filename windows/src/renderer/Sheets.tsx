import { LogoMark, logoUrl } from './LogoMark'
import { languages, tr } from '../shared/i18n'
import { flush } from './store'
import { ShortcutsSheet } from './Shortcuts'
import { useEffect, useMemo, useState } from 'react'
import {
  Library, Project, SectionKind, TemplateSection, UUID, deleteTemplate, kindOf, kindTitle, moveItem, renewIdentifiers, saveTemplate, search, sectionAssets, projectFiles,
  selectSection, setInfo, setTemplate,
} from '../shared/model'
import { edit, navigate, useApp } from './store'
import { setSettings, useSettings, getSettings } from './settings'
import { ColorWell, Icon, IconButton, MenuButton, Sheet, Toggle, sectionIcon, setUI, useUI } from './ui'
import { assetUrl } from './media'
import { addFonts } from './Moodboard'
import { exportDeck } from './exporting'
import { templateKinds } from './Sidebar'
import { InfoSheet, PaletteSheet, PresentView, ShotSheet, SketchSheet } from './MediaSheets'
import { startTour } from './Tour'

export function Sheets() {
  const ui = useUI(u => u)
  return (
    <>
      {ui.search && <SearchSheet />}
      {ui.settings && <SettingsSheet />}
      {ui.shortcuts && <ShortcutsSheet />}
      {ui.templates && <TemplatesSheet />}
      {ui.saveTemplate && <SaveTemplateSheet projectID={ui.saveTemplate} />}
      {ui.deck && <DeckSheet />}
      {ui.recovery && <RecoverySheet />}
      {ui.installedFonts && <InstalledFontsSheet sectionID={ui.installedFonts.sectionID} />}
      {ui.info && <InfoSheet asset={ui.info} />}
      {ui.shot && <ShotSheet {...ui.shot} />}
      {ui.palette && <PaletteSheet {...ui.palette} />}
      {ui.sketch && <SketchSheet {...ui.sketch} />}
      {ui.present && <PresentView {...ui.present} />}
    </>
  )
}

// MARK: Search

function SearchSheet() {
  const lib = useApp(s => s.lib)
  const [query, setQuery] = useState('')
  const results = useMemo(() => search(lib, query), [lib, query])
  const close = () => setUI({ search: false })
  const open = (r: (typeof results)[number]) => {
    setUI({ reveal: r.itemID, search: false })
    navigate(l => { l.selectedProjectID = r.projectID; const p = l.projects.find(x => x.id === r.projectID); if (p) selectSection(p, r.sectionID) })
  }
  return (
    <Sheet onClose={close} width={520} className="search">
      <div className="search-head">
        <Icon name="search" size={14} />
        <input autoFocus className="grow" placeholder={tr('Search tags, descriptions, text, sources…')} aria-label={tr('Search')} value={query}
          onChange={e => setQuery(e.target.value)} onKeyDown={e => { if (e.key === 'Enter' && results[0]) open(results[0]) }} />
        <button className="btn" onClick={close}>{tr('Close')}</button>
      </div>
      <div className="results">
        {results.map(r => (
          <button key={`${r.sectionID}-${r.itemID}`} className="result" onClick={() => open(r)}>
            {r.asset && r.asset.duration === undefined ? <img src={assetUrl(r.asset.fileName)} alt="" />
              : r.asset ? <video className="thumb" src={assetUrl(r.asset.fileName)} preload="metadata" muted /> : <span className="thumb"><Icon name="aa" size={16} /></span>}
            <span className="t"><span className="ellipsis">{r.title || tr('Untitled')}</span><span className="caption ellipsis">{r.location}</span></span>
          </button>
        ))}
        {!results.length && <p className="none">{query ? tr('No matches') : tr('Find a reference in any project.')}</p>}
      </div>
    </Sheet>
  )
}

// MARK: Settings

const accents: [string, string][] = [
  [tr('Match Windows'), ''], [tr('Yellow'), '#EDFF00'], [tr('Blue'), '#0A84FF'], [tr('Purple'), '#8E5CD9'], [tr('Pink'), '#E8508B'],
  [tr('Red'), '#D64541'], [tr('Orange'), '#E8862E'], [tr('Green'), '#3FA66A'], [tr('Graphite'), '#8C8C8C'],
]

/** The window is loaded again, so that every label is made anew in the chosen language. */
async function changeLanguage(language: string) {
  setSettings({ language })
  await flush()
  await window.studio.reload()
}

function SettingsSheet() {
  const s = useSettings()
  const [problem, setProblem] = useState<string>()
  const [version, setVersion] = useState('')
  useEffect(() => { void window.studio.appVersion().then(setVersion) }, [])
  const close = () => setUI({ settings: false })
  const shown = /^#[0-9a-f]{6}$/i.test(s.accent) ? s.accent : getComputedStyle(document.documentElement).getPropertyValue('--accent').trim().toUpperCase()
  const choosePicture = async () => {
    try {
      const name = await window.studio.chooseBackground()
      if (name) { setSettings({ background: name }); setProblem(undefined) }
    } catch { setProblem(tr('That file couldn’t be used as a picture.')) }
  }
  const [logoProblem, setLogoProblem] = useState<string>()
  const chooseLogo = async () => {
    try {
      const name = await window.studio.chooseLogo()
      if (!name) return
      // Only a file that actually draws replaces the current logo.
      const image = new Image()
      image.src = logoUrl(name)
      await image.decode()
      setSettings({ logo: name }); setLogoProblem(undefined)
      await window.studio.keepLogo(name)
    } catch {
      setLogoProblem(tr('That file couldn’t be used as a picture.'))
      await window.studio.keepLogo(getSettings().logo)
    }
  }
  return (
    <Sheet onClose={close} width={460} className="settings">
      <div className="settings-head">{tr('Frames Settings')}<IconButton name="x" size={12} title={tr('Close')} onClick={close} /></div>
      <div className="group">
        <div className="setting"><span>{tr('Theme')}</span>
          <div className="seg">{(['system', 'light', 'dark', 'black'] as const).map(t => <button key={t} className={s.theme === t ? 'on' : ''} aria-pressed={s.theme === t} onClick={() => setSettings({ theme: t })}>{tr(t === 'system' ? 'System' : t === 'light' ? 'Light' : t === 'dark' ? 'Dark' : 'Black')}</button>)}</div>
        </div>
        <div className="setting"><span>{tr('Accent')}</span>
          <div className="row" style={{ gap: 4 }}>
            {accents.map(([name, hex]) => (
              <button key={name} className={`swatch-btn ${s.accent.toUpperCase() === hex ? 'on' : ''}`} title={name} aria-label={name} aria-pressed={s.accent.toUpperCase() === hex} onClick={() => setSettings({ accent: hex })}>
                <i style={{ background: hex || 'conic-gradient(red, yellow, green, blue, purple, red)' }} />
              </button>
            ))}
          </div>
        </div>
        <div className="setting"><span>{tr('Custom accent')}</span><ColorWell value={shown} onPick={hex => setSettings({ accent: hex })} /></div>
        <div className="setting"><span>{tr('Language')}</span>
          <select value={s.language} aria-label={tr('Language')} onChange={e => void changeLanguage(e.target.value)}>
            <option value="system">{tr('System')}</option>
            {Object.entries(languages).map(([code, name]) => <option key={code} value={code}>{name}</option>)}
          </select>
        </div>
        <div className="setting"><span>{tr('Keyboard Shortcuts')}</span><button className="btn" onClick={() => setUI({ settings: false, shortcuts: true })}>{tr('Show')}</button></div>
      </div>

      <div className="group-title">{tr('Tour')}</div>
      <div className="group">
        <div className="setting"><span>{tr('A walk through every part of the window')}</span><button className="btn" onClick={() => { close(); startTour() }}>{tr('Show Tour')}</button></div>
      </div>

      <div className="group-title">{tr('Updates')}</div>
      <div className="group">
        <div className="setting"><span>{tr('Check for updates automatically')}</span><Toggle label={tr('Check for updates automatically')} on={s.autoUpdate} onChange={autoUpdate => setSettings({ autoUpdate })} /></div>
        <div className="setting">
          <span className="caption">{tr('Version {0}', version)}</span>
          <span className="grow" />
          <button className="btn" onClick={() => void window.studio.checkForUpdates()}>{tr('Check for Updates…')}</button>
        </div>
        <div className="setting"><span className="caption">{tr('Updating replaces the app only. Your projects and files stay as they are.')}</span></div>
      </div>

      {/* Android has nowhere to keep a logo of your own. */}
      {window.studio.platform !== 'android' && <>
        <div className="group-title">{tr('Logo')}</div>
        <div className="group">
          <div className="setting" style={{ justifyContent: 'flex-start', gap: 8 }}>
            <LogoMark size={28} />
            <button className="btn" onClick={() => void chooseLogo()}>{s.logo ? tr('Change Picture…') : tr('Choose Picture…')}</button>
            {s.logo && <button className="btn" onClick={() => { setSettings({ logo: '' }); setLogoProblem(undefined); void window.studio.keepLogo('') }}>{tr('Use Neptun Logo')}</button>}
          </div>
          <div className="setting"><span className="caption">{logoProblem ?? tr('Shown above the sidebar. A square picture or SVG works best.')}</span></div>
        </div>
      </>}

      <div className="group-title">{tr('Background picture')}</div>
      <div className="group">
        <div className="setting" style={{ justifyContent: 'flex-start' }}>
          <button className="btn" onClick={() => void choosePicture()}>{s.background ? tr('Change Picture…') : tr('Choose Picture…')}</button>
          {s.background && <button className="btn" onClick={async () => { await window.studio.clearBackground(); setSettings({ background: '' }) }}>{tr('Remove')}</button>}
        </div>
        {s.background && <div className="setting"><span>{tr('Dimming')}</span><input type="range" aria-label={tr('Dimming')} min={0} max={0.9} step={0.01} value={s.dim} style={{ width: 180 }} onChange={e => setSettings({ dim: +e.target.value })} /></div>}
        <div className="setting"><span className={`caption ${problem ? 'problem' : ''}`}>{problem ?? tr('Shown behind the sidebar and around the workspace, never inside it.')}</span></div>
      </div>

      <ArenaSettings />
    </Sheet>
  )
}

function ArenaSettings() {
  const [token, setToken] = useState('')
  const [state, setState] = useState<{ connected: boolean; user?: { name: string }; problem?: string }>()
  const [busy, setBusy] = useState(false)
  useEffect(() => { void window.studio.arenaToken().then(setState) }, [])
  const connect = async () => {
    if (!token.trim() || busy) return
    setBusy(true)
    try { setState(await window.studio.setArenaToken(token.trim())); setToken('') }
    catch (e) { setState({ connected: false, problem: (e as Error).message.replace(/^Error invoking remote method '[^']+': (Error: )?/, '') }) }
    finally { setBusy(false) }
  }
  return (
    <>
      <div className="group-title">Are.na</div>
      <div className="group">
        {state?.connected ? (
          <div className="setting"><span>{state.user ? tr('Connected as {0}', state.user.name) : tr('Connected')}</span><button className="btn" onClick={async () => setState(await window.studio.setArenaToken(null))}>{tr('Disconnect')}</button></div>
        ) : <>
          <div className="setting"><input type="password" placeholder={tr('Personal access token')} aria-label={tr('Personal access token')} value={token} onChange={e => setToken(e.target.value)} onKeyDown={e => { if (e.key === 'Enter') void connect() }} /></div>
          <div className="setting">
            <button className="link" onClick={() => void window.studio.openExternal('https://www.are.na/settings/personal-access-tokens')}>{tr('Create a token on are.na')}</button>
            <span className="grow" />
            {busy && <span className="spinner" />}
            <button className="btn" disabled={busy} onClick={() => void connect()}>{tr('Connect')}</button>
          </div>
          <div className="setting"><span className="caption">{tr('Read access is enough. The token is stored encrypted on this computer.')}</span></div>
        </>}
        {state?.problem && <div className="setting"><span className="caption problem">{state.problem}</span></div>}
      </div>
    </>
  )
}

// MARK: Pitch deck

function DeckSheet() {
  const project = useApp(s => s.lib.projects.find(p => p.id === s.lib.selectedProjectID))
  const [chosen, setChosen] = useState(() => new Set(project?.sections.filter(s => sectionAssets(s).length).map(s => s.id)))
  const [subtitle, setSubtitle] = useState('')
  const [dark, setDark] = useState(false)
  const close = () => setUI({ deck: false })
  if (!project) return null
  return (
    <Sheet title={tr('Pitch Deck')} onClose={close} width={380} footer={<>
      <button className="btn" onClick={close}>{tr('Cancel')}</button>
      <button className="btn primary" disabled={!chosen.size} onClick={() => { close(); void exportDeck(project, chosen, subtitle, dark) }}>{tr('Export PDF…')}</button>
    </>}>
      <div className="column">
        <input placeholder={tr('Subtitle on the cover')} aria-label={tr('Subtitle on the cover')} value={subtitle} onChange={e => setSubtitle(e.target.value)} />
        {project.sections.map(s => (
          <label key={s.id} className="checkbox"><input type="checkbox" checked={chosen.has(s.id)}
            onChange={e => setChosen(old => { const next = new Set(old); if (e.target.checked) next.add(s.id); else next.delete(s.id); return next })} />{s.name}</label>
        ))}
        <label className="checkbox"><input type="checkbox" checked={dark} onChange={e => setDark(e.target.checked)} />{tr('Dark moodboard pages')}</label>
        <p className="caption">{tr('Pages follow the order of your section tabs. Empty sections are left out.')}</p>
      </div>
    </Sheet>
  )
}

// MARK: Templates

function SaveTemplateSheet({ projectID }: { projectID: UUID }) {
  const [name, setName] = useState(useApp(s => s.lib.projects.find(p => p.id === projectID)?.name) ?? '')
  const [content, setContent] = useState(false)
  const close = () => setUI({ saveTemplate: undefined })
  const save = () => { if (!name.trim()) return; edit(l => { saveTemplate(l, projectID, name.trim(), content) }); close() }
  return (
    <Sheet title={tr('Save as Template')} onClose={close} width={400} footer={<><button className="btn" onClick={close}>{tr('Cancel')}</button><button className="btn primary" disabled={!name.trim()} onClick={save}>{tr('Save')}</button></>}>
      <div className="column">
        <input autoFocus placeholder={tr('Template name')} aria-label={tr('Template name')} value={name} onChange={e => setName(e.target.value)} onKeyDown={e => { if (e.key === 'Enter') save() }} />
        <label className="checkbox"><input type="checkbox" checked={content} onChange={e => setContent(e.target.checked)} />{tr('Include images, text, sketches and soundtrack')}</label>
        <p className="caption">{content ? tr('New projects start as a copy of everything here.') : tr('New projects get the same sections and board settings, empty.')}</p>
      </div>
    </Sheet>
  )
}

interface Row { key: string; id?: UUID; name: string; kind: SectionKind }
interface Draft { id?: UUID; name: string; rows: Row[] }

function TemplatesSheet() {
  const templates = useApp(s => s.lib.templates) ?? []
  const [draft, setDraft] = useState<Draft>()
  const close = () => setUI({ templates: false })
  if (draft) return <TemplateEditor initial={draft} onClose={() => setDraft(undefined)} />
  const blank = (): Draft => ({ name: '', rows: [{ key: crypto.randomUUID(), name: tr('Moodboard'), kind: 'moodboard' }] })
  return (
    <Sheet title={tr('My Templates')} onClose={close} width={440} footer={<><button className="btn" onClick={() => setDraft(blank())}>{tr('New Template')}</button><span className="grow" /><button className="btn primary" onClick={close}>{tr('Done')}</button></>}>
      <div className="list" style={{ height: 240 }}>
        {!templates.length && <p className="secondary list-row">{tr('None yet. Make one here, or right-click a project and choose Save as Template.')}</p>}
        {templates.map(t => (
          <div key={t.id} className="list-row">
            <div className="grow"><div className="ellipsis">{t.name}</div><div className="caption ellipsis">{t.project.sections.map(s => s.name).join(', ')}</div></div>
            <button className="btn" onClick={() => setDraft({ id: t.id, name: t.name, rows: t.project.sections.map(s => ({ key: s.id, id: s.id, name: s.name, kind: kindOf(s) })) })}>{tr('Edit')}</button>
            <button className="btn danger" onClick={() => edit(l => deleteTemplate(l, t.id))}>{tr('Delete')}</button>
          </div>
        ))}
      </div>
    </Sheet>
  )
}

function TemplateEditor({ initial, onClose }: { initial: Draft; onClose: () => void }) {
  const [draft, setDraft] = useState(initial)
  const set = (i: number, patch: Partial<Row>) => setDraft(d => ({ ...d, rows: d.rows.map((r, k) => (k === i ? { ...r, ...patch } : r)) }))
  const save = () => {
    const sections: TemplateSection[] = draft.rows.map(r => ({ id: r.id, name: r.name.trim() || tr(kindTitle[r.kind]), kind: r.kind }))
    edit(l => setTemplate(l, draft.id, draft.name.trim(), sections))
    onClose()
  }
  return (
    <Sheet title={draft.id ? tr('Edit Template') : tr('New Template')} onClose={onClose} width={440}
      footer={<><button className="btn" onClick={() => setDraft(d => ({ ...d, rows: [...d.rows, { key: crypto.randomUUID(), name: '', kind: 'moodboard' }] }))}>{tr('Add Section')}</button><span className="grow" />
        <button className="btn" onClick={onClose}>{tr('Cancel')}</button><button className="btn primary" disabled={!draft.name.trim() || !draft.rows.length} onClick={save}>{tr('Save')}</button></>}>
      <div className="column">
        <input autoFocus placeholder={tr('Template name')} aria-label={tr('Template name')} value={draft.name} onChange={e => setDraft({ ...draft, name: e.target.value })} />
        <p className="caption secondary">{tr('Choose the sections a new project starts with, and drag to reorder them.')}</p>
        <div className="list" style={{ height: 240 }}>
          {draft.rows.map((r, i) => (
            <div key={r.key} className="list-row" onDragOver={e => e.preventDefault()}
              onDrop={e => { e.preventDefault(); const from = e.dataTransfer.getData('text/plain'); if (from) setDraft(d => { const rows = [...d.rows]; moveItem(rows, +from, i); return { ...d, rows } }) }}>
              <span className="secondary" draggable title={tr('Drag to reorder')} onDragStart={e => e.dataTransfer.setData('text/plain', String(i))}><Icon name="handle" size={12} /></span>
              <MenuButton className="icon-btn" title={r.id ? tr(kindTitle[r.kind]) : tr('Kind of section')}
                items={r.id ? [{ label: tr(kindTitle[r.kind]), disabled: true }] : templateKinds.map(k => ({ label: tr(kindTitle[k]), icon: sectionIcon[k], onClick: () => set(i, { kind: k }) }))}>
                <Icon name={sectionIcon[r.kind]} size={13} />
              </MenuButton>
              <input className="grow" value={r.name} placeholder={tr(kindTitle[r.kind])} aria-label={tr('Section name')} onChange={e => set(i, { name: e.target.value })} />
              <IconButton name="minus" title={tr('Remove section')} onClick={() => setDraft(d => ({ ...d, rows: d.rows.filter((_, k) => k !== i) }))} />
            </div>
          ))}
        </div>
      </div>
    </Sheet>
  )
}

// MARK: Automatic backups

/** Adds a project from a backup as a copy beside what is there now. */
function recover(project: Project, from: Library, label: string) {
  const copy = structuredClone(project)
  renewIdentifiers(copy)
  copy.name += ` (${label})`
  edit(lib => {
    lib.projects.push(copy)
    lib.selectedProjectID = copy.id
    for (const name of projectFiles(copy)) {
      const info = from.info?.[name]
      if (info && !lib.info?.[name]) setInfo(lib, name, info)
    }
  })
}

function RecoverySheet() {
  const [list, setList] = useState<{ date: string; library: Library }[]>()
  const close = () => setUI({ recovery: false })
  useEffect(() => { void window.studio.snapshots().then(setList) }, [])
  return (
    <Sheet title={tr('Automatic Backups')} onClose={close} width={420} footer={<button className="btn" onClick={close}>{tr('Close')}</button>}>
      <p className="caption" style={{ marginBottom: 12 }}>{tr('Each is your library as it was before that day’s first change. Recovering adds a copy; nothing is replaced.')}</p>
      <div className="list" style={{ height: 280 }}>
        {list?.map(s => (
          <div key={s.date}>
            <div className="list-section">{s.date}</div>
            {s.library.projects.map(p => (
              <div key={p.id} className="list-row"><span className="grow ellipsis">{p.name}</span><button className="btn" onClick={() => { recover(p, s.library, s.date); close() }}>{tr('Recover')}</button></div>
            ))}
          </div>
        ))}
        {list && !list.length && <p className="secondary list-row">{tr('The first backup is made at your next change.')}</p>}
      </div>
    </Sheet>
  )
}

// MARK: Installed fonts

type LocalFont = { family: string; style: string; postscriptName: string }

function InstalledFontsSheet({ sectionID }: { sectionID: UUID }) {
  const project = useApp(s => s.lib.projects.find(p => p.sections.some(x => x.id === sectionID)))
  const [fonts, setFonts] = useState<LocalFont[]>()
  const [problem, setProblem] = useState<string>()
  const [query, setQuery] = useState('')
  const [chosen, setChosen] = useState<Set<string>>(new Set())
  const close = () => setUI({ installedFonts: undefined })
  useEffect(() => {
    const unavailable = () => setProblem(tr('Installed fonts can’t be listed here. Add a folder of fonts instead.'))
    if (!window.queryLocalFonts) return unavailable()
    window.queryLocalFonts().then(setFonts).catch(unavailable)
  }, [])
  const families = useMemo(() => [...new Set((fonts ?? []).map(f => f.family))].sort((a, b) => a.localeCompare(b)), [fonts])
  const add = () => {
    if (!project) return
    // Every style of a family, to a sensible number.
    const faces = [...chosen].sort().flatMap(family => (fonts ?? []).filter(f => f.family === family).slice(0, 12))
    close()
    addFonts(project.id, sectionID, faces.map(f => ({ postScript: f.postscriptName, family: f.family, style: f.style })))
  }
  return (
    <Sheet title={tr('Installed Fonts')} onClose={close} width={400}>
      <div className="column">
        <input autoFocus placeholder={tr('Search')} aria-label={tr('Search')} value={query} onChange={e => setQuery(e.target.value)} />
        <div className="list" style={{ height: 300 }}>
          {problem && <p className="secondary list-row">{problem}</p>}
          {families.filter(f => f.toLowerCase().includes(query.toLowerCase())).map(family => (
            <button key={family} className="list-row" aria-pressed={chosen.has(family)}
              onClick={() => setChosen(old => { const next = new Set(old); if (!next.delete(family)) next.add(family); return next })}>
              {/* Off-screen names aren't drawn, so hundreds of fonts don't all load at once. */}
              <span className="grow ellipsis" style={{ fontFamily: `'${family}'`, fontSize: 14, contentVisibility: 'auto' }}>{family}</span>
              {chosen.has(family) && <Icon name="check" size={12} />}
            </button>
          ))}
        </div>
      </div>
      <div className="sheet-footer">
        <span className="caption grow">{tr('{0} chosen', chosen.size)}</span>
        <button className="btn" onClick={close}>{tr('Cancel')}</button>
        <button className="btn primary" disabled={!chosen.size} onClick={add}>{tr('Add')}</button>
      </div>
    </Sheet>
  )
}
