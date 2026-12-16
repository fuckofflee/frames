import { tr } from '../shared/i18n'
import { Sheet, setUI } from './ui'

/** Every keyboard shortcut, since on Windows the menu that lists them is hidden behind the logo. */
const groups: [string, [string, string][]][] = [
  ['General', [
    ['New Project', 'Ctrl+N'], ['New Section', 'Ctrl+T'], ['New Note', 'Ctrl+Alt+N'],
    ['Find in All Projects…', 'Ctrl+F'], ['Show or Hide Research', 'Ctrl+Shift+A'], ['Show or Hide Notes', 'Ctrl+Shift+N'],
    ['Hide or Show Sidebar', 'Ctrl+Alt+S'], ['Keep Above Other Apps', 'Ctrl+Alt+P'], ['Choose a layout', 'Ctrl+1 … Ctrl+9'],
    ['Export Section…', 'Ctrl+E'], ['Present Storyboard', 'Ctrl+Enter'], ['Undo', 'Ctrl+Z'], ['Redo', 'Ctrl+Shift+Z'], ['Settings…', 'Ctrl+,'],
  ]],
  ['Boards', [
    ['Copy, cut, paste', 'Ctrl+C  Ctrl+X  Ctrl+V'], ['Select All', 'Ctrl+A'], ['Duplicate', 'Ctrl+D'],
    ['Group', 'Ctrl+G'], ['Ungroup', 'Ctrl+Shift+G'], ['Delete', 'Delete'],
    ['Quick Look at the selected pictures', 'Space'],
    ['Move by 1 point, or 10 with Shift', '← ↑ → ↓'], ['Bring to Front', ']'], ['Send to Back', '['],
    ['One layer up or down; hold for the top or bottom', '+  −'], ['Zoom in, out, actual size', 'Ctrl+=  Ctrl+−  Ctrl+0'],
    ['Show everything', 'Shift+1'], ['Zoom to the selection', 'Shift+2'],
    ['Move around the board', 'Alt+drag'],
  ]],
  ['Mind Map', [['Add Branch', 'Tab'], ['Add Sibling', 'Enter'], ['Go to the next idea', '← ↑ → ↓']]],
  ['Storyboard', [['Previous or next frame', '←  →'], ['Pick several frames', 'Ctrl+click  Shift+click'], ['Duplicate', 'Ctrl+D'], ['Present from the selected frame', 'Space'], ['Delete', 'Delete']]],
  ['Notes', [['Link', 'Ctrl+K'], ['Blocks: headings, lists, quotes', '/'], ['Bold, italic', 'Ctrl+B  Ctrl+I'], ['Highlight', 'Ctrl+Shift+H'], ['To-do', 'Ctrl+Shift+L']]],
]

export function ShortcutsSheet() {
  const close = () => setUI({ shortcuts: false })
  return (
    <Sheet title={tr('Keyboard Shortcuts')} width={520} className="shortcuts" onClose={close}
      footer={<button className="btn primary" autoFocus onClick={close}>{tr('OK')}</button>}>
      {groups.map(([title, rows]) => (
        <section key={title}>
          <h3>{tr(title)}</h3>
          {rows.map(([label, keys]) => <div key={label} className="shortcut-row"><span>{tr(label)}</span><kbd>{keys}</kbd></div>)}
        </section>
      ))}
    </Sheet>
  )
}
