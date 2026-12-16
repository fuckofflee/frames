import { useEffect, useState } from 'react'
import { tr } from '../shared/i18n'
import type { CanvasItem, TextAlign, TextStyle, UUID } from '../shared/model'
import { textSizeOf } from '../shared/model'
import { styleFromText } from '../shared/textStyles'
import { textFamily } from './fonts'
import { ColorRow, Icon, MenuButton } from './ui'

export const alignIcon: Record<TextAlign, string> = { left: 'alignLeft', center: 'alignCenterText', right: 'alignRightText' }
export const alignName: Record<TextAlign, string> = { left: 'Align Left', center: 'Align Centres', right: 'Align Right' }

/** Typeface families installed on this PC, read once. */
let families: Promise<string[]> | undefined
function installedFamilies(): Promise<string[]> {
  families ??= (window.queryLocalFonts ? window.queryLocalFonts() : Promise.resolve([]))
    .then(list => [...new Set(list.map(f => f.family))].sort((a, b) => a.localeCompare(b)))
    .catch(() => [])
  return families
}

/**
 * The second floating panel for text, opened from the gear of the bar above the selection:
 * typeface, size, weight, alignment, colour, and the saved text styles. Every change applies to
 * every chosen text element at once.
 */
export function TextSettingsPanel({ items, styles, change, setPoints, applyStyle, saveStyle, deleteStyle }: {
  items: CanvasItem[]; styles: TextStyle[]
  /** A direct change of look. It unhooks the text from its style. */
  change: (fn: (i: CanvasItem) => void) => void
  setPoints: (points: number) => void
  applyStyle: (s: TextStyle) => void
  /** Adds a style, or changes one (and every text that uses it). */
  saveStyle: (s: TextStyle) => void
  deleteStyle: (id: UUID) => void
}) {
  const first = items[0]
  const [fonts, setFonts] = useState<string[]>([])
  const [renaming, setRenaming] = useState<{ id: UUID; name: string }>()
  useEffect(() => { void installedFamilies().then(setFonts) }, [])
  if (!first) return null
  const points = Math.round(textSizeOf(first))
  const align = first.align ?? 'left'
  const toggle = (on: boolean, icon: string, title: string, set: () => void) =>
    <button key={title} className={`tool ${on ? 'sel' : ''}`} title={title} aria-label={title} aria-pressed={on} onClick={set}><Icon name={icon} size={14} /></button>
  const finishRenaming = (style: TextStyle) => {
    const name = renaming?.name.trim()
    if (name) saveStyle({ ...style, name })
    setRenaming(undefined)
  }
  return (
    <div className="text-settings">
      <div className="popover-title">{tr('Text')}</div>
      <label className="row">{tr('Font')}
        <select value={first.font ?? ''} onChange={e => { const v = e.target.value; change(i => { if (v) i.font = v; else delete i.font }) }}>
          <option value="">{tr('System')}</option>
          {first.font && !fonts.includes(first.font) && <option value={first.font}>{first.font}</option>}
          {fonts.map(f => <option key={f} value={f}>{f}</option>)}
        </select>
      </label>
      <label className="row">{tr('Size')}
        <input type="number" min={6} max={400} value={points} onChange={e => { const v = +e.target.value; if (v >= 6) setPoints(v) }} />
        <span className="faint">pt</span>
      </label>
      <div className="row tools">
        {toggle(!!first.bold, 'bold', tr('Bold'), () => change(i => { if (i.bold) delete i.bold; else i.bold = true }))}
        {toggle(!!first.italic, 'italic', tr('Italic'), () => change(i => { if (i.italic) delete i.italic; else i.italic = true }))}
        <span className="sep" />
        {(['left', 'center', 'right'] as TextAlign[]).map(a => toggle(align === a, alignIcon[a], tr(alignName[a]), () => change(i => { if (a === 'left') delete i.align; else i.align = a })))}
      </div>
      <ColorRow selected={first.color} onPick={hex => change(i => { i.color = hex })} />
      {first.color && <button className="link" onClick={() => change(i => { delete i.color })}>{tr('Theme colour')}</button>}
      <hr />
      <div className="row styles-head">
        <b>{tr('Styles')}</b>
        <button className="link" title={tr('Save the look of the selected text as a new style')} onClick={() => {
          const style = styleFromText(first, tr('Style {0}', styles.length + 1))
          if (!style) return
          saveStyle(style); applyStyle(style); setRenaming({ id: style.id, name: style.name })
        }}><Icon name="plus" size={11} /> {tr('New from Selection')}</button>
      </div>
      <div className="style-list">
        {styles.map(style => (
          <div key={style.id} className="style-row">
            {renaming?.id === style.id
              ? <input autoFocus placeholder={tr('Style name')} value={renaming.name} onChange={e => setRenaming({ id: style.id, name: e.target.value })}
                  onBlur={() => finishRenaming(style)} onKeyDown={e => { if (e.key === 'Enter') finishRenaming(style); if (e.key === 'Escape') setRenaming(undefined) }} />
              : <>
                <button className={`style-apply ${first.textStyle === style.id ? 'sel' : ''}`} title={tr('Apply this style')} onClick={() => applyStyle(style)}>
                  <span style={{ fontFamily: textFamily(style.font), fontWeight: style.bold ? 700 : undefined, fontStyle: style.italic ? 'italic' : undefined,
                    fontSize: Math.min(style.points, 20), color: first.textStyle === style.id ? undefined : style.color }}>{tr(style.name)}</span>
                  <small>{Math.round(style.points)} pt</small>
                </button>
                <MenuButton className="icon-btn" title={tr('Change or delete this style')} items={[
                  { label: tr('Update to Match Selection'), onClick: () => { const s = styleFromText(first, style.name, style.id); if (s) { saveStyle(s); applyStyle(s) } } },
                  { label: tr('Rename…'), onClick: () => setRenaming({ id: style.id, name: style.name }) },
                  { label: '', divider: true },
                  { label: tr('Delete'), danger: true, onClick: () => deleteStyle(style.id) },
                ]}><Icon name="ellipsis" size={14} /></MenuButton>
              </>}
          </div>
        ))}
      </div>
    </div>
  )
}
