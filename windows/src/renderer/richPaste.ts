// Text copied with its look, from a web page, Word, Google Docs or a mail, turned into what
// Frames writes: Markdown for a note, or the look of a text element on a board.

type Marks = { bold: boolean; italic: boolean; strike: boolean; code: boolean; link?: string }
const plainMarks: Marks = { bold: false, italic: false, strike: false, code: false }

const skipped = new Set(['script', 'style', 'head', 'title', 'meta', 'link', 'template', 'noscript', 'img', 'svg', 'video', 'audio', 'iframe', 'object', 'button', 'select'])
const blocks = new Set(['p', 'div', 'section', 'article', 'header', 'footer', 'main', 'nav', 'aside', 'figure', 'figcaption', 'table', 'tbody', 'thead', 'tr', 'dl', 'dt', 'dd', 'address', 'center', 'form', 'fieldset', 'details', 'summary'])
const mono = /monospace|courier|consolas|menlo|monaco|sf mono/i

function weightIsBold(value: string): boolean | undefined {
  if (!value) return undefined
  if (value === 'bold' || value === 'bolder') return true
  if (value === 'normal' || value === 'lighter') return false
  const n = Number(value)
  return Number.isFinite(n) ? n >= 600 : undefined
}

function marksOf(el: HTMLElement, outer: Marks, heading: boolean): Marks {
  const tag = el.tagName.toLowerCase(), style = el.style
  const m = { ...outer }
  if (tag === 'b' || tag === 'strong') m.bold = true
  if (tag === 'i' || tag === 'em' || tag === 'cite') m.italic = true
  if (tag === 's' || tag === 'del' || tag === 'strike') m.strike = true
  if (tag === 'code' || tag === 'kbd' || tag === 'samp' || tag === 'tt') m.code = true
  // Inline styles win over tags: Google Docs wraps everything in <b style="font-weight:normal">.
  const weight = weightIsBold(style.fontWeight)
  if (weight !== undefined) m.bold = weight
  if (style.fontStyle === 'italic' || style.fontStyle === 'oblique') m.italic = true
  else if (style.fontStyle === 'normal') m.italic = false
  if (/line-through/.test(style.textDecoration || style.textDecorationLine || '')) m.strike = true
  if (style.fontFamily && mono.test(style.fontFamily)) m.code = true
  if (tag === 'a') {
    const href = el.getAttribute('href') ?? ''
    if (/^(https?:|mailto:)/i.test(href)) m.link = href
  }
  if (heading) m.bold = false
  return m
}

function sameMarks(a: Marks, b: Marks) {
  return a.bold === b.bold && a.italic === b.italic && a.strike === b.strike && a.code === b.code && a.link === b.link
}

/** One line's words with their marks. Spaces stay outside the marks, so "**word** next" never becomes "**word **next". */
function inline(runs: [string, Marks][]): string {
  const merged: [string, Marks][] = []
  for (const [text, marks] of runs) {
    const last = merged[merged.length - 1]
    if (last && sameMarks(last[1], marks)) last[0] += text; else merged.push([text, marks])
  }
  let out = ''
  for (const [piece, marks] of merged) {
    const lead = /^ */.exec(piece)![0], trail = piece.length > lead.length ? / *$/.exec(piece)![0] : ''
    let core = piece.slice(lead.length, piece.length - trail.length)
    if (!core) { out += piece; continue }
    if (marks.code) core = '`' + core.replace(/`/g, "'") + '`'
    else {
      if (marks.strike) core = `~~${core}~~`
      if (marks.italic) core = `*${core}*`
      if (marks.bold) core = `**${core}**`
    }
    if (marks.link) core = `[${core.replace(/]/g, '')}](${marks.link})`
    out += lead + core + trail
  }
  return out.replace(/ {2,}/g, ' ').trim()
}

/** HTML from the clipboard as a note's Markdown: headings, bold, italic, struck-through and code words, web links, lists, to-dos and quotes. */
export function htmlToMarkdown(html: string): string {
  const doc = new DOMParser().parseFromString(html, 'text/html')
  const lines: string[] = []
  const lists: { ordered: boolean; n: number }[] = []
  let runs: [string, Marks][] = [], prefix = '', quote = 0
  const flush = () => {
    const text = inline(runs)
    runs = []
    // A list item's mark waits for its words, which can sit in a <p> inside it.
    if (text) { lines.push((quote ? '> ' : '') + prefix + text); prefix = '' }
  }
  const walk = (node: Node, marks: Marks, heading: boolean, pre: boolean) => {
    if (node.nodeType === Node.TEXT_NODE) {
      const text = (node.textContent ?? '').replace(/ /g, ' ')
      if (pre) { for (const [i, line] of text.split('\n').entries()) { if (i) flush(); runs.push([line, plainMarks]) } }
      else runs.push([text.replace(/\s+/g, ' '), marks])
      return
    }
    if (node.nodeType !== Node.ELEMENT_NODE) return
    const el = node as HTMLElement, tag = el.tagName.toLowerCase()
    if (skipped.has(tag)) return
    if (tag === 'input') {
      if ((el as HTMLInputElement).type === 'checkbox' && lists.length && /^ *- $/.test(prefix)) prefix = prefix.replace(/- $/, (el as HTMLInputElement).checked ? '- [x] ' : '- [ ] ')
      return
    }
    if (tag === 'br') { flush(); return }
    if (tag === 'hr') { flush(); lines.push('---'); return }
    const children = (m: Marks, h = heading, p = pre) => { for (const child of el.childNodes) walk(child, m, h, p) }
    const level = /^h([1-6])$/.exec(tag)
    if (level) {
      flush()
      prefix = '#'.repeat(Math.min(Number(level[1]), 3)) + ' '
      children(marksOf(el, plainMarks, true), true)
      flush(); prefix = ''; return
    }
    if (tag === 'ul' || tag === 'ol') {
      flush()
      lists.push({ ordered: tag === 'ol', n: Number(el.getAttribute('start') ?? 1) - 1 })
      children(marks)
      flush(); lists.pop(); return
    }
    if (tag === 'li') {
      flush()
      const list = lists[lists.length - 1] ?? { ordered: false, n: 0 }
      list.n++
      const checked = el.getAttribute('aria-checked') ?? el.dataset.checked
      prefix = '    '.repeat(Math.max(lists.length - 1, 0)) +
        (checked === 'true' ? '- [x] ' : checked === 'false' ? '- [ ] ' : list.ordered ? `${list.n}. ` : '- ')
      children(marksOf(el, marks, heading))
      flush(); prefix = ''; return
    }
    if (tag === 'blockquote') { flush(); quote++; children(marksOf(el, marks, heading)); flush(); quote--; return }
    if (tag === 'pre') {
      flush(); lines.push('```')
      children(plainMarks, false, true)
      const text = runs.map(r => r[0]).join(''); runs = []
      if (text) lines.push(text)
      lines.push('```'); return
    }
    if (tag === 'td' || tag === 'th') { children(marksOf(el, marks, heading)); runs.push(['  ', plainMarks]); return }
    if (blocks.has(tag)) { flush(); children(marksOf(el, marks, heading)); flush(); return }
    children(marksOf(el, marks, heading))
  }
  walk(doc.body, plainMarks, false, false)
  flush()
  return lines.join('\n').replace(/\n{3,}/g, '\n\n').trim()
}

// MARK: A board's text

export type PastedLook = { font?: string; points?: number; bold: boolean; italic: boolean; color?: string }

function hexOf(css: string): string | undefined {
  let r: number, g: number, b: number
  const rgb = /rgba?\(\s*(\d+)[,\s]+(\d+)[,\s]+(\d+)/.exec(css), hex = /^#([0-9a-f]{3}|[0-9a-f]{6})$/i.exec(css.trim())
  if (rgb) [r, g, b] = [Number(rgb[1]), Number(rgb[2]), Number(rgb[3])]
  else if (hex) { const h = hex[1].length === 3 ? [...hex[1]].map(c => c + c).join('') : hex[1]; [r, g, b] = [0, 2, 4].map(i => parseInt(h.slice(i, i + 2), 16)) }
  else return undefined
  // Black, white and greys follow the theme.
  const max = Math.max(r, g, b), min = Math.min(r, g, b)
  if (max === 0 || (max - min) / max < 0.12) return undefined
  return '#' + [r, g, b].map(v => v.toString(16).padStart(2, '0')).join('').toUpperCase()
}

/** How the first words of copied HTML look: typeface, size, weight, slant and colour. */
export function lookOf(html: string): PastedLook {
  const doc = new DOMParser().parseFromString(html, 'text/html')
  const walker = doc.createTreeWalker(doc.body, NodeFilter.SHOW_TEXT)
  let node: Node | null
  while ((node = walker.nextNode()) && !(node.textContent ?? '').trim()) { /* skip blank text */ }
  const look: PastedLook = { bold: false, italic: false }
  if (!node) return look
  let bold: boolean | undefined, italic: boolean | undefined
  for (let el = node.parentElement; el && el !== doc.body; el = el.parentElement) {
    const tag = el.tagName.toLowerCase(), s = el.style
    if (bold === undefined) bold = weightIsBold(s.fontWeight) ?? (/^(b|strong|h[1-6])$/.test(tag) ? true : undefined)
    if (italic === undefined) italic = s.fontStyle ? s.fontStyle !== 'normal' : /^(i|em|cite)$/.test(tag) ? true : undefined
    if (!look.font && s.fontFamily) {
      const family = s.fontFamily.split(',')[0].trim().replace(/^["']|["']$/g, '')
      if (family && !/^(serif|sans-serif|monospace|system-ui|-apple-system|inherit|initial)$/i.test(family)) look.font = family
    }
    if (look.points === undefined && s.fontSize) {
      const size = /^([\d.]+)(px|pt)$/.exec(s.fontSize)
      if (size) look.points = Number(size[1]) * (size[2] === 'pt' ? 4 / 3 : 1)
    }
    if (look.points === undefined && /^h[1-6]$/.test(tag)) look.points = [32, 24, 19, 16, 13, 11][Number(tag[1]) - 1]
    if (!look.color && s.color) look.color = hexOf(s.color)
  }
  look.bold = bold ?? false
  look.italic = italic ?? false
  return look
}
