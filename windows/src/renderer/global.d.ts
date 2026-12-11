import type { Library, Project, AssetInfo } from '../shared/model'

export interface FontFace2 { path: string; family: string; style: string; postScript: string }
export interface FramesApi {
  platform: string
  popupMenu(): Promise<void>
  setTheme(theme: 'system' | 'light' | 'dark' | 'black'): Promise<void>
  systemAccent(): Promise<string>
  loadLibrary(): Promise<{ library: Library | null; warning?: string }>
  saveLibrary(lib: Library): Promise<void>
  snapshots(): Promise<{ date: string; library: Library }[]>
  storeFile(path: string): Promise<{ fileName: string; original: string }>
  storeBytes(bytes: ArrayBuffer, ext: string): Promise<{ fileName: string }>
  fetchMedia(urls: string[], arenaToken?: boolean, ticket?: string): Promise<{ fileName: string; url: string; mime: string; size: number }>
  onMediaProgress(handler: (ticket: string, got: number, total: number) => void): void
  pathForFile(file: File): string
  chooseFiles(kind: 'media' | 'image' | 'audio' | 'font' | 'project'): Promise<string[]>
  chooseFolder(): Promise<string | null>
  saveFile(name: string, bytes: ArrayBuffer, filters?: { name: string; extensions: string[] }[]): Promise<string | null>
  savePdfFromHtml(name: string, html: string, landscape: boolean): Promise<string | null>
  scanFonts(folder: string): Promise<FontFace2[]>
  fontFaces(paths: string[]): Promise<FontFace2[]>
  readFont(path: string): Promise<ArrayBuffer>
  backUpProject(project: Project, info: Record<string, AssetInfo> | undefined, name: string): Promise<string | null>
  readProjectFile(path?: string): Promise<{ project: Project; info: Record<string, AssetInfo> } | null>
  chooseBackground(): Promise<string | null>
  clearBackground(): Promise<void>
  arena(path: string, query?: Record<string, string>): Promise<any>
  arenaToken(): Promise<{ connected: boolean; user?: { name: string }; problem?: string }>
  setArenaToken(token: string | null): Promise<{ connected: boolean; user?: { name: string } }>
  videoSavePath(name: string): Promise<string | null>
  makeVideo(target: string, frames: { jpeg: ArrayBuffer; seconds: number }[], soundtrack: string | null, width: number, height: number): Promise<string>
  revealInFolder(path: string): Promise<void>
  copyImage(png: ArrayBuffer): Promise<void>
  openExternal(url: string): Promise<void>
  webviewPreload(): Promise<string>
  onOpenFile(handler: (path: string) => void): void
  onMenu(handler: (command: string) => void): void
  setLanguage(code: string): Promise<void>
  reload(): Promise<void>
  setFloating(on: boolean): Promise<void>
  setOpacity(value: number): Promise<void>
  appVersion(): Promise<string>
  checkForUpdates(): Promise<void>
  onUpdateAvailable(handler: (version: string | null) => void): void
  onUpdateProgress(handler: (percent: number) => void): void
  onFullScreen(handler: (on: boolean) => void): void
  setTitleBarColors(symbol: string): Promise<void>
}
declare global { interface Window { studio: FramesApi; EyeDropper?: new () => { open(): Promise<{ sRGBHex: string }> }; queryLocalFonts?: () => Promise<{ family: string; style: string; postscriptName: string }[]> } }
