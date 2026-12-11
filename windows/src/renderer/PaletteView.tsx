import { tr } from '../shared/i18n'
import { useRef, useState } from 'react'
import {
  BoardSection, ColourPalette, PaletteCategory, PaletteColor, Project, UUID, isLight, moveItem, paletteAdd, paletteMove, paletteOf, paletteRemove, paletteSlots, uuid,
} from '../shared/model'
import { announce, edit, endCoalescing, warn } from './store'
import { Anchor, BarSep, ColorWell, FloatingBar, Icon, IconButton, Popover, anchorOf, copyText, divider, useContextMenu } from './ui'
import { dominantColours, pickFromScreen } from './colours'
import { exportSection } from './exporting'

/** The dominant colours of each picture file that can be read. */
async function coloursOf(files: File[]): Promise<string[]> {
  const all = await Promise.all(files.filter(f => f.type.startsWith('image/')).map(async file => {
    const url = URL.createObjectURL(file)
    try { return await dominantColours(url) } catch { return [] } finally { URL.revokeObjectURL(url) }
  }))
  return all.flat()
}

/** A category as CSS custom properties, such as --dusk-1: #2B2D42. */
function cssOf(name: string, hexes: string[]) {
  const slug = name.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || 'colour'
  return `:root {\n${hexes.map((h, k) => `  --${slug}-${k + 1}: ${h};`).join('\n')}\n}`
}

export function PaletteView({ project, section, palette }: { project: Project; section: BoardSection; palette: ColourPalette }) {
  const [active, setActive] = useState<UUID>()
  const [editing, setEditing] = useState<{ id: UUID; at: Anchor }>()
  const [adding, setAdding] = useState<Anchor>()
  const [newColour, setNewColour] = useState('#0A84FF')
  const picker = useRef<HTMLInputElement>(null)
  const menu = useContextMenu()

  const mutate = (fn: (p: ColourPalette) => void, coalesce?: string) => edit(lib => {
    const s = lib.projects.find(p => p.id === project.id)?.sections.find(x => x.id === section.id)
    const p = s && paletteOf(s)
    if (p) fn(p)
  }, { coalesce })
  const colourEdit = (id: UUID, fn: (c: PaletteColor) => void, coalesce: string) =>
    mutate(p => { for (const c of p.categories) for (const k of c.colors) if (k.id === id) fn(k) }, coalesce)

  const current: PaletteCategory | undefined = palette.categories.find(c => c.id === active) ?? palette.categories[0]
  const editingColour = editing && palette.categories.flatMap(c => c.colors).find(k => k.id === editing.id)

  const addCategory = () => {
    const id = uuid()
    mutate(p => { p.categories.push({ id, name: tr('New category'), colors: [] }) })
    setActive(id)
  }
  const addFrom = async (files: File[], category?: UUID) => {
    const hexes = await coloursOf(files)
    if (!hexes.length) return warn(tr('No picture was found to take colours from.'))
    mutate(p => { paletteAdd(p, hexes, category) })
  }
  const eyedrop = async () => {
    const target = current?.id
    const hex = await pickFromScreen()
    if (!hex) { if (!window.EyeDropper) warn(tr('The colour picker is not available here.')); return }
    copyText(hex)
    mutate(p => { paletteAdd(p, [hex], target) })
  }

  /** A swatch or a category dragged from this palette, or picture files from outside. */
  const drop = (category: PaletteCategory, at?: number) => ({
    onDragOver: (e: React.DragEvent) => e.preventDefault(),
    onDrop: (e: React.DragEvent) => {
      e.preventDefault(); e.stopPropagation()
      const text = e.dataTransfer.getData('text/plain')
      if (text.startsWith('swatch:')) mutate(p => paletteMove(p, text.slice(7), category.id, at))
      else if (text.startsWith('category:')) mutate(p => moveItem(p.categories, p.categories.findIndex(c => c.id === text.slice(9)), p.categories.findIndex(c => c.id === category.id)))
      else if (e.dataTransfer.files.length) void addFrom([...e.dataTransfer.files], category.id)
    },
  })

  return (
    <div className="palette">
      <div className="palette-scroll" onDragOver={e => e.preventDefault()}
        onDrop={e => { e.preventDefault(); if (e.dataTransfer.files.length) void addFrom([...e.dataTransfer.files], current?.id) }}>
        <div className="palette-body">
          {palette.categories.map(category => (
            <section key={category.id} className="category" onClick={() => setActive(category.id)} {...drop(category)}>
              <header onContextMenu={e => {
                if ((e.target as HTMLElement).closest('input')) return
                menu.open(e, [
                  { label: tr('Copy All Colours'), disabled: !category.colors.length, onClick: () => { copyText(category.colors.map(c => c.hex).join('\n')); announce(tr('{0} copied', category.name || tr('Colours'))) } },
                  { label: tr('Copy as CSS'), disabled: !category.colors.length, onClick: () => { copyText(cssOf(category.name, category.colors.map(c => c.hex))); announce(tr('{0} copied', 'CSS')) } },
                ])
              }}>
                <span className="grip" title={tr('Drag to reorder')} draggable onDragStart={e => e.dataTransfer.setData('text/plain', `category:${category.id}`)}><Icon name="handle" size={12} /></span>
                <input className="category-name" aria-label={tr('Category name')} placeholder={tr('Category name')} value={category.name}
                  onChange={e => { const name = e.target.value; mutate(p => { const c = p.categories.find(k => k.id === category.id); if (c) c.name = name }, `name-${category.id}`) }}
                  onBlur={() => endCoalescing()} onKeyDown={e => { if (e.key === 'Enter' || e.key === 'Escape') e.currentTarget.blur() }} />
                <span className="count">{category.colors.length}</span>
                {category.id === current?.id && <span className="active-dot" title={tr('New colours go here')} />}
                {palette.categories.length > 1 && <button className="remove" title={tr('Remove category')} aria-label={tr('Remove category')}
                  onClick={e => { e.stopPropagation(); mutate(p => { p.categories = p.categories.filter(c => c.id !== category.id) }) }}><Icon name="x" size={10} /></button>}
              </header>
              <div className="boxes">
                {Array.from({ length: paletteSlots(category) }, (_, i) => {
                  const colour = category.colors[i]
                  if (!colour) return <div key={`empty-${i}`} className="box empty" {...drop(category)} />
                  return (
                    <button key={colour.id} className="box" draggable aria-label={tr('Colour {0}', colour.hex)}
                      style={{ background: colour.hex, color: isLight(colour.hex) ? '#000' : '#fff' }}
                      onDragStart={e => e.dataTransfer.setData('text/plain', `swatch:${colour.id}`)} {...drop(category, i)}
                      onClick={e => { setActive(category.id); setEditing({ id: colour.id, at: anchorOf(e) }) }}
                      onContextMenu={e => {
                        const at = anchorOf(e)
                        const others = palette.categories.filter(c => c.id !== category.id)
                        menu.open(e, [
                          { label: tr('Copy {0}', colour.hex), onClick: () => copyText(colour.hex) },
                          { label: tr('Edit…'), onClick: () => setEditing({ id: colour.id, at }) },
                          { label: tr('Move to'), disabled: !others.length, items: others.map(c => ({ label: c.name, onClick: () => mutate(p => paletteMove(p, colour.id, c.id)) })) },
                          divider,
                          { label: tr('Delete'), danger: true, onClick: () => mutate(p => paletteRemove(p, colour.id)) },
                        ])
                      }}>
                      <span className="hex ellipsis">{colour.name ?? colour.hex}</span>
                      <span className="more"><Icon name="ellipsis" size={12} /></span>
                    </button>
                  )
                })}
              </div>
            </section>
          ))}
          <button className="add-category" onClick={addCategory}><Icon name="plus" size={13} /> {tr('Add category')}</button>
        </div>
      </div>

      <FloatingBar>
        <IconButton name="eyedropper" title={tr('Pick a colour from anywhere on screen')} onClick={() => void eyedrop()} />
        <IconButton name="plusSquare" title={tr('Add a colour')} onClick={e => setAdding(anchorOf(e))} />
        <IconButton name="photo" title={tr('Take the colours of a picture')} onClick={() => picker.current?.click()} />
        <BarSep />
        <IconButton name="categoryPlus" title={tr('Add a category')} onClick={addCategory} />
        <IconButton name="share" title={tr('Export as image (Ctrl+E)')} onClick={() => void exportSection(undefined, section.id)} />
        <span className="target">→ {current?.name ?? tr('Colours')}</span>
      </FloatingBar>
      <input ref={picker} type="file" accept="image/*" multiple hidden onChange={e => { const files = [...(e.target.files ?? [])]; e.target.value = ''; if (files.length) void addFrom(files, current?.id) }} />

      {editing && editingColour && <Popover at={editing.at} width={240} onClose={() => { setEditing(undefined); endCoalescing() }}>
        <div className="stack">
          <div style={{ fontFamily: 'var(--mono)', fontSize: 14 }}>{editingColour.hex}</div>
          <input placeholder={tr('Name (optional)')} value={editingColour.name ?? ''}
            onChange={e => { const name = e.target.value; colourEdit(editing.id, k => { if (name) k.name = name; else delete k.name }, `colour-name-${editing.id}`) }} />
          <div className="row"><span className="grow">{tr('Colour')}</span><ColorWell value={editingColour.hex} onPick={hex => colourEdit(editing.id, k => { k.hex = hex }, `colour-${editing.id}`)} /></div>
          <div className="row">
            <button className="btn" onClick={() => copyText(editingColour.hex)}>{tr('Copy hex')}</button>
            <span className="grow" />
            <button className="btn danger" onClick={() => { setEditing(undefined); mutate(p => paletteRemove(p, editing.id)) }}>{tr('Delete')}</button>
          </div>
        </div>
      </Popover>}
      {adding && <Popover at={adding} width={240} onClose={() => setAdding(undefined)}>
        <div className="stack">
          <div className="row"><span className="grow">{tr('Colour')}</span><ColorWell value={newColour} onPick={setNewColour} /></div>
          <button className="cta" onClick={() => { mutate(p => { paletteAdd(p, [newColour], current?.id) }); setAdding(undefined) }}>{tr('Add to “{0}”', current?.name ?? tr('Colours'))}</button>
        </div>
      </Popover>}
      {menu.element}
    </div>
  )
}
