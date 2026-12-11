import { app, dialog, BrowserWindow } from 'electron'
import { autoUpdater } from 'electron-updater'
import { tr } from '../shared/i18n'

let working = false

/** What changed, from a release's text: everything above the download table, as plain lines. */
export function whatsNew(notes: unknown): string {
  const raw = typeof notes === 'string' ? notes
    : Array.isArray(notes) ? notes.map(n => (n && typeof n === 'object' && 'note' in n ? String((n as { note: unknown }).note ?? '') : '')).join('\n') : ''
  const text = raw.replace(/\r\n/g, '\n')
    .split('Choose your download')[0]
    .replace(/<h\d[^>]*>.*?<\/h\d>/gis, '').replace(/<(ul|ol)[^>]*>|<\/(ul|ol)>/gi, '')
    .replace(/(?<=>)\s*\n\s*(?=<)/g, '').replace(/<\/(li|p)>/gi, '\n').replace(/<li>/gi, '• ').replace(/<[^>]+>/g, '')
    .replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, "'")
    .split('\n').map(l => l.trim()).filter(l => !l.startsWith('#'))
    .map(l => /^[-*] /.test(l) ? '• ' + l.slice(2) : l)
    .join('\n').replace(/\n{3,}/g, '\n\n').trim()
  return text.length > 1200 ? text.slice(0, 1200) + '…' : text
}

/**
 * Looks for a newer Frames on GitHub and, if you agree, installs it over this one and starts it again.
 * Only the program is replaced: projects and pictures live in their own folder and are not touched.
 * `manual` is a check you asked for, which also answers when there is nothing new or it didn't work.
 */
export async function checkForUpdates(win: BrowserWindow | null, manual: boolean) {
  if (working) return
  const say = (message: string, detail?: string) => (win ? dialog.showMessageBox(win, { type: 'info', message, detail }) : dialog.showMessageBox({ type: 'info', message, detail }))
  if (!app.isPackaged) { if (manual) await say(tr('Updates only work in the installed app.')); return }
  working = true
  const progress = (p: { percent: number }) => {
    win?.setProgressBar(p.percent / 100)
    win?.webContents.send('update-progress', Math.round(p.percent))
  }
  try {
    autoUpdater.autoDownload = false
    autoUpdater.autoInstallOnAppQuit = false
    autoUpdater.logger = null
    const found = await autoUpdater.checkForUpdates()
    // The Settings button shows a dot while a newer version waits.
    win?.webContents.send('update-available', found?.isUpdateAvailable ? found.updateInfo.version : null)
    if (!found?.isUpdateAvailable) { if (manual) await say(tr('Frames is up to date.'), tr('You have version {0}.', app.getVersion())); return }
    const notes = whatsNew(found.updateInfo.releaseNotes)
    const kept = tr('Your projects and files are kept.')
    const options = { type: 'info' as const, message: tr('Frames {0} is available', found.updateInfo.version), detail: notes ? `${tr('What’s new:')}\n${notes}\n\n${kept}` : kept, buttons: [tr('Install and Restart'), tr('Later')], defaultId: 0, cancelId: 1 }
    const answer = await (win ? dialog.showMessageBox(win, options) : dialog.showMessageBox(options))
    if (answer.response !== 0) return
    autoUpdater.on('download-progress', progress)
    await autoUpdater.downloadUpdate()
    // Save what is open before the window closes for the installer.
    await win?.webContents.executeJavaScript("window.dispatchEvent(new Event('blur'))").catch(() => undefined)
    await new Promise(r => setTimeout(r, 700))
    autoUpdater.quitAndInstall(true, true)
  } catch (e) {
    if (manual) dialog.showErrorBox(tr('The update could not be installed.'), (e as Error).message)
  } finally {
    autoUpdater.removeListener('download-progress', progress)
    win?.setProgressBar(-1)
    working = false
  }
}

/** A quiet check a little after start, unless it was switched off in Settings. */
export function checkAtStart(win: BrowserWindow) {
  setTimeout(async () => {
    const wanted = await win.webContents.executeJavaScript("JSON.parse(localStorage.getItem('frames.settings') || '{}').autoUpdate !== false").catch(() => false)
    if (wanted && !win.isDestroyed()) void checkForUpdates(win, false)
  }, 8000)
}
