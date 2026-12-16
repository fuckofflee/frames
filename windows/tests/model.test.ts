import { boardTextHTML, linking, plainBoardText, unlinking, unlinkingTo } from '../src/shared/boardText'
import { readFileSync, readdirSync } from 'node:fs'
import { resolveLanguage, setLanguage, tr } from '../src/shared/i18n'
import table from '../src/shared/translations.json'
import { sameAddress, websiteFrom } from '../src/shared/web'
import { roundedShape } from '../src/shared/shape'
import { hexToHsb, hsbToHex } from '../src/shared/colour'
import { describe, expect, it } from 'vitest'
import {
  AssetRef, addProject, addSection, boardInsert, boardMove, boardRemove, boardDuplicate, deleteSection, edit, emptyLibrary, emptyMoodboard, emptyStoryboard,
  kindOf, moodboardOf, newProject, paletteAdd, paletteMove, paletteOf, paletteSlots, parseTags, projectAddToPalette, renewIdentifiers,
  referencedFiles, saveTemplate, scenes, search, setInfo, setTemplate, shotListCSV, timelineIndex, timelineStart, timelineTotal,
  CanvasItem, Library, Storyboard, builtInTemplates, setSections, storyboardOf, uuid, Moodboard, deleteProject, closeSection, openSections, selectSection, textPoints, textSizeOf,
} from '../src/shared/model'
import {
  align, autoArrange, boardLayout, distribute, drawStroke, eraseAt, expandGroups, group, gridMetrics, layoutFrameAt, layoutInsertion,
  layoutSlot, placement, rect, resizeTurned, cropResize, rx, ry, rw, rh, snapRect, turnedBounds, ungroup, addSpecimens, arrangeLines, itemBounds, zoomed, toCanvas,
  onScreen, toStored, transfer, elementsOf, placeElements, scaleItems, clampScale,
} from '../src/shared/board'
import { arenaBlockID, arenaSlug, pinterestCandidates, isPinPage, arenaMedia } from '../src/shared/web'

const ref = (w = 400, h = 200): AssetRef => ({ fileName: `${uuid()}.png`, pixelWidth: w, pixelHeight: h })
const item = (x: number, y: number, w = 100, h = 50) => ({ id: uuid(), content: { image: { _0: ref(w, h) } }, frame: rect(x, y, w, h), note: '' })

describe('Mac library compatibility', () => {
  it('reads a library written by the Mac app and writes it back unchanged', () => {
    const text = readFileSync('tests/fixtures/mac-library.json', 'utf8')
    const lib = JSON.parse(text) as Library
    expect(lib.projects.length).toBeGreaterThan(1)
    const kinds = lib.projects.flatMap(p => p.sections.map(kindOf))
    expect(kinds).toContain('palette')
    expect(kinds).toContain('typography')
    const again = JSON.parse(JSON.stringify(lib))
    expect(again).toEqual(JSON.parse(text))
  })
})

describe('projects and sections', () => {
  it('starts a project with one moodboard and always keeps one section', () => {
    const p = newProject('Film')
    expect(p.sections.map(s => s.name)).toEqual(['Moodboard'])
    deleteSection(p, p.sections[0].id)
    expect(p.sections).toHaveLength(1)
    const sb = addSection(p, 'storyboard')
    deleteSection(p, p.sections[0].id)
    expect(p.sections.map(s => s.id)).toEqual([sb])
  })
  it('builds projects from built-in and own templates', () => {
    const lib = emptyLibrary()
    const a = addProject(lib, 'Reel', builtInTemplates['Short Film'])
    expect(lib.projects[0].sections.map(kindOf)).toEqual(['storyboard', 'moodboard', 'moodboard', 'moodboard', 'palette', 'moodboard'])
    const used = referencedFiles(lib)
    const tpl = saveTemplate(lib, a, 'Own', true)!
    deleteProject(lib, a)
    expect(referencedFiles(lib)).toEqual(used)
    addProject(lib, 'From own', lib.templates![0])
    addProject(lib, 'Again', lib.templates![0])
    expect(lib.projects[0].sections[0].id).not.toBe(lib.projects[1].sections[0].id)
    setTemplate(lib, tpl, 'Renamed', [{ name: 'Type', kind: 'typography' }])
    expect(lib.templates![0].project.sections.map(kindOf)).toEqual(['typography'])
  })
  it('renews every identifier of a copy', () => {
    const p = newProject('x'); addSection(p, 'storyboard'); addSection(p, 'palette')
    const ids = JSON.stringify(p).match(/[0-9A-F]{8}-[0-9A-F-]{27}/g)!
    renewIdentifiers(p)
    const after = JSON.stringify(p).match(/[0-9A-F]{8}-[0-9A-F-]{27}/g)!
    expect(after.filter(i => ids.includes(i))).toHaveLength(0)
  })
})

describe('storyboard', () => {
  const board = (): Storyboard => { const b = emptyStoryboard(); boardInsert(b, [ref(), ref(), ref(), ref(), ref()]); return b }
  it('keeps scene headings when frames move or go', () => {
    const b = board(); b.frames[0].scene = 'A'; b.frames[2].scene = 'B'
    expect(scenes(b).map(s => [s.from, s.to])).toEqual([[0, 2], [2, 5]])
    boardMove(b, b.frames[2].id, 4)
    expect(b.frames.map(f => f.scene)).toEqual(['A', undefined, 'B', undefined, undefined])
    boardRemove(b, new Set([b.frames[2].id]))
    expect(b.frames.map(f => f.scene)).toEqual(['A', undefined, 'B', undefined])
    boardRemove(b, new Set([b.frames[0].id, b.frames[1].id]))
    expect(b.frames.map(f => f.scene)).toEqual(['B', undefined])
  })
  it('duplicates frames after the last of them, without their scene heading', () => {
    const b = board(); b.frames[1].scene = 'A'
    const ids = [b.frames[1].id, b.frames[3].id]
    const added = boardDuplicate(b, new Set(ids))
    expect(b.frames.map(f => f.id).slice(4, 6)).toEqual(added)
    expect(b.frames[4].asset).toEqual(b.frames[1].asset)
    expect(b.frames[4].scene).toBeUndefined()
  })
  it('times the animatic', () => {
    const b = board(); b.frames[1].shot = { size: '', lens: '', movement: '', duration: 1.5 }
    expect(timelineTotal(b)).toBe(13.5)
    expect(timelineStart(b, 2)).toBe(4.5)
    expect([0, 3, 4.6, 99].map(t => timelineIndex(b, t))).toEqual([0, 1, 2, 4])
  })
  it('lays frames out in a grid with scene headings', () => {
    const b = board(); b.frames[0].scene = 'A'; b.frames[2].scene = 'B'
    const grid = gridMetrics(940, 300, 16 / 9, 56)
    const l = boardLayout(grid, b)
    expect([...l.headers.keys()]).toEqual([0, 2])
    expect(l.origins[2][0]).toBe(0)
    expect(l.origins[2][1]).toBeGreaterThan(l.origins[1][1])
    for (let i = 0; i < 5; i++) {
      const p: [number, number] = [l.origins[i][0] + grid.cellWidth / 2 - 2, l.origins[i][1] + 20]
      expect([layoutSlot(l, p), layoutFrameAt(l, p), layoutInsertion(l, p)]).toEqual([i, i, i])
    }
    expect(layoutInsertion(l, [900, 5000])).toBe(5)
  })
  it('writes a safe shot list', () => {
    const b = board(); b.frames[0].scene = 'Open'; b.frames[0].note = 'He says "go", then runs'; b.frames[1].note = '=HYPERLINK(1)'
    const csv = shotListCSV(b, emptyLibrary())
    expect(csv).toContain('"He says ""go"", then runs"')
    expect(csv).toContain("'=HYPERLINK(1)")
    expect(csv.split('\r\n')).toHaveLength(7)
  })
})

describe('moodboard', () => {
  it('aligns, distributes, groups and tidies', () => {
    const m: Moodboard = emptyMoodboard(); m.items = [item(0, 0), item(130, 40), item(500, 90)]
    const ids = new Set(m.items.map(i => i.id))
    align(m, ids, 'top')
    expect(new Set(m.items.map(i => ry(i.frame)))).toEqual(new Set([0]))
    distribute(m, ids, 'horizontal')
    expect(m.items.map(i => rx(i.frame))).toEqual([0, 250, 500])
    group(m, new Set([m.items[0].id, m.items[1].id]))
    expect(expandGroups(m, new Set([m.items[0].id])).size).toBe(2)
    ungroup(m, new Set([m.items[1].id]))
    expect(expandGroups(m, new Set([m.items[0].id])).size).toBe(1)
    m.items = [item(0, 0, 300, 100), item(5, 5, 80, 200), item(10, 10, 100, 100), item(0, 0, 400, 100), item(1, 1, 90, 60)]
    const ratios = m.items.map(i => rw(i.frame) / rh(i.frame))
    autoArrange(m, new Set(m.items.map(i => i.id)))
    m.items.forEach((a, k) => {
      expect(rw(a.frame) / rh(a.frame)).toBeCloseTo(ratios[k], 3)
      for (const b of m.items.slice(k + 1)) expect(rx(a.frame) + rw(a.frame) - 1 <= rx(b.frame) || rx(b.frame) + rw(b.frame) - 1 <= rx(a.frame) || ry(a.frame) + rh(a.frame) - 1 <= ry(b.frame) || ry(b.frame) + rh(b.frame) - 1 <= ry(a.frame)).toBe(true)
    })
  })
  it('snaps and resizes turned items around the opposite corner', () => {
    const s = snapRect(rect(103, 500, 50, 50), [rect(0, 0, 100, 100)], 6)
    expect([s.dx, s.dy, s.vertical, s.horizontal]).toEqual([-3, 0, 100, undefined])
    const r = rect(10, 20, 200, 100)
    for (const angle of [0, 30, 90, 215]) {
      const out = resizeTurned(r, 'bottomRight', [40, 55], angle)
      const tl = (q: ReturnType<typeof rect>) => { const a = (angle * Math.PI) / 180; const v = [-rw(q) / 2, -rh(q) / 2]; return [rx(q) + rw(q) / 2 + v[0] * Math.cos(a) - v[1] * Math.sin(a), ry(q) + rh(q) / 2 + v[0] * Math.sin(a) + v[1] * Math.cos(a)] }
      expect(tl(out)[0]).toBeCloseTo(tl(r)[0], 3); expect(tl(out)[1]).toBeCloseTo(tl(r)[1], 3)
      expect(rw(out) / rh(out)).toBeCloseTo(2, 3)
    }
    expect(rw(turnedBounds(r, 90))).toBeCloseTo(100, 3)
  })
  it('stretches with Shift and crops with Alt, the picture staying put', () => {
    const r = rect(100, 100, 200, 100)
    const free = resizeTurned(r, 'bottomRight', [50, -20], 0, true)
    expect([rx(free), ry(free), rw(free), rh(free)]).toEqual([100, 100, 250, 80])
    // Crop from the left: the frame narrows, the picture does not move.
    const a = cropResize(r, 'topLeft', [50, 10], 0)
    expect([rx(a.frame), ry(a.frame), rw(a.frame), rh(a.frame)]).toEqual([150, 110, 150, 90])
    expect(a.crop).toEqual(rect(0.25, 0.1, 0.75, 0.9))
    // Dragging back out stops at the picture's edge and shows it whole again.
    const b = cropResize(a.frame, 'topLeft', [-500, -500], 0, a.crop)
    expect([rx(b.frame), ry(b.frame), rw(b.frame), rh(b.frame)]).toEqual([100, 100, 200, 100])
    expect(b.crop).toBeUndefined()
  })
  it('places pictures keeping proportions and zooms about a point', () => {
    const a = [ref(4000, 1000), ref(1000, 3000), ref(500, 500)]
    placement(a, [50, 70]).forEach((r, k) => expect(rw(r) / rh(r)).toBeCloseTo(a[k].pixelWidth / a[k].pixelHeight, 4))
    const v = { offset: [30, -20] as [number, number], scale: 0.5 }, anchor: [number, number] = [400, 300]
    expect(toCanvas(zoomed(v, 2, anchor), anchor)).toEqual(toCanvas(v, anchor))
  })
  it('draws, extends, erases and keeps fonts in lines', () => {
    const m = emptyMoodboard()
    const a = drawStroke(m, { id: uuid(), tool: 'pen', color: '#FF0000', width: 4, points: [[0, 0], [50, 0], [100, 0]] })
    const b = drawStroke(m, { id: uuid(), tool: 'crayon', color: '#00FF00', width: 12, points: [[0, 200], [150, 200], [300, 200]] })
    // Every line is an item of its own, with nothing grouping them.
    expect(a).not.toBe(b); expect(m.items).toHaveLength(2)
    expect(m.items.every(i => i.groupID === undefined && 'drawing' in i.content)).toBe(true)
    eraseAt(m, [50, 1], 5)
    expect(m.items).toHaveLength(1)
    expect(m.items[0].id).toBe(b)
    eraseAt(m, [150, 200], 5)
    expect(m.items).toHaveLength(0)
    m.lineMode = true
    addSpecimens(m, ['Zed', 'Alpha', 'Mid'].map(f => ({ postScript: f, family: f, style: '', sample: 'Hello', points: 40 })), [10, 10])
    expect(new Set(m.items.map(i => rx(i.frame))).size).toBe(1)
    expect(m.items.map(i => 'font' in i.content ? i.content.font._0.family : '')).toEqual(['Zed', 'Alpha', 'Mid'])
    arrangeLines(m)
    const ys = [...m.items].sort((p, q) => ry(p.frame) - ry(q.frame)).map(i => 'font' in i.content ? i.content.font._0.family : '')
    expect(ys).toEqual(['Alpha', 'Mid', 'Zed'])
    for (const i of m.items) expect(rw(itemBounds(i))).toBe(520)
  })
})

describe('palette, search and tags', () => {
  it('keeps colours in categories with empty boxes to fill', () => {
    const p = projectOf()
    const pal = paletteOf(p.sections.find(s => paletteOf(s))!)!
    paletteAdd(pal, ['#ff0000', '#FF0000', '00ff00', 'nonsense'], pal.categories[0].id)
    expect(pal.categories[0].colors.map(c => c.hex)).toEqual(['#FF0000', '#00FF00'])
    expect(paletteSlots(pal.categories[0])).toBe(6)
    paletteAdd(pal, Array.from({ length: 6 }, (_, i) => `#${(i * 20).toString(16).padStart(2, '0')}0000`), pal.categories[1].id)
    expect(paletteSlots(pal.categories[1])).toBe(12)
    paletteMove(pal, pal.categories[0].colors[0].id, pal.categories[1].id, 0)
    expect(pal.categories[1].colors[0].hex).toBe('#FF0000')
  })
  it('sends colours to a palette whichever section is open', () => {
    const p = newProject('P')
    const first = projectAddToPalette(p, ['#123456'])
    expect(p.sections).toHaveLength(2)
    p.selectedSectionID = p.sections[0].id
    expect(projectAddToPalette(p, ['#654321']).section).toBe(first.section)
    expect(p.sections).toHaveLength(2)
  })
  it('finds items by words in text, tags and names', () => {
    const lib = emptyLibrary(); const id = addProject(lib, 'Night film', [{ name: 'Storyboard', kind: 'storyboard' }])
    const a = ref(); const b = ref()
    const sb = lib.projects[0].sections[0]; boardInsert(storyboardOf(sb)!, [a, b]); storyboardOf(sb)!.frames[1].shot = { size: 'Close-up', lens: '85mm', movement: '' }
    setInfo(lib, a.fileName, { author: 'Ana', tags: parseTags('neon, rain, Neon') })
    expect(lib.info![a.fileName].tags).toEqual(['neon', 'rain'])
    expect(search(lib, 'NEON rain')).toHaveLength(1)
    expect(search(lib, '85mm night')).toHaveLength(1)
    expect(search(lib, 'night')).toHaveLength(2)
    expect(search(lib, 'neon 85mm')).toHaveLength(0)
    expect(search(lib, '  ')).toHaveLength(0)
    void id
  })
})

function projectOf() { const p = newProject('x'); addSection(p, 'palette'); return p }

describe('web helpers', () => {
  it('tries the largest Pinterest picture first', () => {
    expect(pinterestCandidates('https://i.pinimg.com/236x/ab/cd/x.jpg')).toEqual([
      'https://i.pinimg.com/originals/ab/cd/x.jpg', 'https://i.pinimg.com/736x/ab/cd/x.jpg', 'https://i.pinimg.com/236x/ab/cd/x.jpg'])
    for (const u of ['https://example.com/236x/x.jpg', 'http://i.pinimg.com/236x/a/x.jpg', 'https://i.pinimg.com.evil.test/236x/a/x.jpg'])
      expect(pinterestCandidates(u)).toEqual([u])
    expect(isPinPage('https://www.pinterest.com/pin/123/')).toBe(true)
    expect(isPinPage('https://pinterest.evil/pin')).toBe(false)
  })
  it('reads Are.na addresses and blocks', () => {
    expect(arenaBlockID('https://www.are.na/block/123')).toBe(123)
    expect(arenaBlockID('https://evil.test/block/123')).toBeUndefined()
    expect(arenaSlug('https://www.are.na/some-one/My-Channel')).toBe('my-channel')
    expect(arenaSlug('https://example.com/a/b')).toBeUndefined()
    expect(arenaSlug('a b')).toBeUndefined()
    expect(arenaMedia({ id: 1, type: 'Image', image: { src: 'http://x/insecure.jpg' } })).toBeUndefined()
    expect(arenaMedia({ id: 2, type: 'Attachment', attachment: { url: 'https://x/v.mp4', content_type: 'video/mp4' } })).toEqual({ kind: 'video', url: 'https://x/v.mp4', mime: 'video/mp4' })
  })
})

describe('sections from a list', () => {
  it('keeps listed sections and drops the rest', () => {
    const p = newProject('x'); const keep = p.sections[0].id
    setSections(p, [{ id: keep, name: 'Renamed', kind: 'moodboard' }, { name: 'New', kind: 'palette' }, { name: '  ', kind: 'moodboard' }])
    expect(p.sections.map(s => s.name)).toEqual(['Renamed', 'New'])
    expect(p.sections[0].id).toBe(keep)
    expect(edit(emptyLibrary(), l => { l.version = 2 }).version).toBe(2)
    expect(moodboardOf(p.sections[0])).toBeTruthy()
  })
})

describe('the saved view position', () => {
  it('is measured from the middle of the window, as on the Mac', () => {
    // A new board's {0,0} puts the canvas origin in the middle.
    expect(onScreen({ offset: [0, 0], scale: 1 }, [800, 600]).offset).toEqual([400, 300])
    const v = { offset: [-30, 12] as [number, number], scale: 2 }
    expect(toStored(onScreen(v, [1000, 700]), [1000, 700])).toEqual(v)
  })
})

describe('copying and moving between sections', () => {
  const setup = () => {
    const lib = emptyLibrary()
    addProject(lib, 'p', [{ name: 'Mood', kind: 'moodboard' }, { name: 'Board', kind: 'storyboard' }])
    const [mood, board] = lib.projects[0].sections
    const picture = item(0, 0)
    const note = { id: uuid(), content: { text: { _0: 'hi', _1: 'small' as const } }, frame: rect(0, 0, 10, 10), note: '' }
    moodboardOf(mood)!.items.push(picture, note)
    const address = (s: { id: string }) => ({ project: lib.projects[0].id, section: s.id })
    return { lib, mood, board, ids: new Set([picture.id, note.id]), address }
  }
  it('moves pictures to a storyboard and leaves text behind', () => {
    const { lib, mood, board, ids, address } = setup()
    expect(transfer(lib, ids, address(mood), address(board), true)).toBe(1)
    expect(storyboardOf(board)!.frames).toHaveLength(1)
    expect(moodboardOf(mood)!.items).toHaveLength(1)
  })
  it('brings a frame and its sketch to a moodboard as one group', () => {
    const { lib, mood, board, address } = setup()
    const frame = { id: uuid(), asset: ref(), note: '', showsWholeImage: false, strokes: [{ id: uuid(), tool: 'pen' as const, color: '#000000', width: 0.01, points: [[0, 0], [1, 1]] as [number, number][] }] }
    storyboardOf(board)!.frames.push(frame)
    expect(transfer(lib, new Set([frame.id]), address(board), address(mood), false)).toBe(1)
    const added = moodboardOf(mood)!.items.slice(-2)
    expect(added[0].groupID).toBeTruthy()
    expect(added[1].groupID).toBe(added[0].groupID)
    expect(storyboardOf(board)!.frames).toHaveLength(1)
  })
  it('pastes copied elements on the board they came from, as new copies kept together', () => {
    const { mood, ids } = setup()
    const copied = elementsOf(mood, ids)
    moodboardOf(mood)!.items.length = 0 // cut: the originals are gone, the copy still pastes
    expect(placeElements(mood, copied, { point: [100, 100] }).size).toBe(2)
    const items = moodboardOf(mood)!.items
    expect(items).toHaveLength(2)
    expect(items.some(i => ids.has(i.id))).toBe(false)
  })
})

describe('the colour wheel', () => {
  it('turns hex into hue, saturation and brightness and back', () => {
    expect(hexToHsb('#FF0000')).toEqual({ h: 0, s: 1, b: 1 })
    expect(hsbToHex({ h: 240, s: 1, b: 1 })).toBe('#0000FF')
    for (const hex of ['#000000', '#FFFFFF', '#8C8C8C', '#C2FA13', '#E8508B', '#2B6BE4']) expect(hsbToHex(hexToHsb(hex))).toBe(hex)
  })
})

describe('the rounded window on Windows 10', () => {
  it('cuts the four corners and nothing else', () => {
    const rects = roundedShape(100, 60, 10)
    expect(rects.reduce((n, r) => n + r.height, 0)).toBe(60)
    const top = rects.find(r => r.y === 0)!, bottom = rects.find(r => r.y === 59)!
    expect(top.x).toBeGreaterThan(3)
    expect(bottom).toEqual({ ...top, y: 59 })
    expect(rects[0]).toEqual({ x: 0, y: 10, width: 100, height: 40 })
  })
})

describe('adding a website to favourites', () => {
  it('accepts a bare address and names it', () => {
    expect(websiteFrom(' cosmos.so ')).toEqual({ url: 'https://cosmos.so/', name: 'Cosmos' })
    expect(sameAddress('https://cosmos.so/', 'https://www.cosmos.so')).toBe(true)
    expect(sameAddress('https://cosmos.so/', 'https://cosmos.so/a')).toBe(false)
    expect(websiteFrom('https://www.savee.it/pop')).toEqual({ url: 'https://www.savee.it/pop', name: 'Savee' })
  })
  it('refuses words and other kinds of link', () => {
    for (const bad of ['', 'cosmos', 'two words.com', 'file:///c:/x.txt', 'javascript:alert(1)']) expect(websiteFrom(bad)).toBeUndefined()
  })
})

describe('languages', () => {
  const used = () => ['renderer', 'main', 'shared'].flatMap(d => readdirSync(`src/${d}`).filter(f => /\.tsx?$/.test(f))
    .flatMap(f => [...readFileSync(`src/${d}/${f}`, 'utf8').matchAll(/\btr\('((?:[^'\\]|\\.)*)'/g)].map(m => m[1].replace(/\\'/g, "'").replace(/\\n/g, '\n'))))
  it('has all four translations, with the same gaps to fill, for every text the app shows', () => {
    const missing = [...new Set(used())].filter(k => !(k in table))
    expect(missing).toEqual([])
    const gaps = (s: string) => (s.match(/\{\d\}/g) ?? []).sort().join()
    for (const [key, list] of Object.entries(table as Record<string, string[]>)) for (const text of list) expect(gaps(text), key).toBe(gaps(key))
  })
  it('follows the computer, and falls back to English', () => {
    expect(resolveLanguage('system', 'fr-FR')).toBe('fr')
    expect(resolveLanguage('system', 'ja-JP')).toBe('en')
    expect(resolveLanguage('de', 'fr-FR')).toBe('de')
    setLanguage('es'); expect(tr('Add to {0}', 'X')).toBe('Añadir a X')
    setLanguage('en'); expect(tr('Add to {0}', 'X')).toBe('Add to X')
  })
})

describe('closing a section tab', () => {
  const three = () => { const p = newProject('Film'); addSection(p, 'storyboard'); addSection(p, 'palette'); return p }
  it('hides the tab but keeps the section in the project', () => {
    const p = three(), [a, b, c] = p.sections.map(s => s.id)
    selectSection(p, a)
    closeSection(p, b)
    expect(p.sections.map(s => s.id)).toEqual([a, b, c])
    expect(openSections(p).map(s => s.id)).toEqual([a, c])
    expect(p.selectedSectionID).toBe(a)
  })
  it('moves to a neighbouring tab when the shown one is closed, and never closes the last tab', () => {
    const p = three(), [a, b, c] = p.sections.map(s => s.id)
    selectSection(p, b)
    closeSection(p, b)
    expect(p.selectedSectionID).toBe(c)
    closeSection(p, c)
    expect(p.selectedSectionID).toBe(a)
    closeSection(p, a)
    expect(openSections(p).map(s => s.id)).toEqual([a])
    expect(p.closedSectionIDs).toEqual([b, c])
  })
  it('opens the tab again when the section is chosen from the sidebar', () => {
    const p = three(), [a, b] = p.sections.map(s => s.id)
    selectSection(p, a); closeSection(p, b)
    selectSection(p, b)
    expect(openSections(p)).toHaveLength(3)
    expect(p.closedSectionIDs).toBeUndefined()
  })
  it('deleting a section removes it for good, and forgets that it was closed', () => {
    const p = three(), [a, b, c] = p.sections.map(s => s.id)
    selectSection(p, a); closeSection(p, b)
    deleteSection(p, b)
    expect(p.sections.map(s => s.id)).toEqual([a, c])
    expect(p.closedSectionIDs).toBeUndefined()
    selectSection(p, c); closeSection(p, c)
    deleteSection(p, a)
    expect(p.sections.map(s => s.id)).toEqual([c])
    expect(p.selectedSectionID).toBe(c)
    expect(openSections(p)).toHaveLength(1)
  })
  it('a copy of a project has all its tabs open', () => {
    const p = three(); selectSection(p, p.sections[0].id); closeSection(p, p.sections[1].id)
    renewIdentifiers(p)
    expect(p.closedSectionIDs).toBeUndefined()
  })
})

describe('making text and lines bigger or smaller', () => {
  const textItem = (): CanvasItem => ({ id: uuid(), content: { text: { _0: 'Hello', _1: 'medium' } }, frame: rect(100, 100, 200, 40), note: '' })
  it('scales text about its centre and stores the size next to the chosen one', () => {
    const m = emptyMoodboard(), t = textItem()
    m.items.push(t)
    scaleItems(m, new Set([t.id]), 2, (_t, p) => p * 2)
    expect(t.fontScale).toBe(2)
    expect(textSizeOf(t)).toBe(textPoints.medium * 2)
    expect(rw(t.frame)).toBe(400)
    expect(rx(t.frame) + rw(t.frame) / 2).toBe(200)
    scaleItems(m, new Set([t.id]), 0.5)
    expect(t.fontScale).toBeUndefined()
    expect(rw(t.frame)).toBe(200)
  })
  it('keeps the size within limits', () => {
    expect(clampScale(100)).toBe(12); expect(clampScale(0)).toBe(0.25)
  })
  it('scales a line without touching other items', () => {
    const m = emptyMoodboard()
    const id = drawStroke(m, { id: uuid(), tool: 'pen', color: '#FF0000', width: 4, points: [[0, 0], [100, 50]] })!
    const other = item(500, 500); m.items.push(other)
    const before = m.items.find(i => i.id === id)!.frame, otherFrame = other.frame
    scaleItems(m, new Set([id, other.id]), 2)
    const after = m.items.find(i => i.id === id)!.frame
    expect(rw(after)).toBeCloseTo(rw(before) * 2); expect(rh(after)).toBeCloseTo(rh(before) * 2)
    expect(rx(after) + rw(after) / 2).toBeCloseTo(rx(before) + rw(before) / 2)
    expect(other.frame).toEqual(otherFrame)
  })
  it('a thin line still has room around it to be picked', () => {
    const m = emptyMoodboard()
    const id = drawStroke(m, { id: uuid(), tool: 'pen', color: '#000000', width: 2, points: [[0, 0], [200, 0]] })!
    expect(rh(m.items.find(i => i.id === id)!.frame)).toBeGreaterThanOrEqual(16)
  })
})

import { whatsNew } from '../src/main/updater'
describe('release notes', () => {
  it('shows what changed and drops the download table', () => {
    const html = "<h2>What's new</h2>\n<ul>\n<li>Fixed A &amp; B</li>\n<li>Fixed C</li>\n</ul>\n<h2>Choose your download below, under Assets</h2><table></table>"
    expect(whatsNew(html)).toBe("• Fixed A & B\n• Fixed C")
    expect(whatsNew("## What's new\n- One\n\n## Choose your download")).toBe('• One')
    expect(whatsNew([{ version: '1', note: '- Two' }])).toBe('• Two')
    expect(whatsNew(null)).toBe('')
  })
})

describe('links in board texts', () => {
  const id = '11111111-2222-3333-4444-555555555555'
  const url = `frames://element/AAAAAAAA-0000-0000-0000-000000000000/${id}`
  it('links the chosen words, leaving spaces outside', () => {
    expect(linking('see the blue sky', 3, 13, url)).toBe(`see [the blue](${url}) sky`)
  })
  it('replaces a link the words touch', () => {
    const once = linking('a red car', 2, 5, url)
    expect(linking(once, 3, 5, 'https://x.y')).toBe('a [red](https://x.y) car')
  })
  it('removes links', () => {
    const once = linking('a red car', 2, 5, url)
    expect(unlinking(once, 4, 4)).toBe('a red car')
    expect(unlinkingTo(once, id)).toBe('a red car')
  })
  it('shows the words only, with the address kept for a click', () => {
    const once = linking('a red car', 2, 5, url)
    expect(plainBoardText(once)).toBe('a red car')
    expect(boardTextHTML(once)).toContain(`data-blink="${url}"`)
  })
})
