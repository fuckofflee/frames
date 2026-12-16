import { BrowserWindow, ipcMain, nativeTheme, screen, shell } from 'electron'
import { existsSync } from 'node:fs'
import { join } from 'node:path'

/** A picture or video shown in the preview window. */
export interface PeekItem { fileName: string; title: string; video: boolean; width: number; height: number }

/** Room taken by the preview window's bar, above the picture. */
const BAR = 44

/**
 * Quick Look, as on the Mac: Space shows the selected pictures in a window of their own, sized to the picture,
 * above Frames. The window follows the selection on the board while it is open, and Space again closes it.
 */
export function setUpPeek(o: {
  main: () => BrowserWindow | null
  assetsDir: () => string
  plainName: (n: string) => boolean
  load: (win: BrowserWindow, hash: string) => void
  roundCorners: (win: BrowserWindow) => void
}) {
  let win: BrowserWindow | null = null
  let items: PeekItem[] = []
  let index = 0
  let loaded = false
  /** Whether the person has resized the window themselves: then a new picture no longer resizes it. */
  let sizedByHand = false
  let sizing = false

  const clean = (list: unknown): PeekItem[] => (Array.isArray(list) ? list : []).filter((i): i is PeekItem =>
    !!i && typeof i.fileName === 'string' && o.plainName(i.fileName)).map(i => ({
    fileName: i.fileName, title: String(i.title ?? ''), video: !!i.video, width: Math.max(1, Number(i.width) || 1), height: Math.max(1, Number(i.height) || 1),
  }))

  /** The picture at its own size, made smaller to fit three quarters of the screen. */
  const sizeFor = (item: PeekItem) => {
    const main = o.main()
    const area = (main ? screen.getDisplayMatching(main.getBounds()) : screen.getPrimaryDisplay()).workArea
    const scale = Math.min(1, area.width * 0.72 / item.width, (area.height * 0.78 - BAR) / item.height)
    return { width: Math.max(380, Math.round(item.width * scale)), height: Math.max(260, Math.round(item.height * scale) + BAR) }
  }

  const fit = (centred: boolean) => {
    if (!win || sizedByHand || win.isFullScreen() || win.isMaximized() || !items[index]) return
    const { width, height } = sizeFor(items[index])
    const b = win.getBounds()
    const main = o.main()
    const around = centred && main ? main.getBounds() : b
    const area = screen.getDisplayMatching(around).workArea
    const x = Math.round(around.x + around.width / 2 - width / 2), y = Math.round(around.y + around.height / 2 - height / 2)
    sizing = true
    win.setBounds({
      x: Math.min(Math.max(x, area.x), area.x + area.width - width), y: Math.min(Math.max(y, area.y), area.y + area.height - height), width, height,
    }, process.platform === 'darwin')
    setTimeout(() => { sizing = false }, 300)
  }

  const send = () => { if (win && loaded) win.webContents.send('peek:items', items, index) }

  const open = (list: PeekItem[], at: number) => {
    items = list
    index = Math.min(Math.max(Math.round(at) || 0, 0), list.length - 1)
    if (win) { send(); fit(false); win.focus(); return }
    const main = o.main()
    const dark = nativeTheme.shouldUseDarkColors
    const { width, height } = sizeFor(items[index])
    sizedByHand = false
    loaded = false
    win = new BrowserWindow({
      width, height, minWidth: 320, minHeight: 220, show: false, parent: main ?? undefined,
      title: items[index].title, backgroundColor: dark ? '#1c1c1c' : '#fafafa',
      fullscreenable: true, minimizable: false,
      titleBarStyle: 'hidden',
      ...(process.platform === 'win32' ? { titleBarOverlay: { color: '#00000000', symbolColor: dark ? '#ffffff' : '#000000', height: BAR } } : { trafficLightPosition: { x: 14, y: 15 } }),
      webPreferences: { preload: join(__dirname, 'preload.js'), contextIsolation: true, nodeIntegration: false, sandbox: true },
    })
    const w = win
    o.roundCorners(w)
    fit(true)
    w.webContents.setWindowOpenHandler(() => ({ action: 'deny' }))
    w.webContents.on('will-navigate', e => e.preventDefault())
    w.on('resize', () => { if (!sizing && !w.isFullScreen() && !w.isMaximized()) sizedByHand = true })
    w.on('page-title-updated', e => e.preventDefault())
    w.on('enter-full-screen', () => w.webContents.send('fullscreen', true))
    w.on('leave-full-screen', () => w.webContents.send('fullscreen', false))
    w.on('closed', () => {
      if (win === w) win = null
      const m = o.main()
      if (m && !m.isDestroyed()) { m.webContents.send('peek:open', false); if (m.isVisible()) m.focus() }
    })
    w.webContents.once('did-finish-load', () => {
      loaded = true
      send()
      if (!process.env.FRAMES_TEST_OUT) w.show()
      main?.webContents.send('peek:open', true)
    })
    o.load(w, 'peek')
  }

  ipcMain.handle('peek:toggle', (_e, list: unknown, at: number) => {
    if (win) { win.close(); return true }
    const clean_ = clean(list)
    if (!clean_.length) return false
    open(clean_, at)
    return true
  })
  ipcMain.handle('peek:show', (_e, list: unknown, at: number) => {
    const clean_ = clean(list)
    if (clean_.length) open(clean_, at)
    return clean_.length > 0
  })
  /** The selection changed on the board: an open preview shows it, unless it holds no pictures. */
  ipcMain.handle('peek:follow', (_e, list: unknown) => {
    const clean_ = clean(list)
    if (!win || !clean_.length || clean_.map(i => i.fileName).join('/') === items.map(i => i.fileName).join('/')) return
    items = clean_
    index = 0
    send()
    fit(false)
  })
  /** The preview window asks once it is drawn, since the items sent as it loads may come before it listens. */
  ipcMain.handle('peek:get', () => ({ items, index }))
  ipcMain.handle('peek:close', () => { win?.close() })
  ipcMain.handle('peek:isOpen', () => !!win)
  /** The preview moved to another picture: the window takes its shape and name. */
  ipcMain.handle('peek:current', (_e, at: number) => {
    if (!win || !items[at]) return
    index = at
    win.setTitle(items[at].title)
    fit(false)
  })
  ipcMain.handle('peek:fullScreen', () => { if (win) win.setFullScreen(!win.isFullScreen()) })
  /** Open with the app Windows uses for this kind of file, as Quick Look's "Open with" button does. */
  ipcMain.handle('peek:openFile', async (_e, name: string) => {
    if (!o.plainName(name) || !existsSync(join(o.assetsDir(), name))) return false
    const error = await shell.openPath(join(o.assetsDir(), name))
    return !error
  })
  ipcMain.handle('peek:reveal', (_e, name: string) => {
    if (o.plainName(name) && existsSync(join(o.assetsDir(), name))) shell.showItemInFolder(join(o.assetsDir(), name))
  })

  return { window: () => win }
}
