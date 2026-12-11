import { tr } from '../shared/i18n'
import { useEffect } from 'react'
import { getSettings, setSettings, useSettings } from './settings'
import { Icon } from './ui'

export const minimumOpacity = 0.2

/** Ctrl+Alt+P: keeps Frames above other apps, or stops. */
export const toggleFloating = () => setSettings({ floats: !getSettings().floats })

/** Applies the floating preference and the opacity to the window. */
export function useWindowFloat() {
  const { floats, opacity } = useSettings()
  useEffect(() => { void window.studio.setFloating(floats) }, [floats])
  // The opacity holds whether or not the window is pinned above other apps.
  useEffect(() => { void window.studio.setOpacity(Math.max(minimumOpacity, Math.min(1, opacity))) }, [opacity])
}

/** The pin and the opacity slider. They are separate: moving the slider never pins the window. */
export function WindowFloatControl({ sliderWidth = 56 }: { sliderWidth?: number }) {
  const { floats, opacity } = useSettings()
  return (
    // Dragging the slider must not move the window, even inside a title-bar strip.
    <div className="float-control no-drag">
      <button className={`pin ${floats ? 'sel' : ''}`} aria-pressed={floats} onClick={toggleFloating}
        title={floats ? tr('Stop keeping Frames above other apps (Ctrl+Alt+P)') : tr('Keep Frames above other apps (Ctrl+Alt+P)')}>
        <Icon name={floats ? 'pinFill' : 'pin'} size={12} />
      </button>
      <input type="range" min={minimumOpacity} max={1} step={0.01} value={opacity} style={{ width: sliderWidth }}
        title={tr('Window opacity')} aria-label={tr('Window opacity')} onChange={e => setSettings({ opacity: +e.target.value })} />
    </div>
  )
}
