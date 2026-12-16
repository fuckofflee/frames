import { tr } from '../shared/i18n'
// Mirrors FramesCore/Export.swift: the same files, sizes and page layouts.
import {
  AssetRef, BoardSection, ColourPalette, Library, Moodboard, Project, Storyboard, Stroke, frameDuration, infoFor, isLight, isVideo, moodboardOf, paletteOf,
  scenes, shotIsEmpty, shotListCSV, shotSummary, storyboardOf, textSizeOf,
} from '../shared/model'
import { frameAspectValue, itemBounds, itemRotation, rect, rh, rw, rx, ry, unionRects, midX, midY } from '../shared/board'
import { getState, setActivity, warn } from './store'
import { assetUrl, firstPicture } from './media'
import { paintStrokes } from './strokes'
import { ensureFont, fontKey } from './fonts'
import { endTextEditing } from './ui'
import { branchColor, branchPath, branchWidth, depthOf, groupFill, groupFrameRect, hiddenIDs, isMindMap, nodeShape, parentOf } from '../shared/mindmap'

const esc = (s: string) => s.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]!)
const safeName = (s: string) => s.replace(/[\\/:*?"<>|]/g, '-').trim() || 'Frames'
const nothing = 'There’s nothing in this section to export yet.'
const uiFont = '"Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif'
const dark = () => document.documentElement.dataset.scheme === 'dark'

function current(sectionID?: string): { lib: Library; project: Project; section: BoardSection } | undefined {
  const lib = getState().lib
  const project = lib.projects.find(p => p.id === lib.selectedProjectID)
  const section = project?.sections.find(s => s.id === (sectionID ?? project.selectedSectionID))
  return project && section ? { lib, project, section } : undefined
}

/** Shows what is happening, then reveals the saved file or explains the failure. */
async function run(what: string, work: () => Promise<string | null>) {
  setActivity(what)
  try {
    const path = await work()
    if (path) void window.studio.revealInFolder(path)
  } catch (e) { warn((e as Error).message) } finally { setActivity(undefined) }
}

// MARK: Pictures

function load(url: string): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const img = new Image()
    img.crossOrigin = 'anonymous'
    img.onload = () => resolve(img); img.onerror = () => reject(new Error(tr('A picture could not be read.')))
    img.src = url
  })
}
/** The picture for an asset; a video gives its first one. */
const picture = async (a: AssetRef) => load(isVideo(a) ? await firstPicture(assetUrl(a.fileName)) : assetUrl(a.fileName))
const toBytes = (canvas: HTMLCanvasElement) => new Promise<ArrayBuffer>((resolve, reject) => canvas.toBlob(b => (b ? b.arrayBuffer().then(resolve) : reject(new Error(tr('The export couldn’t be created.')))), 'image/png'))
const paper = (isDark: boolean) => (isDark ? '#1b1b1b' : '#fbfbfb')

function wrap(ctx: CanvasRenderingContext2D, text: string, width: number): string[] {
  const lines: string[] = []
  for (const para of text.split('\n')) {
    let line = ''
    for (const word of para.split(/(\s+)/)) {
      if (line && ctx.measureText(line + word).width > width) { lines.push(line.trimEnd()); line = word.trimStart() } else line += word
    }
    lines.push(line)
  }
  return lines
}
function write(ctx: CanvasRenderingContext2D, text: string, x: number, y: number, width: number, size: number, colour: string, family = uiFont, lineHeight = 1.25) {
  ctx.fillStyle = colour; ctx.font = `${size}px ${family}`; ctx.textBaseline = 'top'
  wrap(ctx, text, width).forEach((line, k) => ctx.fillText(line, x, y + k * size * lineHeight))
}

export async function renderMoodboard(board: Moodboard, isDark: boolean): Promise<HTMLCanvasElement> {
  if (!board.items.length) throw new Error(nothing)
  const pad = 48
  // Notes hang below their item.
  const bounds = unionRects(board.items.map(i => (i.note ? unionRects([itemBounds(i), rect(rx(i.frame), ry(i.frame) + rh(i.frame), Math.max(rw(i.frame), 140), 40)]) : itemBounds(i))))
  const width = rw(bounds) + pad * 2, height = rh(bounds) + pad * 2
  const scale = Math.min(2, 8000 / Math.max(width, height))
  const canvas = document.createElement('canvas')
  canvas.width = Math.floor(width * scale); canvas.height = Math.floor(height * scale)
  const ctx = canvas.getContext('2d')!
  ctx.imageSmoothingQuality = 'high'
  ctx.fillStyle = paper(isDark); ctx.fillRect(0, 0, canvas.width, canvas.height)
  ctx.scale(scale, scale)
  ctx.translate(pad - rx(bounds), pad - ry(bounds))
  const ink = (a = 1) => (isDark ? `rgba(255,255,255,${a})` : `rgba(0,0,0,${a})`)
  // Mind maps: group frames, then the branches, under the ideas. Folded ideas stay out.
  const hidden = hiddenIDs(board)
  const shown = board.items.filter(i => !hidden.has(i.id))
  const byID = new Map(shown.map(i => [i.id, i]))
  for (const g of board.groupStyles ?? []) {
    const members = shown.filter(i => i.groupID === g.id)
    if (!members.length) continue
    const box = groupFrameRect(members.map(i => i.frame))
    ctx.save()
    ctx.beginPath(); ctx.roundRect(rx(box), ry(box), rw(box), rh(box), 14)
    ctx.globalAlpha = groupFill(g); ctx.fillStyle = g.color; ctx.fill()
    ctx.globalAlpha = 0.5; ctx.strokeStyle = g.color; ctx.lineWidth = 1.2; ctx.setLineDash([6, 4]); ctx.stroke()
    ctx.globalAlpha = 1; ctx.setLineDash([])
    if (g.name) write(ctx, g.name, rx(box) + 18, ry(box) - 20, 240, 12, g.color)
    ctx.restore()
  }
  for (const l of board.links ?? []) {
    const a = byID.get(l.parent), b = byID.get(l.child)
    if (!a || !b) continue
    ctx.save()
    ctx.strokeStyle = branchColor(board, l.child) ?? ink(0.4); ctx.lineWidth = branchWidth(depthOf(board, l.child)); ctx.lineCap = 'round'
    ctx.stroke(new Path2D(branchPath(a.frame, b.frame)))
    ctx.restore()
  }
  const mind = isMindMap(board)
  for (const item of shown) {
    if (mind) {
      const central = parentOf(board, item.id) === undefined, colour = branchColor(board, item.id) ?? ink()
      const look = nodeShape(item.frame)
      ctx.save()
      ctx.beginPath()
      if ('text' in item.content) {
        ctx.roundRect(rx(look.rect), ry(look.rect), rw(look.rect), rh(look.rect), look.radius)
        ctx.globalAlpha = central ? 0.16 : 0.09; ctx.fillStyle = colour; ctx.fill()
        ctx.globalAlpha = central ? 0.9 : 0.55; ctx.strokeStyle = colour; ctx.lineWidth = central ? 2 : 1.2; ctx.stroke()
      } else {
        ctx.roundRect(rx(item.frame), ry(item.frame), rw(item.frame), rh(item.frame), 6)
        ctx.globalAlpha = 0.75; ctx.strokeStyle = colour; ctx.lineWidth = 2; ctx.stroke()
      }
      ctx.restore()
    }
    const [w, h] = item.frame[1], x = rx(item.frame), y = ry(item.frame)
    ctx.save()
    ctx.translate(midX(item.frame), midY(item.frame))
    ctx.rotate((itemRotation(item) * Math.PI) / 180)
    ctx.translate(-midX(item.frame), -midY(item.frame))
    const c = item.content
    if ('image' in c) {
      try {
        const img = await picture(c.image._0)
        const cr = item.crop ?? rect(0, 0, 1, 1)
        ctx.drawImage(img, rx(cr) * img.naturalWidth, ry(cr) * img.naturalHeight, rw(cr) * img.naturalWidth, rh(cr) * img.naturalHeight, x, y, w, h)
      } catch { ctx.fillStyle = 'rgba(128,128,128,.25)'; ctx.fillRect(x, y, w, h) }
    } else if ('swatch' in c) {
      ctx.fillStyle = c.swatch._0; ctx.fillRect(x, y, w, h)
      write(ctx, c.swatch._0, x + 8, y + h - 22, w - 16, 11, isLight(c.swatch._0) ? '#000' : '#fff')
    } else if ('text' in c) {
      write(ctx, c.text._0, x + 4, y + 4, w - 8, textSizeOf(item), item.color ?? ink())
    } else if ('drawing' in c) {
      const d = c.drawing._0
      ctx.translate(x, y)
      paintStrokes(ctx, d.strokes, w / Math.max(d.size[0], 1), h / Math.max(d.size[1], 1))
      ctx.translate(-x, -y)
    } else if ('font' in c) {
      const s = c.font._0
      await ensureFont(s)
      write(ctx, `${s.family} ${s.style}`.trim(), x, y, w, 11, ink(0.55))
      write(ctx, s.sample, x, y + 18, w, s.points, ink(), `${s.path ? `'${fontKey(s)}', ` : ''}'${s.family}', sans-serif`, 1.2)
    }
    if (item.note) write(ctx, item.note, x, y + h + 6, Math.max(w, 140), 11, ink(0.65))
    ctx.restore()
  }
  return canvas
}

/** The palette's categories as rows of squares, each labelled with its hex code. */
function renderPalette(palette: ColourPalette, isDark: boolean): HTMLCanvasElement {
  const rows = palette.categories.filter(c => c.colors.length)
  if (!rows.length) throw new Error(nothing)
  const square = 120, gap = 14, margin = 48, title = 34, perRow = 6, block = square + 26 + gap
  const width = margin * 2 + perRow * square + (perRow - 1) * gap
  const height = margin * 2 + rows.reduce((t, c) => t + title + Math.ceil(c.colors.length / perRow) * block + 16, 0)
  const canvas = document.createElement('canvas')
  canvas.width = width * 2; canvas.height = height * 2
  const ctx = canvas.getContext('2d')!
  ctx.scale(2, 2)
  ctx.fillStyle = paper(isDark); ctx.fillRect(0, 0, width, height)
  let y = margin
  for (const category of rows) {
    write(ctx, category.name, margin, y, width - margin * 2, 18, isDark ? '#fff' : '#000', `${uiFont}`)
    y += title
    category.colors.forEach((colour, i) => {
      const x = margin + (i % perRow) * (square + gap), top = y + Math.floor(i / perRow) * block
      ctx.fillStyle = colour.hex; ctx.fillRect(x, top, square, square)
      write(ctx, colour.name ?? colour.hex, x, top + square + 5, square, 11, isDark ? 'rgba(255,255,255,.7)' : 'rgba(0,0,0,.7)')
    })
    y += Math.ceil(category.colors.length / perRow) * block + 16
  }
  return canvas
}

// MARK: PDF pages (A4 landscape, 842 × 595 points)

const pageCSS = `
  @page { size: 842pt 595pt; margin: 0; }
  * { box-sizing: border-box; margin: 0; } body { font-family: ${uiFont}; color: #000; }
  .page { width: 842pt; height: 595pt; position: relative; overflow: hidden; break-after: page; } .page:last-child { break-after: auto; }
  .page div, .page img { position: absolute; overflow: hidden; } .page div { white-space: pre-wrap; line-height: 1.2; }
`
const box = (x: number, y: number, w: number, h: number, style = '') => `left:${x}pt;top:${y}pt;width:${w}pt;height:${h}pt;${style}`
const text = (s: string, x: number, y: number, w: number, h: number, size: number, style = '') => `<div style="${box(x, y, w, h, `font-size:${size}pt;${style}`)}">${esc(s)}</div>`
const html = (pages: string[]) => `<!doctype html><meta charset="utf-8"><style>${pageCSS}</style><body>${pages.join('')}</body>`

const titlePage = (title: string, subtitle: string) =>
  `<section class="page">${text(title, 72, 241, 698, 44, 36, 'font-weight:600')}${text(subtitle, 72, 308, 698, 40, 14, 'color:#808080')}</section>`

const imagePage = (canvas: HTMLCanvasElement, isDark: boolean) =>
  `<section class="page" style="background:${paper(isDark)}"><img src="${canvas.toDataURL('image/jpeg', 0.85)}" style="${box(24, 24, 794, 547, 'object-fit:contain')}"></section>`

/** A picture re-encoded small enough for a document. */
async function printImage(a: AssetRef): Promise<string> {
  try {
    const img = await picture(a)
    const k = Math.min(1, 1280 / Math.max(img.naturalWidth, img.naturalHeight))
    const c = document.createElement('canvas')
    c.width = Math.max(1, Math.round(img.naturalWidth * k)); c.height = Math.max(1, Math.round(img.naturalHeight * k))
    c.getContext('2d')!.drawImage(img, 0, 0, c.width, c.height)
    return c.toDataURL('image/jpeg', 0.85)
  } catch { return '' }
}
function sketchImage(strokes: Stroke[], aspect: number): string {
  const c = document.createElement('canvas')
  c.width = 900; c.height = Math.round(900 / aspect)
  paintStrokes(c.getContext('2d')!, strokes, c.width, c.height)
  return c.toDataURL('image/png')
}

async function storyboardPages(board: Storyboard, title: string, lib: Library): Promise<string[]> {
  const margin = 36, gap = 18, textHeight = 58, header = 30
  const ratio = frameAspectValue(board)
  const columns = ratio < 0.8 ? 5 : ratio < 1.2 ? 4 : 3
  const cellWidth = (842 - margin * 2 - gap * (columns - 1)) / columns
  const available = 595 - margin * 2 - header
  const imageHeight = Math.min(cellWidth / ratio, available - textHeight)
  const imageWidth = imageHeight * ratio
  const perPage = Math.max(1, Math.floor((available + gap) / (imageHeight + textHeight + gap))) * columns
  const sheets = scenes(board).flatMap(scene => {
    const list: { scene: typeof scene; from: number; to: number }[] = []
    for (let from = scene.from; from < scene.to; from += perPage) list.push({ scene, from, to: Math.min(from + perPage, scene.to) })
    return list
  })
  const pages: string[] = []
  for (const [number, sheet] of sheets.entries()) {
    const heading = sheet.scene.title !== undefined ? `${title}  ›  ${sheet.scene.title}  (${+sheet.scene.duration.toFixed(2)}s)` : title
    let body = text(heading, margin, margin - 2, 600, 18, 13, 'font-weight:600') + text(`${number + 1} / ${sheets.length}`, 842 - margin - 80, margin, 80, 18, 9, 'color:#808080;text-align:right')
    for (let index = sheet.from; index < sheet.to; index++) {
      const slot = index - sheet.from, f = board.frames[index]
      const x = margin + (slot % columns) * (cellWidth + gap), y = margin + header + Math.floor(slot / columns) * (imageHeight + textHeight + gap)
      const src = await printImage(f.asset)
      const area = box(x, y, imageWidth, imageHeight)
      body += `<div style="${area}background:#f2f2f2"></div>`
      if (src) body += `<img src="${src}" style="${area}object-fit:${f.showsWholeImage ? 'contain' : 'cover'}">`
      if (f.strokes?.length) body += `<img src="${sketchImage(f.strokes, ratio)}" style="${area}">`
      const shot = f.shot && !shotIsEmpty(f.shot) ? `   ${shotSummary(f.shot)}` : ''
      body += text(String(index + 1).padStart(2, '0') + shot, x, y + imageHeight + 4, imageWidth, 11, 8, 'font-weight:600')
      const author = infoFor(lib, f.asset).author
      body += text([f.note, author ? `Source: ${author}` : ''].filter(Boolean).join('\n'), x, y + imageHeight + 18, imageWidth, textHeight - 18, 8, 'color:#555')
    }
    pages.push(`<section class="page">${body}</section>`)
  }
  return pages
}

// MARK: Commands

/** Exports the open section: a PDF for a storyboard, otherwise a picture. 'csv' saves a storyboard's shot list. */
export async function exportSection(format?: 'csv', sectionID?: string) {
  endTextEditing()
  const cur = current(sectionID)
  if (!cur) return
  const { lib, project, section } = cur
  const board = storyboardOf(section), mood = moodboardOf(section), palette = paletteOf(section)
  if (format === 'csv') {
    if (!board) return
    // The byte order mark makes spreadsheet apps read accents correctly.
    const bytes = new TextEncoder().encode('﻿' + shotListCSV(board, lib))
    return run('Exporting…', () => window.studio.saveFile(`${safeName(project.name)} - shot list.csv`, bytes.buffer as ArrayBuffer, [{ name: 'CSV', extensions: ['csv'] }]))
  }
  const name = safeName(`${project.name} - ${section.name}`)
  await run('Exporting…', async () => {
    if (board) {
      if (!board.frames.length) throw new Error(nothing)
      return window.studio.savePdfFromHtml(`${name}.pdf`, html(await storyboardPages(board, project.name, lib)), true)
    }
    const canvas = mood ? await renderMoodboard(mood, dark()) : renderPalette(palette!, dark())
    return window.studio.saveFile(`${name}.png`, await toBytes(canvas), [{ name: 'PNG', extensions: ['png'] }])
  })
}

/** A presentation document: a cover, then each chosen section behind its own title page. */
export async function exportDeck(project: Project, chosen: Set<string>, subtitle: string, darkPages: boolean) {
  await run(tr('Making the deck…'), async () => {
    const lib = getState().lib
    const sections = project.sections.filter(s => chosen.has(s.id) && (
      storyboardOf(s)?.frames.length || moodboardOf(s)?.items.length || paletteOf(s)?.categories.some(c => c.colors.length)))
    if (!sections.length) throw new Error(nothing)
    const pages = [titlePage(project.name, subtitle)]
    for (const s of sections) {
      pages.push(titlePage(s.name, project.name))
      const board = storyboardOf(s), mood = moodboardOf(s), palette = paletteOf(s)
      if (board) pages.push(...await storyboardPages(board, s.name, lib))
      else pages.push(imagePage(mood ? await renderMoodboard(mood, darkPages) : renderPalette(palette!, darkPages), darkPages))
    }
    return window.studio.savePdfFromHtml(`${safeName(project.name)} - deck.pdf`, html(pages), true)
  })
}

// MARK: Animatic video

/** Turns the open storyboard into an MP4: each frame shown for its duration, with sketches and the soundtrack. */
export async function exportVideo() {
  endTextEditing()
  const cur = current()
  const board = cur && storyboardOf(cur.section)
  if (!cur || !board) return
  if (!board.frames.length) return warn(nothing)
  const target = await window.studio.videoSavePath(`${safeName(cur.project.name)}.mp4`)
  if (!target) return
  const aspect = frameAspectValue(board)
  const even = (n: number) => Math.max(2, Math.round(n / 2) * 2)
  const width = aspect >= 1 ? 1920 : even(1920 * aspect), height = aspect >= 1 ? even(1920 / aspect) : 1920
  await run(tr('Making the video…'), async () => {
    const frames: { jpeg: ArrayBuffer; seconds: number }[] = []
    for (let i = 0; i < board.frames.length; i++) {
      setActivity(tr('Preparing frame {0} of {1}…', i + 1, board.frames.length))
      const f = board.frames[i]
      const canvas = document.createElement('canvas')
      canvas.width = width; canvas.height = height
      const ctx = canvas.getContext('2d')!
      ctx.fillStyle = '#000'; ctx.fillRect(0, 0, width, height)
      const img = await picture(f.asset)
      const k = (f.showsWholeImage ? Math.min : Math.max)(width / img.naturalWidth, height / img.naturalHeight)
      ctx.drawImage(img, (width - img.naturalWidth * k) / 2, (height - img.naturalHeight * k) / 2, img.naturalWidth * k, img.naturalHeight * k)
      if (f.strokes?.length) paintStrokes(ctx, f.strokes, width, height)
      const blob = await new Promise<Blob | null>(r => canvas.toBlob(r, 'image/jpeg', 0.93))
      if (!blob) throw new Error(tr('A frame could not be prepared.'))
      frames.push({ jpeg: await blob.arrayBuffer(), seconds: frameDuration(f) })
    }
    setActivity(tr('Making the video…'))
    await window.studio.makeVideo(target, frames, board.soundtrack?.fileName ?? null, width, height)
    return target
  })
}
