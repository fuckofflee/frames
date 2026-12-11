import { tr } from '../shared/i18n'
import { AssetRef, infoFor, isVideo } from '../shared/model'
import { announce, getState, warn } from './store'
import { assetUrl, extOf } from './media'
import type { MenuItem } from './ui'

/** A file name for a copy saved outside Frames: the picture's title if it has one. */
function copyName(asset: AssetRef) {
  const title = (infoFor(getState().lib, asset).title ?? '').replace(/[\\/:*?"<>|\n\r\t]+/g, ' ').trim().slice(0, 80)
  return `${title || (isVideo(asset) ? tr('Video') : tr('Picture'))}.${extOf(asset.fileName)}`
}

/** Puts a picture on the clipboard, as a PNG other apps can paste. */
async function copyImage(asset: AssetRef) {
  try {
    const blob = await (await fetch(assetUrl(asset.fileName))).blob()
    let png = blob
    if (blob.type !== 'image/png') {
      const bitmap = await createImageBitmap(blob)
      const canvas = new OffscreenCanvas(bitmap.width, bitmap.height)
      canvas.getContext('2d')!.drawImage(bitmap, 0, 0)
      png = await canvas.convertToBlob({ type: 'image/png' })
    }
    await window.studio.copyImage(await png.arrayBuffer())
    announce(tr('Picture copied'))
  } catch { warn(tr('A picture could not be read.')) }
}

/** Saves the stored file itself, at its full size, wherever the user chooses. */
async function saveCopy(asset: AssetRef) {
  try {
    const bytes = await (await fetch(assetUrl(asset.fileName))).arrayBuffer()
    const ext = extOf(asset.fileName)
    await window.studio.saveFile(copyName(asset), bytes, [{ name: ext.toUpperCase(), extensions: [ext] }])
  } catch { warn(tr('A picture could not be read.')) }
}

/** Copy, save and source items for a picture or video on a board. */
export function assetItems(asset: AssetRef): MenuItem[] {
  const source = infoFor(getState().lib, asset).source ?? ''
  return [
    ...(!isVideo(asset) ? [{ label: tr('Copy Image'), onClick: () => void copyImage(asset) }] : []),
    { label: tr('Save a Copy…'), onClick: () => void saveCopy(asset) },
    ...(/^https?:\/\//.test(source) ? [{ label: tr('Open Source Page'), onClick: () => void window.studio.openExternal(source) }] : []),
  ]
}
