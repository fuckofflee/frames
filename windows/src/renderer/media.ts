import { tr } from '../shared/i18n'
import { AssetInfo, AssetRef, Library, setInfo } from '../shared/model'
import { pinterestCandidates } from '../shared/web'
import { thumbnailCandidates, watchURL, youTubeID, videoTitle, startSeconds } from '../shared/youtube'
import { announce, edit, warn } from './store'
import { setStage } from './pending'

export const assetUrl = (fileName: string) => `frames-asset://asset/${encodeURIComponent(fileName)}`
export const backgroundUrl = (fileName: string) => `frames-asset://background/${encodeURIComponent(fileName)}`
export const extOf = (name: string) => name.split('.').pop()?.toLowerCase() ?? ''
export const videoExts = new Set(['mp4', 'm4v', 'mov', 'webm'])
export const isVideoName = (name: string) => videoExts.has(extOf(name))

/** Reads the shown size (and length, for videos) of a stored file. */
export async function measure(fileName: string): Promise<AssetRef> {
  const url = assetUrl(fileName)
  if (isVideoName(fileName)) {
    return new Promise((resolve, reject) => {
      const v = document.createElement('video')
      v.preload = 'metadata'
      v.onloadedmetadata = () => v.videoWidth > 0 && v.videoHeight > 0
        ? resolve({ fileName, pixelWidth: v.videoWidth, pixelHeight: v.videoHeight, duration: isFinite(v.duration) ? v.duration : 0 })
        : reject(new Error(tr('That video has no picture.')))
      v.onerror = () => reject(new Error(tr('That video can’t be played here. Try MP4 or MOV (H.264).')))
      v.src = url
    })
  }
  const img = new Image()
  img.src = url
  try { await img.decode() } catch { throw new Error(tr('That file can’t be read as a picture.')) }
  if (!img.naturalWidth || !img.naturalHeight) throw new Error(tr('That file can’t be read as a picture.'))
  return { fileName, pixelWidth: img.naturalWidth, pixelHeight: img.naturalHeight }
}

export interface Imported { asset: AssetRef; info?: AssetInfo }

async function finish(results: PromiseSettledResult<Imported>[]): Promise<Imported[]> {
  const ok = results.flatMap(r => (r.status === 'fulfilled' ? [r.value] : []))
  const failed = results.filter(r => r.status === 'rejected') as PromiseRejectedResult[]
  if (failed.length) {
    const first = (failed[0].reason as Error).message
    warn(failed.length === 1 ? first : tr('{0} items couldn’t be imported. {1}', failed.length, first))
  }
  if (ok.length) edit((lib: Library) => { for (const i of ok) if (i.info) setInfo(lib, i.asset.fileName, i.info) })
  return ok
}

export async function importPaths(paths: string[]): Promise<Imported[]> {
  return finish(await Promise.allSettled(paths.map(async p => ({ asset: await measure((await window.studio.storeFile(p)).fileName) }))))
}
export async function importFiles(files: File[]): Promise<Imported[]> {
  return finish(await Promise.allSettled(files.map(async f => {
    const path = window.studio.pathForFile(f)
    const fileName = path ? (await window.studio.storeFile(path)).fileName : (await window.studio.storeBytes(await f.arrayBuffer(), extOf(f.name) || 'png')).fileName
    return { asset: await measure(fileName) }
  })))
}
/** Addresses to try in order, with what is known about where they came from. */
export interface WebPick { urls: string[]; info?: AssetInfo }
/** `pending` is a frame already on a board (pending.ts) that shows how a single import goes. */
export async function importWeb(picks: WebPick[], pending?: string): Promise<Imported[]> {
  return finish(await Promise.allSettled(picks.map(async pick => {
    const got = await window.studio.fetchMedia(pick.urls, undefined, pending)
    if (pending) setStage(pending, { kind: 'storing', size: got.size })
    const asset = await measure(got.fileName)
    if (pending) setStage(pending, { kind: 'stored', size: got.size })
    return { asset, info: pick.info ?? { source: got.url } }
  })))
}

/** What a page said about the last thing dragged out of it. */
let lastWebDrag: { link: string; image: string; title: string; at: number; site: string } | undefined
export const rememberWebDrag = (d: { link: string; image: string; title: string }, site: string) => { lastWebDrag = { ...d, at: Date.now(), site } }

/** Turns what the page reported into addresses worth trying, largest first. */
export function webPickFrom(d: { link: string; image: string; title: string }, site: string, page?: string): WebPick | undefined {
  if (!d.image && !d.link) return undefined
  const title = d.title || undefined
  const video = youTubePick(d.link, d.title) ?? youTubePick(d.image, d.title)
  if (video) return video
  if (site === 'arena' && d.link && /\/block\/\d+/.test(d.link)) return { urls: [`arena-block:${d.link}`, ...(d.image ? [d.image] : [])], info: { source: d.link, title } }
  const isPin = /pinterest/.test(site) || d.image.includes('pinimg.com')
  if (isPin && d.image) return { urls: pinterestCandidates(d.image), info: { source: /\/pin\//.test(d.link) ? d.link : page, title } }
  if (d.image) return { urls: [d.image], info: { source: d.link && d.link !== d.image ? d.link : page, title } }
  return undefined
}

/** A YouTube video can't be saved: the board keeps its thumbnail and plays the video in its place. */
export function youTubePick(link: string, title?: string, seconds?: number): WebPick | undefined {
  const id = link ? youTubeID(link) : undefined
  if (!id) return undefined
  const at = seconds ?? startSeconds(link)
  return { urls: thumbnailCandidates(id), info: { source: watchURL(id), title: (title && videoTitle(title)) || undefined, video: watchURL(id, at) } }
}

/** Everything a drop could mean: files, or addresses dragged out of a web page. */
export async function importDrop(dt: DataTransfer): Promise<Imported[]> {
  const files = [...dt.files].filter(f => /^(image|video)\//.test(f.type) || /\.(png|jpe?g|gif|webp|bmp|avif|jxl|tiff?|heic|mp4|m4v|mov|webm)$/i.test(f.name))
  if (files.length) return importFiles(files)
  const recent = lastWebDrag && Date.now() - lastWebDrag.at < 60_000 ? lastWebDrag : undefined
  lastWebDrag = undefined
  if (recent) { const pick = webPickFrom(recent, recent.site); if (pick) return importWeb([await resolveArena(pick)]) }
  const urls = (dt.getData('text/uri-list') || dt.getData('text/plain')).split(/\r?\n/).filter(u => /^https:\/\//.test(u))
  if (urls.length) return importWeb(urls.map(u => youTubePick(u) ?? { urls: pinterestCandidates(u), info: { source: u } }))
  const html = dt.getData('text/html')
  const src = /<img[^>]+src=["']([^"']+)["']/i.exec(html)?.[1]
  if (src?.startsWith('https://')) return importWeb([{ urls: pinterestCandidates(src), info: { source: src } }])
  warn(tr('Nothing in that drop could be imported. Drop images or videos, or use the + on a picture in the browse panel.'))
  return []
}

/** An Are.na block page leads to the original file, which the site's API names. */
export async function resolveArena(pick: WebPick): Promise<WebPick> {
  const first = pick.urls[0]
  if (!first?.startsWith('arena-block:')) return pick
  const id = /\/block\/(\d+)/.exec(first)?.[1]
  const rest = pick.urls.slice(1)
  if (!id) return { ...pick, urls: rest }
  try {
    const block = await window.studio.arena(`blocks/${id}`)
    const url = block.attachment?.content_type?.startsWith('video/') ? block.attachment.url : block.image?.src
    const info: AssetInfo = {
      source: block.source?.url ?? `https://www.are.na/block/${id}`, author: block.user ? `${block.user.name} on Are.na` : undefined, title: block.title ?? undefined,
    }
    return { urls: [...(url ? [url] : []), ...rest], info }
  } catch { return { ...pick, urls: rest } }
}

export async function chooseAndImport(kind: 'media' | 'image' = 'media'): Promise<Imported[]> {
  const paths = await window.studio.chooseFiles(kind)
  return paths.length ? importPaths(paths) : []
}
export { announce }

/** The first picture of a video, as a data address. */
export function firstPicture(url: string): Promise<string> {
  return new Promise((resolve, reject) => {
    const v = document.createElement('video')
    v.crossOrigin = 'anonymous'; v.muted = true; v.preload = 'auto'
    v.onloadeddata = () => {
      const c = document.createElement('canvas')
      c.width = v.videoWidth; c.height = v.videoHeight
      c.getContext('2d')!.drawImage(v, 0, 0)
      resolve(c.toDataURL('image/png'))
    }
    v.onerror = () => reject(new Error(tr('A video clip could not be read.')))
    v.src = url
  })
}
