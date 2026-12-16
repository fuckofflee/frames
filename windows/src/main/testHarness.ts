import { BrowserWindow, webContents } from 'electron'
import { readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

/** Development only: runs the steps in the file named by FRAMES_TEST_STEPS and saves screenshots. */
export async function runTestSteps(win: BrowserWindow) {
  const out = process.env.FRAMES_TEST_OUT!
  const steps: { wait?: number; eval?: string; shot?: string; width?: number; height?: number; click?: [number, number] | string; key?: string; modifiers?: string[]; chars?: string; drag?: string; button?: 'left' | 'right'; guestKeys?: string[]; peek?: boolean }[] =
    process.env.FRAMES_TEST_STEPS ? JSON.parse(readFileSync(process.env.FRAMES_TEST_STEPS, 'utf8')) : [{ wait: 1500, shot: 'start' }]
  win.setSize(1280, 820)
  const main = win
  for (const s of steps) {
    // `peek`: the step acts on the picture preview window instead.
    win = (s.peek && BrowserWindow.getAllWindows().find(w => w.webContents.getURL().endsWith('#peek'))) || main
    if (s.width && s.height) win.setSize(s.width, s.height)
    if (s.wait) await new Promise(r => setTimeout(r, s.wait))
    if (s.eval) {
      try { console.log('TEST', JSON.stringify(await win.webContents.executeJavaScript(s.eval))) } catch (e) { console.log('TEST error', (e as Error).message) }
    }
    // A real press and a real key (with `modifiers` held for either), sent to the window the way a mouse and keyboard would.
    if (s.click) {
      // Either a point, or a script that answers with one.
      const [x, y] = typeof s.click === 'string' ? await win.webContents.executeJavaScript(s.click) as [number, number] : s.click
      win.webContents.sendInputEvent({ type: 'mouseMove', x: Math.round(x), y: Math.round(y) })
      await new Promise(r => setTimeout(r, 150))
      for (const type of ['mouseDown', 'mouseUp'] as const) win.webContents.sendInputEvent({ type, x: Math.round(x), y: Math.round(y), button: s.button ?? 'left', clickCount: 1, modifiers: s.modifiers as Electron.MouseInputEvent['modifiers'] })
    }
    // A press, a move in steps, and a release: the script answers with [fromX, fromY, toX, toY].
    if (s.drag) {
      const [x1, y1, x2, y2] = (await win.webContents.executeJavaScript(s.drag) as number[]).map(Math.round)
      win.webContents.sendInputEvent({ type: 'mouseMove', x: x1, y: y1 })
      // `modifiers` are held for the whole drag, as Shift or Alt would be.
      const modifiers = s.modifiers as Electron.MouseInputEvent['modifiers']
      win.webContents.sendInputEvent({ type: 'mouseDown', x: x1, y: y1, button: 'left', clickCount: 1, modifiers })
      for (let i = 1; i <= 12; i++) {
        await new Promise(r => setTimeout(r, 30))
        win.webContents.sendInputEvent({ type: 'mouseMove', x: Math.round(x1 + (x2 - x1) * i / 12), y: Math.round(y1 + (y2 - y1) * i / 12), button: 'left', modifiers } as Electron.MouseInputEvent)
      }
      if (s.shot) writeFileSync(join(out, `${s.shot}-held.png`), (await win.webContents.capturePage()).toPNG())
      win.webContents.sendInputEvent({ type: 'mouseUp', x: x2, y: y2, button: 'left', clickCount: 1, modifiers })
    }
    if (s.key) for (const type of ['keyDown', 'keyUp'] as const) win.webContents.sendInputEvent({ type, keyCode: s.key, modifiers: s.modifiers as Electron.KeyboardInputEvent['modifiers'] })
    // Text typed a character at a time, as a keyboard would.
    if (s.chars) for (const c of s.chars) { win.webContents.sendInputEvent({ type: 'char', keyCode: c }); await new Promise(r => setTimeout(r, 15)) }
    // Keys typed while a website has the keyboard: they go to the website, not to the app window.
    if (s.guestKeys) {
      const guest = webContents.getAllWebContents().find(w => w.getType() === 'webview')
      for (const k of s.guestKeys) {
        if (k.length === 1) guest?.sendInputEvent({ type: 'char', keyCode: k })
        else for (const type of ['keyDown', 'keyUp'] as const) guest?.sendInputEvent({ type, keyCode: k })
      }
    }
    if (s.shot) writeFileSync(join(out, `${s.shot}.png`), (await win.webContents.capturePage()).toPNG())
  }
}
