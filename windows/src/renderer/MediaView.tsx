import { tr } from '../shared/i18n'
import { CSSProperties, useEffect, useRef, useState } from 'react'
import { AssetRef, isVideo } from '../shared/model'
import { embedReferrer, embedURL, startSeconds, youTubeID } from '../shared/youtube'
import { assetUrl } from './media'
import { useApp, warn } from './store'
import { Icon } from './ui'
import type { WebviewElement } from './webview.d'

const length = (s: number) => `${Math.floor(Math.round(s) / 60)}:${String(Math.round(s) % 60).padStart(2, '0')}`
const speeds = [1, 2, 0.5]

/** A picture, a video that plays in place, or a YouTube video shown by its thumbnail until it plays.
 *  `w` and `h` are its size on screen; `scale` undoes a zoomed parent. */
export function MediaView({ asset, w, h, style, scale = 1 }: { asset: AssetRef; w: number; h: number; style?: CSSProperties; scale?: number }) {
  const youTube = useApp(s => { const v = s.lib.info?.[asset.fileName]?.video; return v ? youTubeID(v) && v : undefined })
  const media: CSSProperties = { objectFit: 'cover', ...style }
  if (isVideo(asset)) return <VideoTile key={asset.fileName} asset={asset} w={w} h={h} scale={scale} media={media} badge={length(asset.duration ?? 0)} />
  if (youTube) return <VideoTile key={asset.fileName + youTube} asset={asset} w={w} h={h} scale={scale} media={media} badge="YouTube" youTube={youTube} />
  // GIFs are pixel art more often than not: enlarged without smoothing.
  const pixels: CSSProperties = /\.gif$/i.test(asset.fileName) ? { imageRendering: 'pixelated' } : {}
  return <div className="media"><img src={assetUrl(asset.fileName)} style={{ ...media, ...pixels }} draggable={false} alt="" /></div>
}

/** What a tile asks of whatever plays its video. */
interface Player { play(speed: number): void; pause(): void; setSpeed(speed: number): void; seek(fraction: number): void; muted(on: boolean): void }

function VideoTile({ asset, w, h, scale, media, badge, youTube }: {
  asset: AssetRef; w: number; h: number; scale: number; media: CSSProperties; badge: string; youTube?: string
}) {
  const video = useRef<HTMLVideoElement>(null)
  const web = useRef<WebviewElement>(null)
  const [started, setStarted] = useState(false)
  const [playing, setPlaying] = useState(false)
  const [muted, setMuted] = useState(false)
  const [loops, setLoops] = useState(true)
  const [speed, setSpeed] = useState(1)
  const [progress, setProgress] = useState(0)
  const [hovering, setHovering] = useState(false)
  const want = useRef({ playing: false, speed: 1, muted: false, loops: true })
  want.current = { playing, speed, muted, loops }
  const duration = useRef(0)
  const ready = useRef(false)

  // A YouTube video plays in YouTube's own embedded player, with these controls in place of YouTube's.
  const run = (script: string) => {
    const el = web.current
    if (!el || !ready.current) return
    void el.executeJavaScript(`(() => { const v = document.querySelector('video'); if (v) { ${script} } })()`, true).catch(() => undefined)
  }
  useEffect(() => {
    const el = web.current
    if (!youTube || !started || !el) return
    let failed = false, ended = false
    const onReady = () => {
      void el.insertCSS('.ytp-chrome-top, .ytp-chrome-bottom, .ytp-gradient-top, .ytp-gradient-bottom, .ytp-pause-overlay, .ytp-large-play-button, .ytp-watermark, '
        + '.ytp-ce-element, .ytp-endscreen-content, .ytp-spinner { display: none !important; } html, body { background: transparent !important; }').catch(() => undefined)
    }
    el.addEventListener('dom-ready', onReady)
    const timer = window.setInterval(async () => {
      try {
        const s = await el.executeJavaScript(`(() => { const v = document.querySelector('video');
          return { error: !!document.querySelector('.ytp-error'), has: !!v, time: v ? v.currentTime : 0, duration: v ? v.duration || 0 : 0, ended: v ? v.ended : false } })()`) as
          { error: boolean; has: boolean; time: number; duration: number; ended: boolean }
        if (s.error && !failed) {
          failed = true
          setPlaying(false); setStarted(false)
          warn(tr('This video can’t be played here. Open it on YouTube from Details & Tags.'))
          return
        }
        if (s.has && !ready.current) {
          ready.current = true
          const wanted = want.current
          el.setAudioMuted(wanted.muted)
          run(wanted.playing ? `v.playbackRate = ${wanted.speed}; v.play()` : 'v.pause()')
        }
        if (s.duration > 0 && Number.isFinite(s.duration)) { duration.current = s.duration; setProgress(Math.min(Math.max(s.time / s.duration, 0), 1)) }
        if (s.ended && !ended) {
          ended = true
          if (want.current.loops) { run('v.currentTime = 0; v.play()'); ended = false } else { setPlaying(false); setProgress(0) }
        } else if (!s.ended) ended = false
      } catch { /* the page is still loading */ }
    }, 200)
    return () => { window.clearInterval(timer); el.removeEventListener('dom-ready', onReady); ready.current = false }
  }, [youTube, started])

  const player: Player = youTube ? {
    play: s => run(`v.playbackRate = ${s}; v.play()`),
    pause: () => run('v.pause()'),
    setSpeed: s => run(`v.playbackRate = ${s}`),
    seek: f => { if (duration.current > 0) { run(`v.currentTime = ${f * duration.current}`); setProgress(f) } },
    muted: on => { try { web.current?.setAudioMuted(on) } catch { /* not attached yet */ } },
  } : {
    play: s => { const v = video.current; if (v) { v.playbackRate = s; void v.play().catch(() => undefined) } },
    pause: () => video.current?.pause(),
    setSpeed: s => { if (video.current) video.current.playbackRate = s },
    seek: f => { const v = video.current; if (v && v.duration) { v.currentTime = f * v.duration; setProgress(f) } },
    muted: on => { if (video.current) video.current.muted = on },
  }

  const toggle = () => {
    setStarted(true)
    const next = !playing
    setPlaying(next)
    if (next) player.play(speed); else player.pause()
  }
  const room = w >= 150 && h >= 130
  const controls = hovering && started && room
  const still: CSSProperties = { transform: `scale(${1 / scale})` }
  // Presses on a control must not start moving or selecting what holds the video.
  const hush = { onPointerDown: (e: React.PointerEvent) => e.stopPropagation(), onDoubleClick: (e: React.MouseEvent) => e.stopPropagation() }
  const sound = <button className="round small" title={muted ? tr('Unmute') : tr('Mute')} aria-label={muted ? tr('Unmute') : tr('Mute')} {...hush}
    onClick={() => { setMuted(!muted); player.muted(!muted) }}><Icon name={muted ? 'speakerOff' : 'speaker'} size={11} /></button>

  return (
    <div className="media video-tile" onPointerEnter={() => setHovering(true)} onPointerLeave={() => setHovering(false)}>
      {youTube ? <>
        <img src={assetUrl(asset.fileName)} style={media} draggable={false} alt="" />
        {started && <webview ref={web as React.RefObject<HTMLElement>} className="youtube-player" partition="persist:youtube" httpreferrer={embedReferrer}
          src={embedURL(youTubeID(youTube)!, startSeconds(youTube))} />}
      </> : <video ref={video} src={assetUrl(asset.fileName)} muted={muted} loop={loops} playsInline preload="metadata" style={media}
        onPlay={() => { setStarted(true); setPlaying(true) }} onPause={() => setPlaying(false)}
        onTimeUpdate={e => { const v = e.currentTarget; if (v.duration) setProgress(v.currentTime / v.duration) }} />}
      {(!playing || hovering) && Math.min(w, h) >= 56 && <button className={`round play ${playing ? 'over-playing' : ''}`} style={still} aria-label={playing ? tr('Pause') : tr('Play')} title={playing ? tr('Pause') : tr('Play')} {...hush}
        onClick={toggle}><Icon name={playing ? 'pause' : 'play'} size={15} /></button>}
      {w >= 110 && h >= 90 && !controls && <span className="length" style={{ ...still, transformOrigin: 'bottom left' }}>{badge}</span>}
      {controls && <div className="video-controls" style={{ ...still, transformOrigin: 'bottom center', width: w }} {...hush}>
        <div className="row">
          <button className="pill" title={tr('Speed: 1×, 2× or 0.5×')} onClick={() => {
            const next = speeds[(speeds.indexOf(speed) + 1) % speeds.length]
            setSpeed(next); player.setSpeed(next)
          }}>{speed === 1 ? '1×' : speed === 2 ? '2×' : '0.5×'}</button>
          <button className={`round small ${loops ? '' : 'dim'}`} title={loops ? tr('Looping: on') : tr('Looping: off')} aria-label={loops ? tr('Looping: on') : tr('Looping: off')}
            onClick={() => setLoops(!loops)}><Icon name="repeat" size={11} /></button>
          <span className="push" />
          {sound}
        </div>
        <div className="scrubber" title={tr('Drag to move through the video')} onPointerDown={e => {
          const bar = e.currentTarget, move = (x: number) => { const r = bar.getBoundingClientRect(); player.seek(Math.min(Math.max((x - r.left) / Math.max(r.width, 1), 0), 1)) }
          move(e.clientX)
          bar.setPointerCapture(e.pointerId)
          bar.onpointermove = m => move(m.clientX)
          bar.onpointerup = () => { bar.onpointermove = null; bar.onpointerup = null }
        }}><i style={{ width: `${Math.max(progress * 100, 1)}%` }} /></div>
      </div>}
      {playing && hovering && !room && w >= 110 && <span className="corner-sound" style={{ ...still, transformOrigin: 'bottom right' }}>{sound}</span>}
    </div>
  )
}
