// A text element on a board can hold a little Markdown, so text pasted with its look keeps it:
// headings, bold, italic, struck-through and code words, links, lists and quotes.
// Away from editing the marks are not shown, only the look they give. Same rules as the Mac (BoardText.swift).

const marks = /\*\*\S|__\S|~~\S|`[^`\n]+`|\[[^\]\n]+\]\((?:https?|frames):\/\/|^#{1,3} |^\s*[-*+] |^\s*\d+[.)] |^> |(^|[^\w*])\*[^\s*]/m

/** Whether the text uses any of the marks this understands. */
export const hasMarks = (text: string) => marks.test(text)

const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')

const inline = /\*\*(?=\S)(.+?)(?<=\S)\*\*|__(?=\S)(.+?)(?<=\S)__|~~(?=\S)(.+?)(?<=\S)~~|`([^`\n]+)`|\[([^\]\n]+)\]\(((?:https?|frames):\/\/[^)\s]+)\)|(?<![*\w])\*(?=[^\s*])([^*\n]+?)(?<=\S)\*(?![*\w])|(?<![_\w])_(?=[^\s_])([^_\n]+?)(?<=\S)_(?![_\w])/g

function parse(text: string): string {
  let out = '', cursor = 0
  for (const m of text.matchAll(inline)) {
    out += esc(text.slice(cursor, m.index))
    if (m[1] ?? m[2]) out += `<b>${parse(m[1] ?? m[2])}</b>`
    else if (m[3]) out += `<s>${parse(m[3])}</s>`
    else if (m[4]) out += `<code>${esc(m[4])}</code>`
    else if (m[5]) out += `<u class="bt-link" data-blink="${esc(m[6])}">${parse(m[5])}</u>`
    else if (m[7] ?? m[8]) out += `<i>${parse(m[7] ?? m[8])}</i>`
    cursor = m.index! + m[0].length
  }
  return out + esc(text.slice(cursor))
}

/** The text as HTML, lines kept apart by "\n" (shown with white-space: pre-wrap). */
export function boardTextHTML(text: string): string {
  return text.split('\n').map(line => {
    const heading = /^(#{1,3}) /.exec(line)
    if (heading) return `<span class="bt-h${heading[1].length}">${parse(line.slice(heading[0].length))}</span>`
    const quote = /^> ?/.exec(line)
    if (quote) return `<i>${parse(line.slice(quote[0].length))}</i>`
    const item = /^(\s*)[-*+] (\[[ xX]\] )?/.exec(line)
    if (item) return esc(item[1]) + (item[2] ? (item[2][1] === ' ' ? '☐ ' : '☑ ') : '• ') + parse(line.slice(item[0].length))
    return parse(line)
  }).join('\n')
}

// MARK: Links

const linkPattern = /\[([^\]\n]+)\]\(((?:https?|frames):\/\/[^)\s]+)\)/g

/** The words as they are read, without any marks. */
export function plainBoardText(text: string): string {
  if (!hasMarks(text)) return text
  return boardTextHTML(text).replace(/<[^>]+>/g, '').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&amp;/g, '&')
}

export interface BoardLink { start: number; end: number; words: string; url: string }

/** The link written around a place in the text, `[words](address)`. */
export function linkAround(text: string, a: number, b: number): BoardLink | undefined {
  for (const m of text.matchAll(linkPattern)) {
    const start = m.index!, end = start + m[0].length
    const touches = a === b ? a > start && a < end : a < end && b > start
    if (touches) return { start, end, words: m[1], url: m[2] }
  }
  return undefined
}

/** Turns the chosen words into a link to `url`. A link they touch is replaced by the new one. */
export function linking(text: string, a: number, b: number, url: string): string {
  a = Math.max(0, Math.min(a, text.length)); b = Math.max(a, Math.min(b, text.length))
  let words = text.slice(a, b)
  const old = linkAround(text, a, b)
  if (old) {
    const start = Math.min(a, old.start), end = Math.max(b, old.end)
    words = text.slice(start, old.start) + old.words + text.slice(old.end, end)
    a = start; b = end
  }
  // Spaces at either end stay outside the link.
  const lead = words.length - words.trimStart().length, trail = words.length - words.trimEnd().length
  const core = words.trim().replace(/\[/g, '(').replace(/]/g, ')').replace(/\n/g, ' ')
  if (!core) return text
  return text.slice(0, a) + words.slice(0, lead) + `[${core}](${url})` + words.slice(words.length - trail) + text.slice(b)
}

/** Takes away the link around a place in the text, keeping its words. */
export function unlinking(text: string, a: number, b: number): string {
  const found = linkAround(text, a, b)
  return found ? text.slice(0, found.start) + found.words + text.slice(found.end) : text
}

/** Takes away every link whose address mentions `id`, keeping the words: for something deleted. */
export function unlinkingTo(text: string, id: string): string {
  if (!text.includes(id)) return text
  return text.replace(linkPattern, (whole, words: string, url: string) => (url.includes(id) ? words : whole))
}
