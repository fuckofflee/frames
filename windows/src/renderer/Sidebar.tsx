import { tr } from '../shared/i18n'
import { useState } from 'react'
import {
  BoardSection, Project, SectionKind, TemplateSection, UserTemplate, addProject, addSection, builtInTemplates, deleteProject, deleteSection, kindOf, kindTitle,
  moveItem, moveSection, renameSection, selectSection, uniqueName,
} from '../shared/model'
import { edit, endCoalescing, navigate, useLibrary } from './store'
import { Anchor, ColorRow, Icon, IconButton, MenuButton, MenuItem, Popover, Rename, Sheet, divider, endTextEditing, sectionIcon, setUI, useContextMenu } from './ui'
import { LogoMark } from './LogoMark'
import { setSettings, useSettings } from './settings'
import { backUp } from './files'
import { useAvailableUpdate } from './updates'
import { WindowFloatControl } from './WindowFloat'
import { newNote, noteLinkMenu } from './Notes'
import { openInNewArea, reveal, showNotes, toggleNotes } from './areaState'

/** What can be added as a new section. A mind map is a moodboard with its mind map mode on, so it isn't offered on its own; older mind maps still open as before. */
export const sectionKinds: SectionKind[] = ['moodboard', 'storyboard', 'palette', 'typography']
/** Templates can still start with a mind map. */
export const templateKinds: SectionKind[] = ['moodboard', 'mindmap', 'storyboard', 'palette', 'typography']

/** A blank project, or one from a built-in or saved template. Returns its identifier. */
export function createProject(from?: TemplateSection[] | UserTemplate, name = 'Untitled Project'): string {
  let id = ''
  edit(l => { id = addProject(l, uniqueName(l.projects.map(p => p.name), name), from) })
  return id
}

export function Sidebar() {
  const update = useAvailableUpdate()
  const lib = useLibrary()
  const settings = useSettings()
  const [renaming, setRenaming] = useState<string>()
  const [colouring, setColouring] = useState<{ id: string; at: Anchor }>()
  const [pendingDelete, setPendingDelete] = useState<Project>()
  const menu = useContextMenu()

  const create = (from?: TemplateSection[] | UserTemplate, name?: string) => setRenaming(createProject(from, name))
  const newMenu = (): MenuItem[] => [
    { label: tr('Blank Project'), onClick: () => create() }, divider,
    ...(Object.keys(builtInTemplates) as (keyof typeof builtInTemplates)[]).map(n => ({ label: n, onClick: () => create(builtInTemplates[n], n) })),
    ...(lib.templates?.length ? [divider, ...lib.templates.map(t => ({ label: t.name, onClick: () => create(t, t.name) }))] : []),
    divider, { label: tr('Manage Templates…'), onClick: () => setUI({ templates: true }) },
  ]
  const setColour = (id: string, hex?: string) => edit(l => { const p = l.projects.find(x => x.id === id); if (p) { if (hex) p.color = hex; else delete p.color } }, { coalesce: `colour-${id}` })

  return (
    <aside className={`sidebar ${settings.background ? 'over-picture' : ''}`}>
      <div className="side-top drag">
        {/* Windows has no menu bar at the top of the screen, so the mark opens the menus. */}
        <button className="logo-wrap no-drag" title={tr('Menu (File, Edit, View)')} aria-label={tr('Menu')} onClick={() => void window.studio.popupMenu()}><LogoMark size={26} /></button>
        <div className="spacer" />
        <WindowFloatControl sliderWidth={90} />
        <IconButton name="sidebar" title={tr('Hide the sidebar (Ctrl+Alt+S)')} onClick={() => setSettings({ sidebarHidden: true })} />
      </div>
      <button className="search-row no-drag" onClick={() => setUI({ search: true })} title={tr('Find in all projects')}>
        <Icon name="search" size={13} /> {tr('Search')} <kbd>Ctrl+F</kbd>
      </button>
      <div className="side-scroll">
        <div className="side-heading">{tr('Projects')}</div>
        {lib.projects.map(project => {
          const selected = project.id === lib.selectedProjectID
          return (
            <div key={project.id}>
              <div className={`project-row ${selected ? 'selected sel' : ''}`} draggable={renaming !== project.id}
                onClick={() => { endTextEditing(); endCoalescing(); navigate(l => { l.selectedProjectID = project.id }) }}
                onDoubleClick={() => setRenaming(project.id)}
                onDragStart={e => e.dataTransfer.setData('text/plain', `project:${project.id}`)}
                onDragOver={e => e.preventDefault()}
                onDrop={e => {
                  const t = e.dataTransfer.getData('text/plain')
                  if (!t.startsWith('project:')) return
                  e.preventDefault()
                  edit(l => moveItem(l.projects, l.projects.findIndex(p => p.id === t.slice(8)), l.projects.findIndex(p => p.id === project.id)))
                }}
                onContextMenu={e => {
                  const at = e.currentTarget.getBoundingClientRect()
                  menu.open(e, [
                    { label: tr('Rename'), onClick: () => setRenaming(project.id) },
                    { label: tr('Colour…'), onClick: () => setColouring({ id: project.id, at }) }, divider,
                    { label: tr('Save as Template…'), onClick: () => setUI({ saveTemplate: project.id }) },
                    { label: tr('Back Up…'), onClick: () => void backUp(project.id) }, divider,
                    { label: tr('Delete…'), onClick: () => setPendingDelete(project) },
                  ])
                }}>
                <span className="dot-color" style={{ background: project.color ?? 'var(--text3)' }} />
                {renaming === project.id
                  ? <Rename initial={project.name} onDone={n => { setRenaming(undefined); const t = n?.trim(); if (t) edit(l => { const p = l.projects.find(x => x.id === project.id); if (p) p.name = t }) }} />
                  : <span className="ellipsis">{project.name}</span>}
              </div>
              {selected && <>
                {project.sections.map(section => (
                  <SectionRow key={section.id} project={project} section={section} renaming={renaming === section.id} setRenaming={setRenaming} menu={menu} />
                ))}
                <div className={`section-row notes-row`} title={tr('Notes')} onClick={() => { endTextEditing(); showNotes() }}
                  onContextMenu={e => menu.open(e, [
                    { label: tr('New Note'), onClick: () => newNote() },
                    { label: tr('Show or Hide Notes'), onClick: toggleNotes },
                  ])}>
                  <Icon name="note" size={12} />
                  <span className="ellipsis">{tr('Notes')}</span>
                  {!!project.notes?.length && <span className="count">{project.notes.length}</span>}
                </div>
                <MenuButton className="add-section" title={tr('Add a section to this project')}
                  items={[
                    ...sectionKinds.map(k => ({ label: tr(kindTitle[k]), icon: sectionIcon[k], onClick: () => { let id = ''; edit(l => { id = addSection(l.projects.find(p => p.id === project.id)!, k, tr(kindTitle[k])) }); reveal(id); setRenaming(id) } })),
                    divider, { label: tr('Note'), icon: 'note', onClick: () => newNote() },
                  ]}>
                  <Icon name="plus" size={10} /> {tr('Section')}
                </MenuButton>
              </>}
            </div>
          )
        })}
        {/* A click makes a blank project; right-click offers the templates, as holding the button does on the Mac. */}
        <div className="new-project-row">
          <button className="new-project" onClick={() => create()} onContextMenu={e => menu.open(e, newMenu())}><Icon name="plus" size={13} /> {tr('New Project')}</button>
          <MenuButton className="templates-chevron" title={tr('New project from a template')} items={newMenu}><Icon name="down" size={10} /></MenuButton>
        </div>
      </div>
      <div className="side-bottom">
        <span className="badge-host">
          <IconButton name="gear" title={update ? tr('Frames {0} is available', update) : tr('Settings')} onClick={() => setUI({ settings: true })} />
          {update && <span className="update-dot" aria-hidden />}
        </span>
      </div>
      {menu.element}
      {colouring && <Popover at={colouring.at} onClose={() => setColouring(undefined)} width={300}>
        <div className="popover-title">{tr('Project colour')}</div>
        <ColorRow selected={lib.projects.find(p => p.id === colouring.id)?.color} onPick={hex => setColour(colouring.id, hex)} />
        <button className="btn" style={{ marginTop: 10 }} onClick={() => { setColour(colouring.id); setColouring(undefined) }}>{tr('No colour')}</button>
      </Popover>}
      {pendingDelete && <Sheet title={tr('Delete “{0}”?', pendingDelete.name)} width={340} onClose={() => setPendingDelete(undefined)} footer={<>
        <button className="btn" onClick={() => setPendingDelete(undefined)}>{tr('Cancel')}</button>
        <button className="btn danger" onClick={() => { const id = pendingDelete.id; setPendingDelete(undefined); edit(l => deleteProject(l, id)) }}>{tr('Delete Project')}</button>
      </>}>
        <p className="secondary">{tr('Its sections, images and notes are removed. You can undo this until you quit.')}</p>
      </Sheet>}
    </aside>
  )
}

function SectionRow({ project, section, renaming, setRenaming, menu }: {
  project: Project; section: BoardSection; renaming: boolean; setRenaming: (id?: string) => void; menu: ReturnType<typeof useContextMenu>
}) {
  const selected = section.id === project.selectedSectionID
  const mutate = (fn: (p: Project) => void) => edit(l => { const p = l.projects.find(x => x.id === project.id); if (p) fn(p) })
  return (
    <div className={`section-row ${selected ? 'selected sel' : ''}`} draggable={!renaming}
      onClick={() => { endTextEditing(); endCoalescing(); navigate(l => { const p = l.projects.find(x => x.id === project.id); if (p) selectSection(p, section.id) }); reveal(section.id) }}
      onDoubleClick={() => setRenaming(section.id)}
      onDragStart={e => { e.stopPropagation(); e.dataTransfer.setData('text/plain', `section:${section.id}`) }}
      onDragOver={e => e.preventDefault()}
      onDrop={e => { const t = e.dataTransfer.getData('text/plain'); if (t.startsWith('section:')) { e.preventDefault(); mutate(p => moveSection(p, t.slice(8), p.sections.findIndex(s => s.id === section.id))) } }}
      onContextMenu={e => menu.open(e, [
        { label: tr('Open in a New Area'), onClick: () => openInNewArea(section.id) },
        noteLinkMenu(project.id, { kind: 'section', section: section.id }), divider,
        { label: tr('Rename'), onClick: () => setRenaming(section.id) },
        { label: tr('Delete Section'), danger: true, disabled: project.sections.length < 2, onClick: () => mutate(p => deleteSection(p, section.id)) },
      ])}>
      <Icon name={sectionIcon[kindOf(section)]} size={12} />
      {renaming
        ? <Rename initial={section.name} onDone={n => { setRenaming(undefined); if (n) mutate(p => renameSection(p, section.id, n)) }} />
        : <span className="ellipsis">{section.name}</span>}
    </div>
  )
}
