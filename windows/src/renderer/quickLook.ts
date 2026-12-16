import { tr } from '../shared/i18n'
import { AssetRef, infoFor, isVideo, Library } from '../shared/model'
import type { PeekItem } from './global.d'

/** Quick Look, as on the Mac: pictures and videos shown in a window of their own, sized to the picture. */
export const canPeek = () => !!window.studio.peekToggle

export function peekItems(lib: Library, assets: AssetRef[]): PeekItem[] {
  return assets.map(a => {
    const title = (infoFor(lib, a).title ?? '').trim()
    return { fileName: a.fileName, title: title || (isVideo(a) ? tr('Video') : tr('Picture')), video: isVideo(a), width: a.pixelWidth, height: a.pixelHeight }
  })
}

/** Space: opens the preview on these, or closes it if it is open. Answers whether it did either. */
export const togglePeek = (lib: Library, assets: AssetRef[], index = 0) => window.studio.peekToggle?.(peekItems(lib, assets), index) ?? Promise.resolve(false)
export const showPeek = (lib: Library, assets: AssetRef[], index = 0) => void window.studio.peekShow?.(peekItems(lib, assets), index)
/** While the preview is open, it shows what is selected on the board. */
export const followPeek = (lib: Library, assets: AssetRef[]) => { if (assets.length) void window.studio.peekFollow?.(peekItems(lib, assets)) }
