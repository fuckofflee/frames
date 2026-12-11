import { Boundary } from './Boundary'
import { tr } from '../shared/i18n'
import { createContext, useRef, useState } from 'react'
import { Area, AreaAxis, AreaNode, leaves } from '../shared/areas'
import { BoardSection, Project, SectionKind, addSection, kindOf, kindTitle, moodboardOf, paletteOf, storyboardOf } from '../shared/model'
import { edit } from './store'
import {
  addPreset, closeArea, currentPreset, deletePreset, duplicatePreset, isSingle, movePreset, renamePreset, selectPreset, setActiveArea, setAreaKind,
  setAreaSection, setFraction, splitArea, toggleMaximized, useAreas,
} from './areaState'
import { Icon, IconButton, MenuButton, MenuItem, Rename, divider, endTextEditing, sectionIcon, useContextMenu } from './ui'
import { setSettings, useSettings } from './settings'
import { sectionKinds } from './Sidebar'
import { MoodboardView } from './Moodboard'
import { StoryboardView } from './Storyboard'
import { PaletteView } from './PaletteView'
import { NotesArea } from './Notes'
import { BrowsePanel } from './BrowsePanel'
import { WindowFloatControl } from './WindowFloat'

/** The area a board is drawn in, so only the one being worked in answers the keyboard. */
export const AreaContext = createContext<string | undefined>(undefined)

/** The project's window content: the layout presets on top, then the preset's areas, which can be split, resized and changed. */
export function AreasView({ project }: { project: Project }) {
  const areas = useAreas()
  const preset = currentPreset(areas)
  const maximized = areas.maximized ? leaves(preset.root).find(a => a.id === areas.maximized) : undefined
  return (
    <main className="main areas-main">
      <PresetBar />
      <div className="areas" key={preset.id}>
        {maximized ? <AreaLeaf area={maximized} project={project} /> : <AreaNodeView node={preset.root} project={project} />}
      </div>
    </main>
  )
}

/** The tabs above the areas: one per layout preset. Whatever is changed in the areas is kept in the preset showing; the + adds a preset from the current layout. */
function PresetBar() {
  const areas = useAreas()
  const settings = useSettings()
  const [renaming, setRenaming] = useState<string>()
  const menu = useContextMenu()
  return (
    <div className={`preset-bar drag ${settings.sidebarHidden ? 'bare' : ''}`}>
      {settings.sidebarHidden && <>
        <IconButton name="sidebar" title={tr('Show the sidebar (Ctrl+Alt+S)')} onClick={() => setSettings({ sidebarHidden: false })} />
        <WindowFloatControl />
      </>}
      <div className="presets no-drag">
        {areas.presets.map((preset, index) => {
          const selected = preset.id === areas.currentID
          return (
            <div key={preset.id} className={`preset ${selected ? 'selected sel' : ''}`} draggable={renaming !== preset.id} role="tab" aria-selected={selected}
              title={tr('Layout preset: double-click to rename, drag to reorder') + (index < 9 ? ` (Ctrl+${index + 1})` : '')}
              onClick={() => { endTextEditing(); selectPreset(preset.id) }}
              onDoubleClick={() => setRenaming(preset.id)}
              onDragStart={e => e.dataTransfer.setData('text/plain', `preset:${preset.id}`)}
              onDragOver={e => e.preventDefault()}
              onDrop={e => { const t = e.dataTransfer.getData('text/plain'); if (t.startsWith('preset:')) { e.preventDefault(); movePreset(t.slice(7), preset.id) } }}
              onContextMenu={e => menu.open(e, [
                { label: tr('Rename'), onClick: () => setRenaming(preset.id) },
                { label: tr('Duplicate'), onClick: () => duplicatePreset(preset.id) },
                divider,
                { label: tr('Delete Preset'), danger: true, disabled: areas.presets.length < 2, onClick: () => deletePreset(preset.id) },
              ])}>
              {renaming === preset.id
                ? <Rename initial={preset.name} style={{ width: 120 }} onDone={n => { setRenaming(undefined); if (n) renamePreset(preset.id, n) }} />
                : <span>{preset.name}</span>}
              {areas.presets.length > 1 && renaming !== preset.id &&
                <button className="x" title={tr('Delete this preset')} aria-label={tr('Delete this preset')} onClick={e => { e.stopPropagation(); deletePreset(preset.id) }}><Icon name="x" size={8} /></button>}
            </div>
          )
        })}
        <button className="icon-btn add-tab" title={tr('New layout preset from the current one')} aria-label={tr('New layout preset from the current one')}
          onClick={() => setRenaming(addPreset())}><Icon name="plus" size={13} /></button>
      </div>
      <div className="push" />
      {menu.element}
    </div>
  )
}

function AreaNodeView({ node, project }: { node: AreaNode; project: Project }) {
  if ('leaf' in node) return <AreaLeaf area={node.leaf._0} project={project} />
  return <AreaSplit {...node.split} project={project} />
}

const seam = 6
/** Two layouts with a draggable seam between them. */
function AreaSplit({ id, axis, fraction, first, second, project }: { id: string; axis: AreaAxis; fraction: number; first: AreaNode; second: AreaNode; project: Project }) {
  const box = useRef<HTMLDivElement>(null)
  const [dragging, setDragging] = useState(false)
  const horizontal = axis === 'horizontal'
  // The smallest an area gets, so its controls stay usable.
  const minimum = horizontal ? 240 : 160
  const startDrag = (e: React.PointerEvent) => {
    e.preventDefault()
    const el = box.current!
    const r = el.getBoundingClientRect()
    const total = (horizontal ? r.width : r.height) - seam
    const low = Math.min(minimum, total / 2), high = Math.max(total - minimum, total / 2)
    setDragging(true)
    const move = (m: PointerEvent) => {
      const at = horizontal ? m.clientX - r.left : m.clientY - r.top
      setFraction(id, Math.min(Math.max(at - seam / 2, low), high) / Math.max(total, 1))
    }
    const up = () => { setDragging(false); removeEventListener('pointermove', move); removeEventListener('pointerup', up) }
    addEventListener('pointermove', move); addEventListener('pointerup', up)
  }
  const share = `calc((100% - ${seam}px) * ${Math.min(Math.max(fraction, 0.05), 0.95)})`
  return (
    <div ref={box} className={`area-split ${axis} ${dragging ? 'live' : ''}`}>
      <div className="area-part" style={{ flex: `0 0 ${share}`, minWidth: horizontal ? Math.min(minimum, 120) : undefined, minHeight: horizontal ? undefined : Math.min(minimum, 100) }}>
        <AreaNodeView node={first} project={project} />
      </div>
      <div className="area-seam no-drag" title={tr('Drag to resize')} onPointerDown={startDrag}><i /></div>
      <div className="area-part grow"><AreaNodeView node={second} project={project} /></div>
    </div>
  )
}

/** The section a board area shows: its own, or the one picked in the sidebar. */
export const areaSection = (area: Area, project: Project): BoardSection =>
  project.sections.find(s => s.id === area.sectionID) ?? project.sections.find(s => s.id === project.selectedSectionID) ?? project.sections[0]

/** One area: a rounded frame with a bar on top, drawn as its kind. */
function AreaLeaf({ area, project }: { area: Area; project: Project }) {
  const settings = useSettings()
  return (
    <AreaContext.Provider value={area.id}>
      <section className={`area ${settings.background ? 'over-picture' : ''}`} onPointerDownCapture={() => setActiveArea(area.id)} onFocusCapture={() => setActiveArea(area.id)}>
        {area.kind === 'board' && <BoardArea area={area} project={project} />}
        {area.kind === 'notes' && <>
          <div className="area-head">
            <AreaMenu area={area} project={project} />
            <span className="area-title">{tr('Notes')}</span>
            <div className="push" />
            <AreaButtons area={area} />
          </div>
          <NotesArea project={project} />
        </>}
        {area.kind === 'browse' && <BrowsePanel areaMenu={<AreaMenu area={area} project={project} />} areaButtons={<AreaButtons area={area} />} />}
      </section>
    </AreaContext.Provider>
  )
}

function BoardArea({ area, project }: { area: Area; project: Project }) {
  const section = areaSection(area, project)
  const mood = moodboardOf(section), board = storyboardOf(section), palette = paletteOf(section)
  const other = project.sections.find(s => s.id !== section.id)
  return <>
    <div className="area-head">
      <AreaMenu area={area} project={project} />
      <SectionTitleMenu area={area} project={project} section={section} />
      <div className="push" />
      <AreaButtons area={area} />
    </div>
    <div className="board" key={section.id}>
      <Boundary resetLabel={tr('Show Another Section')} onReset={other ? () => {
        edit(l => { const p = l.projects.find(x => x.id === project.id); if (p) p.selectedSectionID = other.id })
        setAreaSection(area.id, other.id)
      } : undefined}>
        {board && <StoryboardView project={project} section={section} board={board} />}
        {mood && <MoodboardView project={project} section={section} board={mood} />}
        {palette && <PaletteView project={project} section={section} palette={palette} />}
      </Boundary>
    </div>
  </>
}

/** The quick buttons of an area's bar, shown when the pointer is over the area. */
export function AreaButtons({ area }: { area: Area }) {
  const areas = useAreas()
  const single = isSingle()
  return (
    <div className="area-buttons">
      <IconButton name="splitRight" size={13} title={tr('Split Right')} onClick={() => splitArea(area.id, 'horizontal')} />
      <IconButton name="splitDown" size={13} title={tr('Split Down')} onClick={() => splitArea(area.id, 'vertical')} />
      {!single && <>
        {areas.maximized === area.id
          ? <IconButton name="restore" size={13} title={tr('Restore Area')} onClick={() => toggleMaximized(area.id)} />
          : <IconButton name="maximize" size={13} title={tr('Maximize Area')} onClick={() => toggleMaximized(area.id)} />}
        <IconButton name="x" size={12} title={tr('Close Area')} onClick={() => closeArea(area.id)} />
      </>}
    </div>
  )
}

/** Adds a section of this kind to the project, keeping the sidebar's selection where it was. */
export function newSectionKeepingSelection(kind: SectionKind, project: Project): string {
  let id = ''
  edit(l => {
    const p = l.projects.find(x => x.id === project.id)
    if (!p) return
    const keep = p.selectedSectionID
    id = addSection(p, kind, tr(kindTitle[kind]))
    p.selectedSectionID = keep
  })
  return id
}

/** An area's type menu: every kind of board, the notes and Research, then splitting, enlarging or closing it. */
export function AreaMenu({ area, project }: { area: Area; project: Project }) {
  const areas = useAreas()
  const current = area.kind === 'board' ? kindOf(areaSection(area, project)) : undefined
  const show = (kind: SectionKind) => {
    if (current === kind) return
    const selected = project.sections.find(s => s.id === project.selectedSectionID)
    const id = selected && kindOf(selected) === kind ? selected.id
      : project.sections.find(s => kindOf(s) === kind)?.id ?? newSectionKeepingSelection(kind, project)
    setAreaSection(area.id, id)
  }
  const items = (): MenuItem[] => [
    { label: tr('Area Type'), disabled: true },
    ...sectionKinds.map(k => ({ label: tr(kindTitle[k]), icon: sectionIcon[k], checked: current === k, onClick: () => show(k) })),
    { label: tr('Notes'), icon: 'note', checked: area.kind === 'notes', onClick: () => setAreaKind(area.id, 'notes') },
    { label: tr('Research'), icon: 'globe', checked: area.kind === 'browse', onClick: () => setAreaKind(area.id, 'browse') },
    divider,
    { label: tr('Split Right'), icon: 'splitRight', onClick: () => splitArea(area.id, 'horizontal') },
    { label: tr('Split Down'), icon: 'splitDown', onClick: () => splitArea(area.id, 'vertical') },
    ...(isSingle() ? [] : [
      { label: areas.maximized === area.id ? tr('Restore Area') : tr('Maximize Area'), icon: areas.maximized === area.id ? 'restore' : 'maximize', onClick: () => toggleMaximized(area.id) },
      divider,
      { label: tr('Close Area'), icon: 'x', danger: true, onClick: () => closeArea(area.id) },
    ]),
  ]
  const icon = current ? sectionIcon[current] : area.kind === 'notes' ? 'note' : 'globe'
  return (
    <MenuButton className="area-type no-drag" title={tr('Area type: what this area shows')} items={items}>
      <Icon name={icon} size={13} /><Icon name="down" size={8} />
    </MenuButton>
  )
}

/** A board area's title: the section it shows, and a menu to show another of the same kind. */
function SectionTitleMenu({ area, project, section }: { area: Area; project: Project; section: BoardSection }) {
  const kind = kindOf(section)
  const items = (): MenuItem[] => [
    ...project.sections.filter(s => kindOf(s) === kind).map(s => ({ label: s.name, checked: s.id === section.id, onClick: () => setAreaSection(area.id, s.id) })),
    { label: tr('New Section'), icon: 'plus', onClick: () => setAreaSection(area.id, newSectionKeepingSelection(kind, project)) },
    divider,
    { label: tr('Follow the Sidebar'), checked: !area.sectionID, onClick: () => setAreaSection(area.id, area.sectionID ? undefined : section.id) },
  ]
  return (
    <MenuButton className="area-section no-drag" title={tr('Choose the section this area shows')} items={items}>
      <span className="ellipsis">{section.name}</span><Icon name="down" size={8} />
    </MenuButton>
  )
}
