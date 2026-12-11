import { Component, type ReactNode } from 'react'
import { tr } from '../shared/i18n'

/** Catches a part of the window that failed to draw, so the rest keeps working and the error can be read,
 *  instead of the whole window going blank. `onReset` offers a way out, such as showing another section. */
export class Boundary extends Component<{ children: ReactNode; resetLabel?: string; onReset?: () => void }, { error?: Error }> {
  state: { error?: Error } = {}
  static getDerivedStateFromError(error: Error) { return { error } }
  componentDidCatch(error: Error) { console.error('Frames: a view failed to draw', error) }
  render() {
    const { error } = this.state
    if (!error) return this.props.children
    const text = `${error.message}\n${(error.stack ?? '').split('\n').slice(1, 6).join('\n')}`
    return (
      <div className="crash">
        <p><b>{tr('This part of Frames could not be shown.')}</b></p>
        <p className="caption">{tr('Your work is saved. Send this message to whoever helps you with Frames:')}</p>
        <pre>{text}</pre>
        <div className="crash-buttons">
          <button className="btn" onClick={() => void navigator.clipboard.writeText(text)}>{tr('Copy')}</button>
          {this.props.onReset && <button className="btn primary" onClick={() => { this.props.onReset?.(); this.setState({ error: undefined }) }}>{this.props.resetLabel}</button>}
          <button className="btn" onClick={() => location.reload()}>{tr('Try Again')}</button>
        </div>
      </div>
    )
  }
}
