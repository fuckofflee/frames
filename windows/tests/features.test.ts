import { describe, expect, it } from 'vitest'
import { CanvasItem, Moodboard, Project, addSection, kindOf, moodboardOf, newProject, renewIdentifiers, uuid } from '../src/shared/model'
import { rect, rx, ry, rw, rh, removeItems, intersects, bringForward, sendBackward } from '../src/shared/board'
import {
  addChild, addSibling, branchColor, branchPath, childrenOf, copyLinks, depthOf, descendants, frameGroup, groupFill, hiddenIDs, keepsLayout, layoutMindMap, link,
  parentOf, place, resizeNode, setAllCollapsed, settle, sideOf, toggleCollapsed, unlink,
} from '../src/shared/mindmap'
import { addNote, blockPrefix, deleteNote, findLinks, linkTarget, linkURL, nextPrefix, noteTags, noteTitle, notesLinkingTo, parseLink, sortedNotes, updateNote } from '../src/shared/notes'
import { embedURL, startSeconds, thumbnailCandidates, videoTitle, watchURL, youTubeID } from '../src/shared/youtube'
import { arranged, basicLayouts, swapped, unlocked, leaf, leaves, removing, renewed, settingFraction, split, updating, validNode } from '../src/shared/areas'

const text = (t: string, x = 0, y = 0, w = 100, h = 30): CanvasItem => ({ id: uuid(), content: { text: { _0: t, _1: 'small' } }, frame: rect(x, y, w, h), note: '' })
function mindMap(): { m: Moodboard; root: CanvasItem } {
  const root = text('Centre', -50, -15)
  return { m: { items: [root], viewport: { offset: [0, 0], scale: 1 }, purpose: 'mindmap' } as Moodboard, root }
}

describe('mind maps', () => {
  it('starts a mind map section with a central idea', () => {
    const p = newProject('P')
    const id = addSection(p, 'mindmap', 'Map')
    const s = p.sections.find(x => x.id === id)!
    expect(kindOf(s)).toBe('mindmap')
    expect(moodboardOf(s)!.items).toHaveLength(1)
    expect(keepsLayout(moodboardOf(s)!)).toBe(true)
  })

  it('hangs children beside their parent, alternating sides around the centre, without overlaps', () => {
    const { m, root } = mindMap()
    const kids = [1, 2, 3, 4].map(n => text(`Idea ${n}`))
    for (const k of kids) addChild(m, k, root.id)
    expect(childrenOf(m, root.id)).toHaveLength(4)
    expect(new Set(kids.map(k => sideOf(m, k.id)))).toEqual(new Set([1, -1]))
    const shown = m.items.filter(i => i.id !== root.id)
    for (const a of shown) for (const b of shown) if (a !== b) expect(intersects(a.frame, b.frame)).toBe(false)
    expect(depthOf(m, kids[0].id)).toBe(1)
    expect(branchColor(m, kids[0].id)).toBeTruthy()
    expect(branchColor(m, root.id)).toBeUndefined()
  })

  it('adds a sibling under the same parent and pushes later ones down', () => {
    const { m, root } = mindMap()
    const a = text('A'), b = text('B')
    addChild(m, a, root.id); addChild(m, b, root.id); addChild(m, text('C'), root.id)
    const side = sideOf(m, a.id)
    const s = text('S')
    addSibling(m, s, a.id)
    expect(parentOf(m, s.id)).toBe(root.id)
    expect(sideOf(m, s.id)).toBe(side)
    const sibling = m.items.find(i => i.id === s.id)!
    expect(ry(sibling.frame)).toBeGreaterThan(ry(m.items.find(i => i.id === a.id)!.frame))
  })

  it('refuses loops, moves branches and keeps them when the middle goes', () => {
    const { m, root } = mindMap()
    const a = text('A'), b = text('B')
    addChild(m, a, root.id); addChild(m, b, a.id)
    expect(link(m, root.id, b.id)).toBe(false)
    expect(descendants(m, new Set([root.id]))).toEqual(new Set([a.id, b.id]))
    removeItems(m, new Set([a.id]))
    expect(parentOf(m, b.id)).toBe(root.id)
    unlink(m, new Set([b.id]))
    expect(parentOf(m, b.id)).toBeUndefined()
  })

  it('folds branches and lays out only what shows', () => {
    const { m, root } = mindMap()
    const a = text('A'), b = text('B')
    addChild(m, a, root.id); addChild(m, b, a.id)
    toggleCollapsed(m, a.id)
    expect(hiddenIDs(m)).toEqual(new Set([b.id]))
    toggleCollapsed(m, a.id)
    setAllCollapsed(m, true)
    expect(m.collapsed).toEqual([a.id])
    setAllCollapsed(m, false)
    expect(m.collapsed).toBeUndefined()
  })

  it('tidies every branch beside its parent', () => {
    const { m, root } = mindMap()
    const kids = [text('A', 300, 400), text('B', 300, -400), text('C', 300, 0)]
    m.items.push(...kids)
    m.links = kids.map(k => ({ parent: root.id, child: k.id }))
    layoutMindMap(m, true)
    const placed = m.items.filter(i => i.id !== root.id)
    for (const i of placed) expect(rx(i.frame)).toBe(50 + 64)
    // Order is kept: B on top, then C, then A.
    const order = [...placed].sort((p, q) => ry(p.frame) - ry(q.frame)).map(i => (i.content as { text: { _0: string } }).text._0)
    expect(order).toEqual(['B', 'C', 'A'])
  })

  it('settles a dropped idea off the others, and places a branch hung on a node', () => {
    const { m, root } = mindMap()
    const a = text('A'), b = text('B', -40, -10)
    addChild(m, a, root.id)
    m.items.push(b)
    settle(m, new Set([b.id]))
    expect(intersects(m.items.find(i => i.id === b.id)!.frame, root.frame)).toBe(false)
    expect(link(m, b.id, a.id)).toBe(true)
    place(m, b.id, a.id)
    const placed = m.items.find(i => i.id === b.id)!
    expect(rx(placed.frame)).toBeGreaterThan(rx(m.items.find(i => i.id === a.id)!.frame))
  })

  it('keeps the edge facing the parent when an idea grows', () => {
    const { m, root } = mindMap()
    const a = text('A', -300, 0)
    m.items.push(a); link(m, a.id, root.id)
    const right = rx(a.frame) + rw(a.frame)
    resizeNode(m, a.id, 180)
    const now = m.items.find(i => i.id === a.id)!
    expect(rw(now.frame)).toBe(180)
    expect(rx(now.frame) + rw(now.frame)).toBe(right)
  })

  it('frames groups, copies branches and draws curves', () => {
    const { m, root } = mindMap()
    const a = text('A')
    addChild(m, a, root.id)
    const g = frameGroup(m, new Set([root.id, a.id]), 'Group', '#E0402F')
    expect(m.groupStyles).toEqual([{ id: g, name: 'Group', color: '#E0402F' }])
    // Grouping a group again keeps its name, colour and fill.
    m.groupStyles![0].opacity = 0.4
    expect(frameGroup(m, new Set([root.id, a.id]), 'Other', '#2F7DE0')).toBe(g)
    expect(m.groupStyles).toEqual([{ id: g, name: 'Group', color: '#E0402F', opacity: 0.4 }])
    expect(groupFill(m.groupStyles![0])).toBe(0.4)
    delete m.groupStyles![0].opacity
    const copies = new Map([[root.id, uuid()], [a.id, uuid()]])
    copyLinks(m, copies)
    expect(m.links).toContainEqual({ parent: copies.get(root.id), child: copies.get(a.id) })
    expect(branchPath(rect(0, 0, 10, 10), rect(100, 0, 10, 10))).toMatch(/^M16 5 C/)
    expect(rh(a.frame)).toBe(30)
  })

  it('renews identifiers in branches and in note links', () => {
    const lib = { version: 1, projects: [] as Project[] }
    const p = newProject('P')
    const s = p.sections[0], m = moodboardOf(s)!
    const a = text('A'), b = text('B')
    m.items.push(a, b); m.links = [{ parent: a.id, child: b.id }]
    p.notes = [{ id: uuid(), text: `[A](${linkURL({ kind: 'element', section: s.id, element: a.id })})`, created: 0, modified: 0 }]
    lib.projects.push(p)
    renewIdentifiers(p)
    const m2 = moodboardOf(p.sections[0])!
    expect(m2.links![0].parent).toBe(m2.items[0].id)
    expect(findLinks(p.notes![0].text)[0].link).toEqual({ kind: 'element', section: p.sections[0].id, element: m2.items[0].id })
  })
})

describe('notes', () => {
  it('reads and writes links to the board', () => {
    const id = uuid(), el = uuid()
    expect(parseLink(linkURL({ kind: 'element', section: id, element: el }))).toEqual({ kind: 'element', section: id.toUpperCase(), element: el.toUpperCase() })
    expect(parseLink('frames://section/nope')).toBeUndefined()
    expect(findLinks(`see [the shot](frames://section/${id}) here`)[0].text).toBe('the shot')
  })

  it('finds titles, tags, list prefixes and linked notes', () => {
    const p = newProject('P')
    const s = p.sections[0]
    const first = addNote(p, `# Plan\n#idea and #FFAA00 [it](frames://section/${s.id})`)
    addNote(p, 'Second')
    expect(noteTitle(p.notes!.find(n => n.id === first)!)).toBe('Plan')
    expect(noteTags(p.notes!.find(n => n.id === first)!)).toEqual(['idea'])
    expect(notesLinkingTo(p, s.id).map(n => n.id)).toEqual([first])
    expect(linkTarget(p, { kind: 'section', section: s.id })?.kind).toBe('section')
    expect(blockPrefix('  - [ ] task')).toBe('  - [ ] ')
    expect(nextPrefix('3. ')).toBe('4. ')
    expect(nextPrefix('- [x] ')).toBe('- [ ] ')
    updateNote(p, first, n => { n.pinned = true })
    expect(sortedNotes(p)[0].id).toBe(first)
    deleteNote(p, first)
    expect(p.notes).toHaveLength(1)
  })
})

describe('YouTube', () => {
  it('finds the video in every kind of address', () => {
    for (const u of ['https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=1m5s', 'https://youtu.be/dQw4w9WgXcQ', 'https://www.youtube.com/shorts/dQw4w9WgXcQ',
      'https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ', 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg']) expect(youTubeID(u)).toBe('dQw4w9WgXcQ')
    expect(youTubeID('https://example.com/watch?v=dQw4w9WgXcQ')).toBeUndefined()
    expect(startSeconds('https://youtu.be/x?t=1m5s')).toBe(65)
    expect(startSeconds('https://youtu.be/x?t=83')).toBe(83)
    expect(watchURL('dQw4w9WgXcQ', 65)).toBe('https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=65s')
    expect(videoTitle('(3) A song - YouTube')).toBe('A song')
    expect(thumbnailCandidates('dQw4w9WgXcQ')[0]).toContain('maxresdefault')
    expect(embedURL('dQw4w9WgXcQ', 5)).toMatch(/^https:\/\/www\.youtube-nocookie\.com\/embed\/dQw4w9WgXcQ\?.*start=5/)
  })
})

describe('areas', () => {
  it('splits, closes and resizes areas', () => {
    const board = leaf('board'), notes = leaf('notes')
    const root = split('horizontal', 0.5, board, notes)
    const [a, b] = leaves(root)
    expect(leaves(removing(root, b.id)!)).toEqual([a])
    expect((settingFraction(root, (root as { split: { id: string } }).split.id, 0.3) as { split: { fraction: number } }).split.fraction).toBe(0.3)
    expect(leaves(updating(root, a.id, x => ({ ...x, kind: 'browse' })))[0].kind).toBe('browse')
    expect(leaves(renewed(root)).map(x => x.id)).not.toContain(a.id)
    expect(validNode(root)).toBe(true)
    expect(validNode({ leaf: { _0: { id: 1 } } })).toBe(false)
  })

  it('rearranges what is on screen, keeping the areas themselves, with Research last', () => {
    const board = leaf('board'), web = leaf('browse'), root = split('horizontal', 0.4, web, board)
    const stacked = arranged(root, basicLayouts[2].root, true)
    expect(leaves(stacked).map(a => a.id)).toEqual([leaves(board)[0].id, leaves(web)[0].id])
    expect(leaves(arranged(root, basicLayouts[0].root, true))).toEqual(leaves(board))
  })

  it('fills new places from what is spare', () => {
    const three = arranged(leaf('board'), basicLayouts[3].root, true, [{ kind: 'board', sectionID: 'S' }, { kind: 'notes' }])
    expect(leaves(three).map(a => [a.kind, a.sectionID])).toEqual([['board', undefined], ['board', 'S'], ['notes', undefined]])
  })

  it('keeps a locked Research on its side through any layout', () => {
    const lock = (n: ReturnType<typeof leaf>) => updating(n, leaves(n)[0].id, a => ({ ...a, locked: true }))
    for (const [first, second, side] of [[lock(leaf('browse')), leaf('board'), 0], [leaf('board'), lock(leaf('browse')), 1]] as const) {
      for (const layout of basicLayouts) {
        const next = arranged(split('horizontal', 0.5, first, second), layout.root, true)
        const all = leaves(next)
        expect(all.filter(a => a.kind === 'browse')).toHaveLength(1)
        expect(all[side === 0 ? 0 : all.length - 1].locked).toBe(true)
      }
    }
  })

  it('swaps two areas, but not a locked one', () => {
    const a = leaf('board'), b = leaf('notes'), root = split('horizontal', 0.5, a, b)
    const ids = [leaves(a)[0].id, leaves(b)[0].id]
    expect(leaves(swapped(root, ids[0], ids[1])).map(x => x.id)).toEqual([ids[1], ids[0]])
    const held = updating(root, ids[0], x => ({ ...x, locked: true }))
    expect(swapped(held, ids[0], ids[1])).toBe(held)
    expect(leaves(unlocked(held)!).map(x => x.id)).toEqual([ids[1]])
  })
})

describe('layers with + and -', () => {
  const board = () => {
    const a = text('a', 0, 0), b = text('b', 500, 0), c = text('c', 50, 10), d = text('d', 60, 5)
    return { m: { items: [a, b, c, d], viewport: { offset: [0, 0], scale: 1 } } as Moodboard, a, b, c, d }
  }
  const order = (m: Moodboard) => m.items.map(i => (i.content as { text: { _0: string } }).text._0).join('')

  it('moves up past the next overlapping item, skipping ones elsewhere', () => {
    const { m, a } = board()
    expect(bringForward(m, new Set([a.id]))).toBe(true)
    expect(order(m)).toBe('bcad')
    bringForward(m, new Set([a.id]))
    expect(order(m)).toBe('bcda')
    expect(bringForward(m, new Set([a.id]))).toBe(false)
  })

  it('moves down under the next overlapping item', () => {
    const { m, d } = board()
    sendBackward(m, new Set([d.id]))
    expect(order(m)).toBe('abdc')
    sendBackward(m, new Set([d.id]))
    expect(order(m)).toBe('dabc')
    expect(sendBackward(m, new Set([d.id]))).toBe(false)
  })
})
