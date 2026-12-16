import { basicLayouts } from '../shared/areas'
import { setLanguage, tr } from '../shared/i18n'
import { app, BrowserWindow, clipboard, ClipboardItem, dialog, ipcMain, Menu, nativeImage, nativeTheme, net, protocol, safeStorage, session, shell, systemPreferences } from 'electron'
import { randomUUID } from 'node:crypto'
import { appendFileSync, existsSync, mkdirSync, readdirSync, readFileSync, renameSync, rmSync, statSync, writeFileSync, copyFileSync } from 'node:fs'
import { basename, extname, join, resolve, sep } from 'node:path'
import { pathToFileURL } from 'node:url'
import { spawn } from 'node:child_process'
import { release, tmpdir } from 'node:os'
import JSZip from 'jszip'
import { runTestSteps } from './testHarness'
import { setUpPeek } from './peek'
import { checkAtStart, checkForUpdates } from './updater'
import { roundedShape } from '../shared/shape'

// The test steps run scripts from a file, so installed copies never read them.
if (app.isPackaged) delete process.env.FRAMES_TEST_OUT

// MARK: Where things are kept

/** The Mac app uses the same layout. In development on a Mac the folder differs, so the two never mix. */
function dataDir(): string {
  if (process.env.FRAMES_DATA_DIR) return resolve(process.env.FRAMES_DATA_DIR)
  return process.platform === 'win32' ? join(app.getPath('appData'), 'Frames') : join(app.getPath('appData'), 'Frames-Electron')
}
// A test data folder takes the settings and web sign-ins with it, so the real profile is never touched.
if (process.env.FRAMES_DATA_DIR) app.setPath('userData', join(dataDir(), 'Profile'))

const dir = () => { const d = dataDir(); mkdirSync(d, { recursive: true }); return d }
const assetsDir = () => { const d = join(dir(), 'Assets'); mkdirSync(d, { recursive: true }); return d }
const backgroundDir = () => { const d = join(dir(), 'Background'); mkdirSync(d, { recursive: true }); return d }
const logoDir = () => { const d = join(dir(), 'Logo'); mkdirSync(d, { recursive: true }); return d }
const libraryFile = () => join(dir(), 'library.json')
const snapshotsDir = () => join(dir(), 'Backups')

const mediaTypes: Record<string, string> = {
  png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', gif: 'image/gif', webp: 'image/webp', bmp: 'image/bmp', avif: 'image/avif', jxl: 'image/jxl',
  svg: 'image/svg+xml', tif: 'image/tiff', tiff: 'image/tiff', heic: 'image/heic', mp4: 'video/mp4', m4v: 'video/x-m4v', mov: 'video/quicktime',
  webm: 'video/webm', mp3: 'audio/mpeg', m4a: 'audio/mp4', wav: 'audio/wav', aif: 'audio/aiff', aiff: 'audio/aiff', ogg: 'audio/ogg', flac: 'audio/flac',
}
const extensionFor: Record<string, string> = Object.fromEntries(Object.entries(mediaTypes).filter(([e]) => !['jpeg', 'tif', 'aif'].includes(e)).map(([e, m]) => [m, e]))
const plainName = (n: string) => !!n && !/[\\/]/.test(n) && !n.startsWith('.') && n !== '..'

protocol.registerSchemesAsPrivileged([{ scheme: 'frames-asset', privileges: { standard: true, secure: true, supportFetchAPI: true, corsEnabled: true, stream: true, bypassCSP: true } }])

// MARK: Library file

function today() { return new Date().toISOString().slice(0, 10) }
function snapshotIfNeeded() {
  const file = libraryFile()
  if (!existsSync(file)) return
  mkdirSync(snapshotsDir(), { recursive: true })
  const target = join(snapshotsDir(), `library-${today()}.json`)
  if (!existsSync(target)) copyFileSync(file, target)
  const old = readdirSync(snapshotsDir()).filter(f => f.endsWith('.json')).sort().reverse().slice(14)
  for (const f of old) rmSync(join(snapshotsDir(), f), { force: true })
}
function filesIn(lib: any): Set<string> {
  const names = new Set<string>()
  for (const p of [...(lib.projects ?? []), ...(lib.templates ?? []).map((t: any) => t.project)]) {
    for (const s of p.sections ?? []) {
      const c = s.content
      const sb = c.storyboard?._0
      if (sb) { for (const f of sb.frames) names.add(f.asset.fileName); if (sb.soundtrack) names.add(sb.soundtrack.fileName) }
      const mb = c.moodboard?._0
      if (mb) for (const i of mb.items) if (i.content.image) names.add(i.content.image._0.fileName)
    }
  }
  return names
}
let pruned = false
ipcMain.handle('library:load', () => {
  const file = libraryFile()
  if (!existsSync(file)) return { library: null }
  try {
    const library = JSON.parse(readFileSync(file, 'utf8'))
    if (!Array.isArray(library.projects) || typeof library.version !== 'number' || library.version > 1) throw new Error('unsupported')
    snapshotIfNeeded()
    if (!pruned) {
      pruned = true
      // Files that neither the library nor a retained backup refers to.
      const keep = filesIn(library)
      if (existsSync(snapshotsDir())) for (const f of readdirSync(snapshotsDir())) {
        try { for (const n of filesIn(JSON.parse(readFileSync(join(snapshotsDir(), f), 'utf8')))) keep.add(n) } catch { /* unreadable backup */ }
      }
      for (const f of readdirSync(assetsDir())) if (!keep.has(f)) rmSync(join(assetsDir(), f), { force: true })
    }
    return { library }
  } catch {
    const copy = join(dir(), `library-unreadable-${Math.floor(Date.now() / 1000)}.json`)
    try { copyFileSync(file, copy) } catch { /* nothing to keep */ }
    return { library: null, warning: `Your library could not be read. A copy was saved as ${basename(copy)} in ${dir()}.` }
  }
})
ipcMain.handle('library:save', (_e, library: unknown) => {
  snapshotIfNeeded()
  const tmp = libraryFile() + '.tmp'
  writeFileSync(tmp, JSON.stringify(library, null, 2))
  renameSync(tmp, libraryFile())
})
ipcMain.handle('library:snapshots', () => {
  if (!existsSync(snapshotsDir())) return []
  return readdirSync(snapshotsDir()).filter(f => f.endsWith('.json')).sort().reverse().flatMap(f => {
    try { return [{ date: f.replace(/^library-|\.json$/g, ''), library: JSON.parse(readFileSync(join(snapshotsDir(), f), 'utf8')) }] } catch { return [] }
  })
})

// MARK: Assets

ipcMain.handle('assets:storeFile', (_e, path: string) => {
  const ext = extname(path).slice(1).toLowerCase()
  if (!mediaTypes[ext]) throw new Error(tr('That kind of file can’t be imported.'))
  const fileName = `${randomUUID().toUpperCase()}.${ext}`
  copyFileSync(path, join(assetsDir(), fileName))
  return { fileName, original: basename(path) }
})
ipcMain.handle('assets:storeBytes', (_e, bytes: ArrayBuffer, ext: string) => {
  ext = ext.toLowerCase().replace(/^\./, '')
  if (!mediaTypes[ext]) throw new Error(tr('That kind of file can’t be imported.'))
  const fileName = `${randomUUID().toUpperCase()}.${ext}`
  writeFileSync(join(assetsDir(), fileName), Buffer.from(bytes))
  return { fileName }
})
/** Downloads the first of several addresses that is a picture or a video. */
ipcMain.handle('assets:fetchMedia', async (e, urls: string[], _arenaToken?: boolean, ticket?: string) => {
  let last = 'That link isn’t an image or video.'
  for (const url of urls) {
    try {
      if (!url.startsWith('https://')) continue
      const response = await net.fetch(url, { headers: { 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130 Safari/537.36' } })
      if (!response.ok) { last = `The site answered ${response.status}.`; continue }
      const mime = (response.headers.get('content-type') ?? '').split(';')[0].trim().toLowerCase()
      const ext = extensionFor[mime]
      if (!ext || !/^(image|video)\//.test(mime)) { last = 'That link isn’t an image or video.'; continue }
      // Read in pieces, telling the window how far it got when it asked (a ticket).
      const total = Number(response.headers.get('content-length') ?? -1) || -1
      const parts: Buffer[] = []
      let got = 0, told = 0
      const reader = response.body?.getReader()
      if (reader) {
        for (;;) {
          const { done, value } = await reader.read()
          if (done) break
          parts.push(Buffer.from(value)); got += value.byteLength
          if (got > 400 * 1024 * 1024) break
          const now = Date.now()
          if (ticket && now - told > 80) { told = now; e.sender.send('media:progress', ticket, got, total) }
        }
      }
      if (ticket) e.sender.send('media:progress', ticket, got, total > 0 ? total : got)
      const bytes = Buffer.concat(parts)
      if (bytes.length > 400 * 1024 * 1024) { last = 'That file is too large.'; continue }
      const fileName = `${randomUUID().toUpperCase()}.${ext}`
      writeFileSync(join(assetsDir(), fileName), bytes)
      return { fileName, url, mime, size: bytes.length }
    } catch (error) { last = (error as Error).message }
  }
  throw new Error(last)
})


// MARK: Dialogs and exports

const filters: Record<string, Electron.FileFilter[]> = {
  media: [{ name: 'Images and videos', extensions: ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'avif', 'jxl', 'tif', 'tiff', 'heic', 'mp4', 'm4v', 'mov', 'webm'] }],
  image: [{ name: 'Images', extensions: ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'avif', 'jxl', 'tif', 'tiff', 'heic'] }],
  audio: [{ name: 'Audio', extensions: ['mp3', 'm4a', 'wav', 'aif', 'aiff', 'ogg', 'flac'] }],
  font: [{ name: 'Fonts', extensions: ['ttf', 'otf', 'ttc', 'otc'] }],
  project: [{ name: 'Frames project', extensions: ['framesproject'] }],
}
const named = (list: Electron.FileFilter[]) => list.map(f => ({ ...f, name: tr(f.name) }))
ipcMain.handle('dialog:files', async (_e, kind: string) => {
  const r = await dialog.showOpenDialog({ properties: ['openFile', 'multiSelections'], filters: named(filters[kind]) })
  return r.canceled ? [] : r.filePaths
})
ipcMain.handle('dialog:folder', async () => {
  const r = await dialog.showOpenDialog({ properties: ['openDirectory'] })
  return r.canceled ? null : r.filePaths[0]
})
// Under the test harness, exports are written to its folder instead of asking.
async function savePath(name: string, filters?: Electron.FileFilter[]): Promise<string | null> {
  const safe = name.replace(/[\\/:*?"<>|]/g, '-')
  if (process.env.FRAMES_TEST_OUT) return join(process.env.FRAMES_TEST_OUT, safe)
  const r = await dialog.showSaveDialog({ defaultPath: safe, filters })
  return r.canceled || !r.filePath ? null : r.filePath
}
ipcMain.handle('dialog:save', async (_e, name: string, bytes: ArrayBuffer, f?: Electron.FileFilter[]) => {
  const path = await savePath(name, f)
  if (path) writeFileSync(path, Buffer.from(bytes))
  return path
})
ipcMain.handle('export:pdf', async (_e, name: string, html: string, landscape: boolean) => {
  const path = await savePath(name, [{ name: 'PDF', extensions: ['pdf'] }])
  if (!path) return null
  const win = new BrowserWindow({ show: false, webPreferences: { sandbox: true } })
  try {
    const file = join(app.getPath('temp'), `frames-print-${randomUUID()}.html`)
    writeFileSync(file, html)
    await win.loadFile(file)
    await win.webContents.executeJavaScript('Promise.all([...document.images].map(i => i.complete ? 0 : new Promise(r => { i.onload = i.onerror = r })))')
    writeFileSync(path, await win.webContents.printToPDF({ landscape, pageSize: 'A4', preferCSSPageSize: true, printBackground: true, margins: { top: 0, bottom: 0, left: 0, right: 0 } }))
    rmSync(file, { force: true })
  } finally { win.destroy() }
  return path
})

// MARK: Video export (an animatic made with the ffmpeg that ships with the app)

function ffmpegPath(): string {
  // eslint-disable-next-line @typescript-eslint/no-var-requires
  const bin = require('ffmpeg-static') as string
  return bin.replace('app.asar' + sep, 'app.asar.unpacked' + sep)
}
ipcMain.handle('video:savePath', async (_e, name: string) => {
  if (process.env.FRAMES_TEST_OUT) return join(process.env.FRAMES_TEST_OUT, 'test.mp4')
  const r = await dialog.showSaveDialog({ defaultPath: name.replace(/[\\/:*?"<>|]/g, '-'), filters: [{ name: 'MP4 video', extensions: ['mp4'] }] })
  return r.canceled || !r.filePath ? null : r.filePath
})
ipcMain.handle('video:make', async (_e, target: string, frames: { jpeg: ArrayBuffer; seconds: number }[], soundtrack: string | null, width: number, height: number) => {
  if (!frames.length) throw new Error(tr('There are no frames to export.'))
  if (soundtrack && !plainName(soundtrack)) throw new Error(tr('The soundtrack file name is not valid.'))
  const work = join(tmpdir(), `frames-video-${randomUUID()}`)
  mkdirSync(work, { recursive: true })
  try {
    let list = ''
    frames.forEach((f, i) => { writeFileSync(join(work, `f${i}.jpg`), Buffer.from(f.jpeg)); list += `file 'f${i}.jpg'\nduration ${Math.max(f.seconds, 0.1).toFixed(3)}\n` })
    list += `file 'f${frames.length - 1}.jpg'\n`
    writeFileSync(join(work, 'list.txt'), list)
    const audio = soundtrack && existsSync(join(assetsDir(), soundtrack)) ? join(assetsDir(), soundtrack) : undefined
    const out = join(work, 'out.mp4')
    const args = ['-y', '-f', 'concat', '-safe', '0', '-i', 'list.txt', ...(audio ? ['-i', audio] : []),
      '-vf', `scale=${width}:${height},fps=30,format=yuv420p`, '-c:v', 'libx264', '-preset', 'medium', '-crf', '20',
      ...(audio ? ['-c:a', 'aac', '-b:a', '192k', '-shortest'] : []), '-movflags', '+faststart', out]
    await new Promise<void>((resolveRun, reject) => {
      const p = spawn(ffmpegPath(), args, { cwd: work, windowsHide: true })
      let log = ''
      p.stderr.on('data', d => { log = (log + d).slice(-2000) })
      p.on('error', e => reject(new Error(tr('The video encoder could not start: {0}', e.message))))
      p.on('close', code => (code === 0 ? resolveRun() : reject(new Error(tr('The video could not be made.\n{0}', log.split('\n').slice(-4).join('\n'))))))
    })
    copyFileSync(out, target)
    return target
  } finally { rmSync(work, { recursive: true, force: true }) }
})
ipcMain.handle('shell:reveal', (_e, path: string) => shell.showItemInFolder(path))
ipcMain.handle('clipboard:image', async (_e, png: ArrayBuffer) => {
  if (nativeImage.createFromBuffer(Buffer.from(png)).isEmpty()) throw new Error('not a picture')
  await clipboard.write([new ClipboardItem({ 'image/png': new Blob([png], { type: 'image/png' }) })])
})
ipcMain.handle('edit:command', (e, command: string) => {
  const page = e.sender
  if (command === 'cut') page.cut(); else if (command === 'copy') page.copy()
  else if (command === 'paste') page.paste(); else if (command === 'pasteAndMatchStyle') page.pasteAndMatchStyle()
})
ipcMain.handle('shell:openExternal', (_e, url: string) => { if (/^https?:\/\//.test(url)) return shell.openExternal(url) })

// MARK: Fonts

const fontExt = new Set(['ttf', 'otf', 'ttc', 'otc'])
function facesIn(path: string) {
  // eslint-disable-next-line @typescript-eslint/no-require-imports
  const fontkit = require('fontkit')
  try {
    const opened = fontkit.openSync(path)
    const fonts = Array.isArray(opened.fonts) ? opened.fonts : [opened]
    return fonts.flatMap((f: any) => f.familyName && f.postscriptName && !String(f.familyName).startsWith('.')
      ? [{ path, family: String(f.familyName), style: String(f.subfamilyName ?? ''), postScript: String(f.postscriptName) }] : [])
  } catch { return [] }
}
function walk(folder: string, found: string[], limit: number) {
  if (found.length >= limit) return
  for (const entry of readdirSync(folder, { withFileTypes: true })) {
    if (entry.name.startsWith('.')) continue
    const p = join(folder, entry.name)
    if (entry.isDirectory()) walk(p, found, limit)
    else if (fontExt.has(extname(entry.name).slice(1).toLowerCase())) found.push(p)
    if (found.length >= limit) return
  }
}
ipcMain.handle('fonts:scan', (_e, folder: string) => {
  const files: string[] = []
  walk(folder, files, 600)
  const seen = new Set<string>()
  return files.flatMap(facesIn).filter(f => !seen.has(f.postScript) && seen.add(f.postScript))
    .sort((a, b) => (a.family + a.style).localeCompare(b.family + b.style))
})
ipcMain.handle('fonts:faces', (_e, paths: string[]) => paths.filter(p => fontExt.has(extname(p).slice(1).toLowerCase())).flatMap(facesIn))
ipcMain.handle('fonts:read', (_e, path: string) => {
  if (!fontExt.has(extname(path).slice(1).toLowerCase())) throw new Error(tr('Not a font file.'))
  const b = readFileSync(path)
  return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength)
})

// MARK: Project files (.framesproject: a zip with project.json and Assets/, as the Mac app writes)

function projectFileNames(project: any): string[] {
  const names = new Set<string>()
  for (const s of project.sections ?? []) {
    const sb = s.content.storyboard?._0
    if (sb) { for (const f of sb.frames) names.add(f.asset.fileName); if (sb.soundtrack) names.add(sb.soundtrack.fileName) }
    const mb = s.content.moodboard?._0
    if (mb) for (const i of mb.items) if (i.content.image) names.add(i.content.image._0.fileName)
  }
  return [...names]
}
ipcMain.handle('project:backUp', async (_e, project: any, info: Record<string, unknown>, suggested: string) => {
  const r = await dialog.showSaveDialog({ defaultPath: `${suggested.replace(/[\\/:*?"<>|]/g, '-')}.framesproject`, filters: named(filters.project) })
  if (r.canceled || !r.filePath) return null
  const zip = new JSZip()
  const names = projectFileNames(project)
  zip.file('project.json', JSON.stringify({ version: 1, project, info: Object.fromEntries(Object.entries(info ?? {}).filter(([k]) => names.includes(k))) }))
  for (const n of names) if (plainName(n) && existsSync(join(assetsDir(), n))) zip.file(`Assets/${n}`, readFileSync(join(assetsDir(), n)))
  const out = await zip.generateAsync({ type: 'nodebuffer', compression: 'DEFLATE' })
  const tmp = r.filePath + '.partial'
  writeFileSync(tmp, out)
  renameSync(tmp, r.filePath)
  return r.filePath
})
async function readProject(path: string) {
  const zip = await JSZip.loadAsync(readFileSync(path))
  const manifestFile = zip.file('project.json')
  if (!manifestFile) throw new Error(tr('That file isn’t a readable Frames project.'))
  const manifest = JSON.parse(await manifestFile.async('string'))
  if (manifest.version !== 1 || !manifest.project || !Array.isArray(manifest.project.sections) || !manifest.project.sections.length)
    throw new Error(tr('That file isn’t a readable Frames project.'))
  // The file may come from anywhere: only plain names are accepted, and only files inside the archive.
  for (const n of projectFileNames(manifest.project)) {
    if (!plainName(n)) throw new Error(tr('That file isn’t a readable Frames project.'))
    const entry = zip.file(`Assets/${n}`)
    if (!entry) continue
    const target = join(assetsDir(), n)
    if (!resolve(target).startsWith(resolve(assetsDir()) + sep)) continue
    if (!existsSync(target)) writeFileSync(target, await entry.async('nodebuffer'))
  }
  return { project: manifest.project, info: manifest.info ?? {} }
}
ipcMain.handle('project:read', async (_e, path?: string) => {
  if (!path) {
    const r = await dialog.showOpenDialog({ properties: ['openFile'], filters: named(filters.project) })
    if (r.canceled) return null
    path = r.filePaths[0]
  }
  return readProject(path)
})

// MARK: Background picture

ipcMain.handle('background:choose', async () => {
  const r = await dialog.showOpenDialog({ properties: ['openFile'], filters: named(filters.image) })
  if (r.canceled) return null
  const ext = extname(r.filePaths[0]).slice(1).toLowerCase()
  const name = `${randomUUID().toUpperCase()}.${ext}`
  copyFileSync(r.filePaths[0], join(backgroundDir(), name))
  for (const f of readdirSync(backgroundDir())) if (f !== name) rmSync(join(backgroundDir(), f), { force: true })
  return name
})
ipcMain.handle('background:clear', () => { for (const f of readdirSync(backgroundDir())) rmSync(join(backgroundDir(), f), { force: true }) })

// A logo of your own, shown above the sidebar instead of the Neptun mark.
ipcMain.handle('logo:choose', async () => {
  const r = await dialog.showOpenDialog({ properties: ['openFile'], filters: named([{ name: 'Images', extensions: ['svg', 'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'avif'] }]) })
  if (r.canceled) return null
  const ext = extname(r.filePaths[0]).slice(1).toLowerCase()
  const name = `${randomUUID().toUpperCase()}.${ext}`
  copyFileSync(r.filePaths[0], join(logoDir(), name))
  return name
})
/** Removes every stored logo but the one in use. */
ipcMain.handle('logo:keep', (_e, keep: string) => { for (const f of readdirSync(logoDir())) if (f !== keep) rmSync(join(logoDir(), f), { force: true }) })

// MARK: Are.na

const tokenFile = () => join(dir(), 'arena-token.bin')
function arenaToken(): string | null {
  try {
    if (!existsSync(tokenFile())) return null
    const raw = readFileSync(tokenFile())
    return safeStorage.isEncryptionAvailable() ? safeStorage.decryptString(raw) : null
  } catch { return null }
}
async function arenaFetch(path: string, query: Record<string, string> = {}, token = arenaToken()) {
  const url = new URL(`https://api.are.na/v3/${path}`)
  for (const [k, v] of Object.entries(query)) url.searchParams.set(k, v)
  const response = await net.fetch(url.toString(), { headers: token ? { Authorization: `Bearer ${token}` } : {} })
  if (response.status === 401 || response.status === 403) throw new Error(tr('Are.na refused access. Check your token in Settings.'))
  if (response.status === 404) throw new Error(tr('That channel wasn’t found, or it’s private.'))
  if (response.status === 429) throw new Error(tr('Are.na’s request limit was reached. Wait a minute and try again.'))
  if (!response.ok) throw new Error(tr('Are.na returned an error ({0}).', response.status))
  return response.json()
}
ipcMain.handle('arena:get', (_e, path: string, query?: Record<string, string>) => {
  if (!/^[a-z0-9/_-]+$/i.test(path)) throw new Error('Bad request.')
  return arenaFetch(path, query)
})
ipcMain.handle('arena:tokenState', async () => {
  const token = arenaToken()
  if (!token) return { connected: false }
  try { return { connected: true, user: await arenaFetch('me', {}, token) } } catch (e) { return { connected: false, problem: (e as Error).message } }
})
ipcMain.handle('arena:setToken', async (_e, token: string | null) => {
  if (!token) { rmSync(tokenFile(), { force: true }); return { connected: false } }
  const user = await arenaFetch('me', {}, token.trim())
  if (!safeStorage.isEncryptionAvailable()) throw new Error(tr('This computer can’t keep the token safely.'))
  writeFileSync(tokenFile(), safeStorage.encryptString(token.trim()))
  return { connected: true, user }
})

// MARK: Window

let mainWindow: BrowserWindow | null = null
const pendingFiles: string[] = []
const isProjectFile = (p: string) => p.toLowerCase().endsWith('.framesproject')
function deliverFiles() { while (mainWindow && pendingFiles.length) mainWindow.webContents.send('open-file', pendingFiles.shift()) }
// Links in the browse panel that ask for a new window open in the same view, as on the Mac.
app.on('web-contents-created', (_e, contents) => {
  if (contents.getType() !== 'webview') return
  contents.setWindowOpenHandler(({ url }) => {
    if (url.startsWith('https://')) void contents.loadURL(url).catch(() => undefined)
    return { action: 'deny' }
  })
  // Websites get no Windows scroll bars; webview-preload draws a thin one while scrolling, as on the Mac.
  contents.on('dom-ready', () => void contents.insertCSS('* { scrollbar-width: none !important }', { cssOrigin: 'user' }))
})
ipcMain.handle('webview:preload',() => pathToFileURL(join(__dirname, 'webview-preload.js')).toString())
ipcMain.handle('window:titleColors', (_e, symbol: string) => { if (process.platform === 'win32') mainWindow?.setTitleBarOverlay({ color: '#00000000', symbolColor: symbol, height: 44 }) })

// The page decides the language; the menus and dialogs follow it.
ipcMain.handle('language:set', (_e, code: string) => { setLanguage(code); buildMenu() })
ipcMain.handle('window:reload', () => mainWindow?.webContents.reload())
// Keeping the window above other apps, and how see-through it is: two separate settings.
ipcMain.handle('window:float', (_e, on: boolean) => mainWindow?.setAlwaysOnTop(!!on, 'floating'))
ipcMain.handle('window:opacity', (_e, value: number) => mainWindow?.setOpacity(Math.min(1, Math.max(0.2, Number(value) || 1))))
ipcMain.handle('app:version', () => app.getVersion())
/** Loads the app's page in a window; a hash picks another view of it, such as the picture preview. */
function loadPage(win: BrowserWindow, hash?: string) {
  if (process.env.FRAMES_RENDERER_URL) win.loadURL(process.env.FRAMES_RENDERER_URL + (hash ? `#${hash}` : ''))
  else win.loadFile(join(__dirname, '..', 'renderer', 'index.html'), hash ? { hash } : undefined)
}
setUpPeek({ main: () => mainWindow, assetsDir, plainName, load: loadPage, roundCorners })
ipcMain.handle('update:check', () => checkForUpdates(mainWindow, true))
/** The saved layouts, by name, for the Layout menu. */
let layouts: { id: string; name: string }[] = []
ipcMain.handle('menu:layouts', (_e, list: unknown) => {
  layouts = Array.isArray(list) ? list.filter(l => l && typeof l.id === 'string' && typeof l.name === 'string').map(({ id, name }) => ({ id, name })) : []
  buildMenu()
})
ipcMain.handle('menu:popup', () => { if (mainWindow) Menu.getApplicationMenu()?.popup({ window: mainWindow }) })
ipcMain.handle('theme:set', (_e, theme: string) => { if (theme === 'system' || theme === 'light' || theme === 'dark') nativeTheme.themeSource = theme; else if (theme === 'black') nativeTheme.themeSource = 'dark' })
ipcMain.handle('system:accent', () => {
  // Linux and older systems may have no accent colour to give.
  try { const hex = systemPreferences.getAccentColor().slice(0, 6).toUpperCase(); return /^[0-9A-F]{6}$/.test(hex) ? '#' + hex : '#0A84FF' } catch { return '#0A84FF' }
})

// Windows 11 rounds every window itself; Windows 10 is given the shape.
// shortcut: a shaped corner has no smoothing and loses the Windows 10 shadow, drop this once on Windows 11.
function roundCorners(win: BrowserWindow) {
  if (process.platform !== 'win32' || Number(release().split('.')[2]) >= 22000) return
  const shape = () => {
    const { width, height } = win.getBounds()
    // The shape is measured from the window's outer edge, which on Windows 10 is an unseen 8px resize border to the left.
    win.setShape(win.isMaximized() || win.isFullScreen() ? [] : roundedShape(width, height, 10).map(r => ({ ...r, x: r.x + 8 })))
  }
  for (const event of ['resize', 'maximize', 'unmaximize', 'enter-full-screen', 'leave-full-screen'] as const) win.on(event as 'resize', shape)
  shape()
}

/** Errors in the window go to errors.log beside the library, and a crashed or frozen window says so, with a way out. */
function watchForFailures(win: BrowserWindow) {
  const log = (line: string) => { try { appendFileSync(join(dir(), 'errors.log'), `${new Date().toISOString()} ${line}\n`) } catch { /* nowhere to write */ } }
  win.webContents.on('console-message', (e: { level?: string | number; message?: string }, level?: number, message?: string) => {
    const lvl = e.level ?? level, text = e.message ?? message ?? ''
    if (lvl === 'error' || lvl === 3) log(text)
  })
  win.webContents.on('render-process-gone', (_e, details) => {
    log(`window gone: ${details.reason} (${details.exitCode})`)
    if (details.reason === 'clean-exit') return
    void dialog.showMessageBox(win, { type: 'error', message: tr('Frames stopped drawing its window.'), detail: `${details.reason} (${details.exitCode})`, buttons: [tr('Try Again')] })
      .then(() => { if (!win.isDestroyed()) win.reload() })
  })
  win.on('unresponsive', () => log('window not responding'))
}

function createWindow() {
  const dark = nativeTheme.shouldUseDarkColors
  const win = new BrowserWindow({
    width: 1280, height: 820, minWidth: 900, minHeight: 560,
    backgroundColor: dark ? '#1c1c1c' : '#fafafa',
    title: 'Frames',
    show: !process.env.FRAMES_TEST_OUT,
    titleBarStyle: 'hidden',
    ...(process.platform === 'win32' ? { titleBarOverlay: { color: '#00000000', symbolColor: dark ? '#ffffff' : '#000000', height: 44 } } : { trafficLightPosition: { x: 16, y: 16 } }),
    icon: join(__dirname, '..', '..', 'build', 'icon.png'),
    webPreferences: { preload: join(__dirname, 'preload.js'), contextIsolation: true, nodeIntegration: false, sandbox: true, webviewTag: true },
  })
  mainWindow = win
  roundCorners(win)
  win.webContents.setWindowOpenHandler(({ url }) => { if (/^https?:\/\//.test(url)) shell.openExternal(url); return { action: 'deny' } })
  win.webContents.on('will-navigate', e => e.preventDefault())
  // Websites in the browse panel get no Node access, and only the preload that reports drags.
  win.webContents.on('will-attach-webview', (e, prefs, params) => {
    // YouTube videos on a board play in YouTube's own player, with nothing of Frames inside it.
    if (params.partition === 'persist:youtube' && /^https:\/\/www\.youtube-nocookie\.com\/embed\//.test(params.src)) {
      delete prefs.preload
      prefs.nodeIntegration = false; prefs.contextIsolation = true; prefs.sandbox = true; prefs.webSecurity = true
      prefs.autoplayPolicy = 'no-user-gesture-required'
      return
    }
    if (params.partition !== 'persist:browse') return e.preventDefault()
    prefs.preload = join(__dirname, 'webview-preload.js')
    prefs.nodeIntegration = false; prefs.contextIsolation = true; prefs.sandbox = true; prefs.webSecurity = true
  })
  win.on('enter-full-screen', () => win.webContents.send('fullscreen', true))
  win.on('leave-full-screen', () => win.webContents.send('fullscreen', false))
  win.on('closed', () => { mainWindow = null })
  watchForFailures(win)
  loadPage(win)
  win.webContents.once('did-finish-load', () => {
    deliverFiles()
    if (process.env.FRAMES_TEST_OUT) runTestSteps(win).then(() => app.quit())
    else checkAtStart(win)
  })
}

function buildMenu() {
  const send = (c: string) => mainWindow?.webContents.send('menu', c)
  const mac = process.platform === 'darwin'
  Menu.setApplicationMenu(Menu.buildFromTemplate([
    ...(mac ? [{ role: 'appMenu' as const }] : []),
    { label: tr('File'), submenu: [
      { label: tr('New Project'), accelerator: 'CmdOrCtrl+N', click: () => send('new-project') },
      { label: tr('New Section'), accelerator: 'CmdOrCtrl+T', click: () => send('new-section') },
      { label: tr('New Note'), accelerator: 'CmdOrCtrl+Alt+N', click: () => send('new-note') },
      { type: 'separator' },
      { label: tr('Export Section…'), accelerator: 'CmdOrCtrl+E', click: () => send('export') },
      { label: tr('Present Storyboard'), accelerator: 'CmdOrCtrl+Enter', click: () => send('present') },
      { type: 'separator' },
      { label: tr('Save Project as Template…'), click: () => send('save-template') },
      { label: tr('Manage Templates…'), click: () => send('templates') },
      { label: tr('Export Pitch Deck…'), click: () => send('deck') },
      { type: 'separator' },
      { label: tr('Back Up Project…'), click: () => send('back-up') },
      { label: tr('Open Project File…'), click: () => send('open-project') },
      { label: tr('Recover from Automatic Backups…'), click: () => send('recover') },
      { label: tr('Settings…'), accelerator: 'CmdOrCtrl+,', click: () => send('settings') },
      { type: 'separator' },
      mac ? { role: 'close' as const } : { role: 'quit' as const },
    ] },
    { label: tr('Edit'), submenu: [
      // The page handles Ctrl+Z itself, so these shortcuts are only shown, never taken over.
      { label: tr('Undo'), accelerator: 'CmdOrCtrl+Z', registerAccelerator: false, click: () => send('undo') },
      { label: tr('Redo'), accelerator: 'CmdOrCtrl+Shift+Z', registerAccelerator: false, click: () => send('redo') },
      { type: 'separator' },
      { role: 'cut' as const }, { role: 'copy' as const }, { role: 'paste' as const },
      // Copied text keeps its look when pasted; this leaves the look behind.
      { role: 'pasteAndMatchStyle' as const, label: tr('Paste without Formatting'), accelerator: 'CmdOrCtrl+Shift+V' },
      { role: 'selectAll' as const },
    ] },
    { label: tr('View'), submenu: [
      { label: tr('Find in All Projects…'), accelerator: 'CmdOrCtrl+F', click: () => send('find') },
      { label: tr('Show or Hide Research'), accelerator: 'CmdOrCtrl+Shift+A', click: () => send('browser') },
      { label: tr('Show or Hide Notes'), accelerator: 'CmdOrCtrl+Shift+N', click: () => send('notes') },
      { label: tr('Hide or Show Sidebar'), accelerator: 'CmdOrCtrl+Alt+S', click: () => send('sidebar') },
      { type: 'separator' },
      { label: tr('Keep Above Other Apps'), accelerator: 'CmdOrCtrl+Alt+P', click: () => send('float') },
      { type: 'separator' },
      { role: 'togglefullscreen' as const },
      { role: 'toggleDevTools' as const },
    ] },
    // The page takes Ctrl+1 to Ctrl+9 itself, so those shortcuts are only shown.
    { label: tr('Layout'), submenu: [
      ...basicLayouts.map((l, i) => ({ label: tr(l.name), accelerator: `CmdOrCtrl+${i + 1}`, registerAccelerator: false, click: () => send(`layout-basic:${i}`) })),
      { type: 'separator' as const },
      { label: tr('My Layouts'), enabled: false },
      ...(layouts.length ? layouts.map((l, i) => ({
        label: l.name.replace(/&/g, '&&'), click: () => send(`layout-saved:${l.id}`),
        ...(basicLayouts.length + i < 9 ? { accelerator: `CmdOrCtrl+${basicLayouts.length + i + 1}`, registerAccelerator: false } : {}),
      })) : [{ label: tr('None Saved Yet'), enabled: false }]),
      { type: 'separator' as const },
      { label: tr('Save Current Layout…'), click: () => send('layout-save') },
      ...(layouts.length ? [{ label: tr('Delete Layout'), submenu: layouts.map(l => ({ label: l.name.replace(/&/g, '&&'), click: () => send(`layout-delete:${l.id}`) })) }] : []),
    ] },
    { label: tr('Help'), submenu: [
      { label: tr('Keyboard Shortcuts'), accelerator: 'CmdOrCtrl+/', click: () => send('shortcuts') },
      { label: tr('Show Tour'), click: () => send('tour') },
      { label: tr('Check for Updates…'), click: () => void checkForUpdates(mainWindow, true) },
    ] },
  ]))
}

const single = app.requestSingleInstanceLock()
if (!single) app.quit()
else {
  app.on('second-instance', (_e, argv) => {
    for (const a of argv) if (isProjectFile(a) && existsSync(a)) pendingFiles.push(a)
    deliverFiles()
    if (mainWindow) { if (mainWindow.isMinimized()) mainWindow.restore(); mainWindow.focus() }
  })
  app.on('open-file', (e, path) => { e.preventDefault(); pendingFiles.push(path); deliverFiles() })
  app.whenReady().then(() => {
    protocol.handle('frames-asset', async request => {
      const url = new URL(request.url)
      const name = decodeURIComponent(url.pathname.replace(/^\//, ''))
      const base = url.hostname === 'background' ? backgroundDir() : url.hostname === 'logo' ? logoDir() : assetsDir()
      if (!plainName(name) || !existsSync(join(base, name)) || !statSync(join(base, name)).isFile()) return new Response('Not found', { status: 404 })
      // Pictures may be drawn onto a canvas for export, so they are served with permission to be read.
      const res = await net.fetch(pathToFileURL(join(base, name)).toString())
      const headers = new Headers(res.headers)
      headers.set('Access-Control-Allow-Origin', '*')
      return new Response(res.body, { status: res.status, headers })
    })
    // The pages shown in the browse panel get no special permissions.
    session.defaultSession.setPermissionRequestHandler((wc, permission, done) => done(permission === 'local-fonts' && wc === mainWindow?.webContents))
    for (const a of process.argv.slice(1)) if (isProjectFile(a) && existsSync(a)) pendingFiles.push(a)
    buildMenu()
    createWindow()
    app.on('activate', () => { if (!BrowserWindow.getAllWindows().length) createWindow() })
  })
  app.on('window-all-closed', () => app.quit())
}
