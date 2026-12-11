import { tr } from '../shared/i18n'
import { useEffect, useRef, useState } from 'react'
import { videoTitle } from '../shared/youtube'
import { ArenaBlock, arenaBlockID, arenaCredit, arenaMedia, arenaSlug, isPinPage, websiteFrom, sameAddress } from '../shared/web'
import { AssetRef, Point, Project, setInfo, boardInsert, moodboardOf, storyboardOf, uuid } from '../shared/model'
import { openSpot, placement, rect } from '../shared/board'
import { announce, edit, getState, setActivity, useProject, warn } from './store'
import { Anchor, Icon, IconButton, Popover, anchorOf, setUI, useContextMenu, useUI } from './ui'
import { setSettings, toggleFavourite, useFavourites, useSettings } from './settings'
import { Imported, WebPick, importFiles, importWeb, rememberWebDrag, resolveArena, webPickFrom, youTubePick } from './media'
import { finishPending, startPending } from './pending'
import { youTubeID } from '../shared/youtube'
import { measureText } from './fonts'
import type { WebviewElement } from './webview.d'
import { addTarget, useAreas } from './areaState'

const builtIn: Record<string, { name: string; url: string }> = {
  arena: { name: 'Are.na', url: 'https://www.are.na' },
  pinterest: { name: 'Pinterest', url: 'https://www.pinterest.com' },
  gifcities: { name: 'GifCities', url: 'https://gifcities.org' },
}
const web = { name: tr('Web'), url: 'https://duckduckgo.com/?ia=images&iax=images' }
/** Where each site was left, so closing the panel or switching sites doesn't lose your place. */
const leftAt = new Map<string, string>()

const message = (e: unknown) => (e as Error).message.replace(/^Error invoking remote method '[^']+': (Error: )?/, '')

/** The section that is open now, which may not be the one open when a download began. */
function target(projectID: string, sectionID: string) {
  return getState().lib.projects.find(p => p.id === projectID)?.sections.find(s => s.id === sectionID)
}
function openTarget(): { project: string; section: string } | undefined {
  const lib = getState().lib
  const p = lib.projects.find(x => x.id === lib.selectedProjectID)
  return p && { project: p.id, section: addTarget(p).id }
}

/** Imports one pick into a section. On a moodboard a frame shows at once where it will go, with
 *  the download and what follows, until it arrives. `size` is its expected size in pixels. */
async function importShown(pick: WebPick, to: { project: string; section: string }, size?: [number, number]) {
  const s = target(to.project, to.section), m = s && moodboardOf(s)
  if (!m) return place(await importWeb([pick]), to)
  const at = openSpot(m)
  const shape: AssetRef = { fileName: '', pixelWidth: size?.[0] || 4, pixelHeight: size?.[1] || 3 }
  const id = startPending(to.section, placement([shape], at)[0])
  try {
    const list = await importWeb([pick], id)
    // Long enough to read the size it was stored at.
    if (list.length) await new Promise(r => setTimeout(r, 700))
    place(list, to, at)
  } finally { finishPending(id) }
}

/** Appends imported files to a section, in whichever way suits its type. */
function place(list: Imported[], to: { project: string; section: string }, at?: Point) {
  if (!list.length) return
  const assets = list.map(i => i.asset)
  const name = target(to.project, to.section)?.name
  edit(l => {
    const s = l.projects.find(p => p.id === to.project)?.sections.find(x => x.id === to.section)
    if (!s) return
    const m = moodboardOf(s), b = storyboardOf(s)
    if (b) boardInsert(b, assets)
    if (m) {
      const frames = placement(assets, at ?? openSpot(m))
      assets.forEach((asset, k) => m.items.push({ id: uuid(), content: { image: { _0: asset } }, frame: frames[k], note: '' }))
    }
  })
  if (name) announce(tr('Added to {0}', name))
}

async function addBlock(block: ArenaBlock) {
  const to = openTarget(), media = arenaMedia(block)
  if (!to || !media) return
  if (media.kind === 'text') {
    edit(l => {
      const s = l.projects.find(p => p.id === to.project)?.sections.find(x => x.id === to.section)
      const m = s && moodboardOf(s)
      if (!m) return
      const width = 300, height = measureText(media.text, 13, width), at = openSpot(m)
      m.items.push({ id: uuid(), content: { text: { _0: media.text, _1: 'small' } }, frame: rect(at[0] - width / 2, at[1] - height / 2, width, height), note: '' })
    })
  } else await importShown({ urls: [media.url], info: arenaCredit(block) }, to)
}

export function BrowsePanel({ areaMenu, areaButtons }: { areaMenu?: React.ReactNode; areaButtons?: React.ReactNode }) {
  const settings = useSettings()
  const favourites = useFavourites()
  const project = useProject()
  const [sites, setSites] = useState<Anchor>()
  // The site menu either shows another site in the current tab, or, from the +, opens one in a new tab.
  const [newTab, setNewTab] = useState(false)
  const [adding, setAdding] = useState<string>()
  const menu = useContextMenu()
  const resizing = false

  const all = [
    ...Object.entries(builtIn).map(([id, s]) => ({ id, ...s })),
    ...favourites.map(f => ({ id: f.url, name: f.name, url: f.url })),
  ]
  const exists = (id: string) => id === 'web' || all.some(s => s.id === id)
  const isWeb = settings.browseSite === 'web'
  const site = isWeb ? { id: 'web', ...web } : all.find(s => s.id === settings.browseSite) ?? all[0]
  const nameOf = (id: string) => id === 'web' ? web.name : all.find(s => s.id === id)?.name ?? id
  // Every open tab, the current one always among them, as on the Mac.
  const tabs: string[] = []
  for (const id of settings.browseTabs ?? []) if (exists(id) && !tabs.includes(id)) tabs.push(id)
  if (!tabs.includes(site.id)) tabs.unshift(site.id)

  const closeSites = () => { setSites(undefined); setAdding(undefined) }
  const choose = (id: string) => {
    const list = [...tabs]
    if (!list.includes(id)) {
      if (newTab) list.splice(list.indexOf(site.id) + 1, 0, id)
      else list[list.indexOf(site.id)] = id
    }
    setSettings({ browseSite: id, browseTabs: list })
    closeSites()
  }
  const closeTab = (id: string) => {
    const i = tabs.indexOf(id)
    if (i < 0) return
    const list = tabs.filter(t => t !== id)
    if (!list.length) list.push('arena')
    setSettings({ browseTabs: list, ...(id === site.id ? { browseSite: list[Math.min(i, list.length - 1)] } : {}) })
  }
  const openMenu = (e: React.MouseEvent, asNewTab: boolean) => {
    if (sites && newTab === asNewTab) return closeSites()
    setNewTab(asNewTab); setAdding(undefined); setSites(anchorOf(e))
  }
  const addSite = () => {
    const found = websiteFrom(adding ?? '')
    if (!found) return warn(tr('Type a website address, such as cosmos.so.'))
    const known = favourites.find(f => sameAddress(f.url, found.url))
    if (!known) toggleFavourite(found.url, found.name)
    choose(known?.url ?? found.url)
  }
  const row = (id: string, name: string, icon: string) => (
    <button key={id} className="site-row" onClick={() => choose(id)}>
      <Icon name={icon} size={11} /><span className="ellipsis">{name}</span>{!newTab && site.id === id && <span className="check"><Icon name="check" size={11} /></span>}
    </button>
  )

  return (
    <div className="browse">
      <div className="browse-card">
        <div className="area-head browse-head">
          {areaMenu}
          <div className="site-tabs no-drag">
            {tabs.map(id => id === site.id
              ? <button key={id} className="site-btn" title={tr('Choose a website. Starred sites are favourites; star any page you visit to keep it.')} onClick={e => openMenu(e, false)}
                  onContextMenu={e => { if (tabs.length > 1) menu.open(e, [{ label: tr('Close Tab'), onClick: () => closeTab(id) }]) }}>
                  <Icon name={isWeb ? 'globe' : 'starFill'} size={11} /><span className="ellipsis">{site.name}</span><Icon name="down" size={9} />
                </button>
              : <div key={id} className="site-tab" onAuxClick={e => { if (e.button === 1) closeTab(id) }}
                  onContextMenu={e => menu.open(e, [{ label: tr('Close Tab'), onClick: () => closeTab(id) }])}>
                  <button className="ellipsis" onClick={() => setSettings({ browseSite: id })}>{nameOf(id)}</button>
                  <button className="x" title={tr('Close Tab')} aria-label={tr('Close Tab')} onClick={() => closeTab(id)}><Icon name="x" size={8} /></button>
                </div>)}
            <button className="site-new" title={tr('New tab')} aria-label={tr('New tab')} onClick={e => openMenu(e, true)}><Icon name="plus" size={12} /></button>
          </div>
          <div className="push" />
          {areaButtons}
        </div>
        {project && (site.id === 'arena'
          ? <ArenaPanel project={project} resizing={resizing} />
          : <SiteView key={site.id} site={site} project={project} resizing={resizing} />)}
      </div>
      {sites && <Popover at={sites} width={210} className="sites" onClose={closeSites}>
        {Object.entries(builtIn).map(([id, s]) => row(id, s.name, 'starFill'))}
        {favourites.map(f => (
          <div key={f.id} className="site-fav">
            {row(f.url, f.name, 'starFill')}
            <button className="remove" title={tr('Remove {0} from favourites', f.name)} aria-label={tr('Remove {0} from favourites', f.name)}
              onClick={() => { toggleFavourite(f.url, f.name); if (tabs.includes(f.url)) closeTab(f.url) }}><Icon name="x" size={9} /></button>
          </div>
        ))}
        <div className="menu-divider" />
        {row('web', tr('Browse the web'), 'globe')}
        {adding === undefined
          ? <button className="site-row" onClick={() => setAdding('')}><Icon name="plus" size={11} /><span>{tr('Add a website…')}</span></button>
          : <input className="site-add" autoFocus placeholder="cosmos.so" aria-label={tr('Website address')} spellCheck={false} value={adding}
              onChange={e => setAdding(e.target.value)} onKeyDown={e => { if (e.key === 'Enter') addSite() }} />}
      </Popover>}
      {menu.element}
    </div>
  )
}

// MARK: A website

function SiteView({ site, project, resizing }: { site: { id: string; name: string; url: string }; project: Project; resizing: boolean }) {
  const favourites = useFavourites()
  const view = useRef<WebviewElement>(null)
  const [preload, setPreload] = useState<string>()
  const [start] = useState(() => leftAt.get(site.id) ?? site.url)
  const [nav, setNav] = useState({ url: '', title: '', back: false, forward: false, loading: true })
  const [address, setAddress] = useState(start)
  const typing = useRef(false)
  const dragging = useUI(s => !!(s.crop || s.sketch))

  useEffect(() => { void window.studio.webviewPreload().then(setPreload) }, [])
  useEffect(() => {
    const el = view.current
    if (!el || !preload) return
    const sync = () => {
      try {
        const url = el.getURL()
        leftAt.set(site.id, url)
        setNav(n => ({ ...n, url, title: el.getTitle(), back: el.canGoBack(), forward: el.canGoForward() }))
        if (!typing.current) setAddress(url)
      } catch { /* not ready yet */ }
    }
    const loading = (on: boolean) => () => { setNav(n => ({ ...n, loading: on })); sync() }
    const began = loading(true), ended = loading(false)
    const onMessage = async (e: Event) => {
      const { channel, args } = e as unknown as { channel: string; args: [{ link: string; image: string; title: string }] }
      if (channel === 'frames-drag') rememberWebDrag(args[0], site.id)
      // Backspace or Delete pressed in the page, outside any text box: the board acts on it as if it had been pressed there.
      if (channel === 'frames-key') { dispatchEvent(new KeyboardEvent('keydown', { key: args[0] as unknown as string, bubbles: true, cancelable: true })); return }
      if (channel !== 'frames-add') return
      const to = openTarget(), pick = webPickFrom(args[0], site.id, el.getURL())
      if (!to || !pick) return warn(tr('That one can’t be added from here.'))
      setActivity(tr('Adding…'))
      try { await importShown(await resolveArena(pick), to) } finally { setActivity(undefined) }
    }
    const events = ['did-navigate', 'did-navigate-in-page', 'dom-ready', 'page-title-updated']
    events.forEach(n => el.addEventListener(n, sync))
    el.addEventListener('did-start-loading', began); el.addEventListener('did-stop-loading', ended)
    el.addEventListener('ipc-message', onMessage)
    return () => {
      events.forEach(n => el.removeEventListener(n, sync))
      el.removeEventListener('did-start-loading', began); el.removeEventListener('did-stop-loading', ended)
      el.removeEventListener('ipc-message', onMessage)
    }
  }, [preload, site.id])

  const load = (url: string) => void view.current?.loadURL(url).catch(() => undefined)
  /** Opens an address, or searches for the words typed. */
  const go = (typed: string) => {
    const text = typed.trim()
    if (!text) return
    if (!text.includes(' ') && (text.includes('.') || text.includes('://'))) {
      const url = text.includes('://') ? text : `https://${text}`
      if (/^https?:\/\//i.test(url)) load(url)
    } else load(`https://duckduckgo.com/?q=${encodeURIComponent(text)}&iax=images&ia=images`)
  }

  const section = addTarget(project, useAreas())
  const canAdd = site.id === 'arena' ? arenaBlockID(nav.url) !== undefined : site.id === 'pinterest' && isPinPage(nav.url)
  const add = async () => {
    const el = view.current, to = openTarget()
    if (!el || !to) return
    setActivity(tr('Adding…'))
    try {
      const block = arenaBlockID(nav.url)
      if (site.id === 'arena' && block !== undefined) { await addBlock(await window.studio.arena(`blocks/${block}`)); return }
      // What the open pin shows now: the slide on screen in a carousel, or the video, with its still as a fallback.
      const found = await el.executeJavaScript(`
        (() => {
          const id = (location.pathname.split('/pin/')[1] || '').split('/')[0];
          const otherPin = el => { const a = el.closest('a[href*="/pin/"]'); return !!a && !(id && a.getAttribute('href').includes('/pin/' + id)); };
          // The part of an element really on screen: inside the window and inside every box that clips it.
          const seen = el => {
            const r = el.getBoundingClientRect();
            let l = Math.max(r.left, 0), t = Math.max(r.top, 0), rt = Math.min(r.right, innerWidth), b = Math.min(r.bottom, innerHeight);
            for (let n = el; n && n !== document.body; n = n.parentElement) {
              const s = getComputedStyle(n);
              if (s.visibility === 'hidden' || s.display === 'none' || Number(s.opacity) === 0) return 0;
              if (n !== el && s.overflow !== 'visible') {
                const c = n.getBoundingClientRect();
                l = Math.max(l, c.left); t = Math.max(t, c.top); rt = Math.min(rt, c.right); b = Math.min(b, c.bottom);
              }
            }
            return rt > l && b > t ? (rt - l) * (b - t) : 0;
          };
          const size = el => { const r = el.getBoundingClientRect(); return r.width * r.height; };
          const isMedia = el => el.tagName === 'VIDEO' || (el.currentSrc || el.src || '').includes('pinimg.com');
          // The open pin only, never the "more like this" grid under it.
          const main = document.querySelector('[data-test-id="CloseupMainPin"]');
          const all = [...(main || document).querySelectorAll('img, video')].filter(el => isMedia(el) && !otherPin(el));
          // What is on screen now: the slide showing in a carousel, or the video playing.
          const onScreen = all.map(el => ({ el, area: seen(el) })).filter(x => x.area > 4000).sort((a, b) => b.area - a.area);
          let best = onScreen.length ? onScreen[0].el : null;
          if (best && best.tagName === 'IMG') {
            const video = onScreen.find(x => x.el.tagName === 'VIDEO' && x.area >= onScreen[0].area * 0.5);
            if (video) best = video.el;
          }
          // Scrolled away from it: the pin's main picture.
          if (!best) {
            const closeup = [...document.querySelectorAll('img[data-test-id="pin-closeup-image"], [data-test-id="pin-closeup-image"] img')];
            best = closeup.concat(all).filter(el => isMedia(el) && size(el) > 0).sort((a, b) => size(b) - size(a))[0] || null;
          }
          if (!best) return null;
          // The videos the page itself received for this pin (see the hook added at page start).
          const known = ((window.__framesPins || {})[id] || []).slice();
          const diag = 'known=' + known.length + ' pins=' + Object.keys(window.__framesPins || {}).length + ' tag=' + best.tagName;
          // A picture over a video that isn't playing yet: still the video, when the pin has one and no other slides.
          const slides = new Set(all.filter(el => el.tagName === 'IMG' && size(el) > 40000).map(el => el.currentSrc || el.src));
          const isVideo = best.tagName === 'VIDEO' || (known.length > 0 && slides.size <= 1) || (best.currentSrc || best.src || '').includes('/videos/');
          if (!isVideo) return [best.currentSrc || best.src, best.alt || '', String(best.naturalWidth || 0), String(best.naturalHeight || 0), 'image', diag];

          // A video. Its still: the poster, or the largest picture over it.
          const video = best.tagName === 'VIDEO' ? best : null;
          const still = (video && video.poster) || ((onScreen.find(x => x.el.tagName === 'IMG') || {}).el || {}).src || (video ? '' : best.src);
          const title = (video && video.getAttribute('aria-label')) || best.alt || ((document.querySelector('h1') || {}).textContent || '');
          // Several videos (an idea pin): the one on screen, matched by name, else by place.
          const name = (still.split('?')[0].split('/').pop() || '').split('.')[0];
          const videos = known.filter(u => name && u.includes(name));
          const shown = video ? [...(main || document).querySelectorAll('video')].filter(v => !otherPin(v)).indexOf(video) : 0;
          if (!videos.length && known.length) videos.push(known[Math.min(Math.max(shown, 0), known.length - 1)]);
          const own = video ? (video.currentSrc || video.src || '') : '';
          if (own.startsWith('https://') && own.includes('.mp4')) videos.push(own);
          const w = video ? (video.videoWidth || video.clientWidth) : (best.naturalWidth || 0);
          const h = video ? (video.videoHeight || video.clientHeight) : (best.naturalHeight || 0);
          return [still, title, String(w || 0), String(h || 0), 'video', diag].concat(videos);
        })()
      `) as string[] | null
      const still = found && webPickFrom({ link: nav.url, image: found[0], title: found[1] }, 'pinterest', nav.url)
      const pick = still && { ...still, urls: [...found!.slice(6), ...still.urls] }
      if (!pick) return warn(tr('No picture was found on this pin yet. Try again once it has loaded.'))
      await importShown(pick, to, [Number(found![2]) || 0, Number(found![3]) || 0])
    } catch (e) { warn(message(e)) } finally { setActivity(undefined) }
  }

  const video = youTubeID(nav.url)
  const addVideo = async () => {
    const el = view.current, to = openTarget()
    if (!el || !to || !video) return
    setActivity(tr('Adding…'))
    try {
      const seconds = await el.executeJavaScript(`(document.querySelector('video')?.currentTime) || 0`).catch(() => 0) as number
      const pick = youTubePick(nav.url, nav.title, seconds)
      if (pick) await importShown(pick, to, [16, 9])
    } catch (e) { warn(message(e)) } finally { setActivity(undefined) }
  }
  /** The picture on screen now, as a still. */
  const addStill = async () => {
    const el = view.current, to = openTarget()
    if (!el || !to || !video) return
    try {
      const data = await el.executeJavaScript(`(() => {
        const v = document.querySelector('video')
        if (!v || !v.videoWidth) return null
        const c = document.createElement('canvas'); c.width = v.videoWidth; c.height = v.videoHeight
        c.getContext('2d').drawImage(v, 0, 0)
        try { return c.toDataURL('image/png') } catch { return null }
      })()`) as string | null
      if (!data) return warn(tr('The video’s picture can’t be captured yet. Play it for a moment, then try again.'))
      const blob = await (await fetch(data)).blob()
      const list = await importFiles([new File([blob], `${video}.png`, { type: 'image/png' })])
      edit(l => { for (const i of list) setInfo(l, i.asset.fileName, { source: nav.url, title: videoTitle(nav.title) }) })
      place(list, to)
    } catch (e) { warn(message(e)) }
  }

  const starrable = !(site.id in builtIn) && !!nav.url
  const starred = favourites.some(f => sameAddress(f.url, nav.url))
  let host = 'Site'
  try { host = new URL(nav.url).hostname } catch { /* no page yet */ }
  return (
    <>
      <div className="nav-row">
        <IconButton name="left" title={tr('Back')} size={13} disabled={!nav.back} onClick={() => view.current?.goBack()} />
        <IconButton name="right" title={tr('Forward')} size={13} disabled={!nav.forward} onClick={() => view.current?.goForward()} />
        <IconButton name="refresh" title={tr('Reload')} size={13} onClick={() => view.current?.reload()} />
        <IconButton name="home" title={tr('{0} home', site.name)} size={13} onClick={() => load(site.url)} />
        <input className="grow" value={address} placeholder={tr('Search or enter an address')} aria-label={tr('Address')} spellCheck={false}
          onChange={e => setAddress(e.target.value)} onFocus={e => { typing.current = true; e.target.select() }} onBlur={() => { typing.current = false }}
          onKeyDown={e => { if (e.key === 'Enter') { go(address); e.currentTarget.blur() } }} />
        {starrable && <IconButton name={starred ? 'starFill' : 'star'} size={13} title={starred ? tr('Remove from favourites') : tr('Add to favourites')}
          onClick={() => toggleFavourite(nav.url, nav.title ? nav.title.slice(0, 24) : host)} />}
        {/^https?:\/\//.test(nav.url) && <IconButton name="external" size={13} title={tr('Open in Your Browser')} onClick={() => void window.studio.openExternal(nav.url)} />}
        {nav.loading && <span className="spinner" />}
      </div>
      <div className="webwrap">
        {preload && <webview ref={view as React.RefObject<HTMLElement>} src={start} partition="persist:browse" preload={preload} /* React drops a plain boolean here */ allowpopups={'true' as unknown as boolean} />}
        {/* A web page would otherwise swallow the pointer while the panel is being resized. */}
        {(resizing || dragging) && <div className="shield" />}
      </div>
      {video && <div className="add-row">
        <button className="cta add-this ellipsis" onClick={() => void addVideo()}>{tr('Add this video to {0}', section.name)}</button>
        <button className="btn" title={tr('Add the picture on screen as a still')} onClick={() => void addStill()}>{tr('Still frame')}</button>
      </div>}
      {canAdd && <button className="cta add-this ellipsis" onClick={() => void add()}>{tr(site.id === 'arena' ? 'Add this block to {0}' : 'Add this pin to {0}', section.name)}</button>}
    </>
  )
}

// MARK: Are.na

interface Channel { id: number; slug: string; title: string; counts?: { contents?: number } | null }
type Entry = ArenaBlock | (Channel & { type: 'Channel' })

function ArenaPanel({ project, resizing }: { project: Project; resizing: boolean }) {
  const settings = useSettings()
  const settingsOpen = useUI(s => s.settings)
  const [account, setAccount] = useState<{ connected: boolean; user?: { name: string; id?: number }; problem?: string }>()
  const [path, setPath] = useState<{ slug: string; title: string }[]>([])
  const [link, setLink] = useState('')
  const [linkProblem, setLinkProblem] = useState<string>()
  useEffect(() => { if (!settingsOpen) void window.studio.arenaToken().then(setAccount) }, [settingsOpen])
  useEffect(() => { setPath([]) }, [account?.user?.id])
  const channel = path[path.length - 1]
  const user = account?.user

  return (
    <>
      <div className="seg arena-switch">
        {([[true, tr('Website')], [false, tr('Channels')]] as const).map(([value, label]) => (
          <button key={label} className={settings.arenaShowsWebsite === value ? 'on' : ''} aria-pressed={settings.arenaShowsWebsite === value} onClick={() => setSettings({ arenaShowsWebsite: value })}>{label}</button>
        ))}
      </div>
      {settings.arenaShowsWebsite ? <SiteView site={{ id: 'arena', ...builtIn.arena }} project={project} resizing={resizing} />
        : channel ? <>
          <div className="arena-header">
            <IconButton name="left" title={tr('Back')} size={13} onClick={() => setPath(path.slice(0, -1))} />
            <span className="ellipsis">{channel.title}</span>
          </div>
          <Pages<Entry> key={channel.slug} path={`channels/${channel.slug}/contents`} query={{ per: '40' }}>
            {items => (
              <div className="arena-grid">
                {items.map(entry => entry.type === 'Channel'
                  ? <button key={`channel-${entry.id}`} className="block-tile" onClick={() => setPath([...path, entry as Channel])}><span className="words row"><Icon name="folder" size={12} />{entry.title}</span></button>
                  : <BlockTile key={`block-${entry.id}`} block={entry as ArenaBlock} project={project} />)}
              </div>
            )}
          </Pages>
        </> : (
          <div className="arena-home">
            <input placeholder={tr('Paste a channel link')} aria-label={tr('Paste a channel link')} value={link} onChange={e => setLink(e.target.value)}
              onKeyDown={e => {
                if (e.key !== 'Enter') return
                const slug = arenaSlug(link)
                if (!slug) return setLinkProblem(tr('Paste a link like are.na/name/channel.'))
                setPath([{ slug, title: slug }]); setLink(''); setLinkProblem(undefined)
              }} />
            {linkProblem && <span className="caption problem">{linkProblem}</span>}
            {user?.id !== undefined ? (
              <Pages<Channel> key={user.id} path={`users/${user.id}/contents`} query={{ type: 'Channel', sort: 'updated_at_desc', per: '50' }}>
                {items => items.map(c => (
                  <button key={c.id} className="channel-row" onClick={() => setPath([c])}>
                    <span className="ellipsis">{c.title}</span><span className="secondary">{c.counts?.contents ?? ''}</span>
                  </button>
                ))}
              </Pages>
            ) : <>
              <p className="secondary">{account ? tr('Connect your account to see your channels. Public channels work from a link.') : tr('Connecting…')}</p>
              <button className="link" onClick={() => setUI({ settings: true })}>{tr('Connect in Settings')}</button>
              {account?.problem && <span className="caption problem">{account.problem}</span>}
            </>}
          </div>
        )}
    </>
  )
}

/** A list that Are.na hands out a page at a time. */
function Pages<T extends { id: number }>({ path, query, children }: { path: string; query: Record<string, string>; children: (items: T[]) => React.ReactNode }) {
  const [state, setState] = useState<{ items: T[]; next?: number; loading: boolean; problem?: string }>({ items: [], next: 1, loading: false })
  const busy = useRef(false)
  const more = async () => {
    const page = state.next
    if (!page || busy.current) return
    busy.current = true
    setState(s => ({ ...s, loading: true, problem: undefined }))
    try {
      const result = await window.studio.arena(path, { ...query, page: String(page) })
      setState(s => {
        const known = new Set(s.items.map(i => i.id))
        return {
          items: [...s.items, ...(result.data as T[]).filter(i => i && !known.has(i.id))],
          next: result.meta.has_more_pages ? result.meta.current_page + 1 : undefined, loading: false,
        }
      })
    } catch (e) { setState(s => ({ ...s, loading: false, problem: message(e) })) }
    finally { busy.current = false }
  }
  useEffect(() => { void more() }, [])
  return (
    <div className="arena-scroll">
      {children(state.items)}
      <div className="pager">
        {state.problem ? <><span className="caption">{state.problem}</span><button className="btn" onClick={() => void more()}>{tr('Try Again')}</button></>
          : state.loading ? <span className="spinner" />
          : state.next ? <button className="btn" onClick={() => void more()}>{tr('Load More')}</button>
          : !state.items.length ? <span className="caption">{tr('Nothing here')}</span> : null}
      </div>
    </div>
  )
}

function BlockTile({ block, project }: { block: ArenaBlock; project: Project }) {
  const [adding, setAdding] = useState(false)
  const media = arenaMedia(block)
  const section = addTarget(project, useAreas())
  // Text can only go on a moodboard.
  const usable = media && !(media.kind === 'text' && storyboardOf(section)) ? media : undefined
  const thumbnail = block.image?.small?.src ?? block.image?.src
  const add = async () => {
    setAdding(true)
    try { await addBlock(block) } catch (e) { warn(message(e)) } finally { setAdding(false) }
  }
  return (
    <div className={`block-tile ${usable ? '' : 'unusable'}`} title={block.title ?? block.type} draggable={!!usable && usable.kind !== 'text'}
      onDragStart={e => {
        if (!usable || usable.kind === 'text') return
        const page = `https://www.are.na/block/${block.id}`
        rememberWebDrag({ link: page, image: usable.url, title: block.title ?? '' }, 'arena')
        e.dataTransfer.setData('text/uri-list', page)
      }}>
      {media?.kind === 'text' ? <div className="words">{media.text}</div>
        : thumbnail?.startsWith('https:') ? <img src={thumbnail} alt={block.title ?? ''} loading="lazy" draggable={false} />
        : <div className="words">{block.title ?? block.type}</div>}
      {media?.kind === 'video' && <span className="round mark"><Icon name="play" size={9} /></span>}
      {adding ? <span className="round"><span className="spinner" /></span>
        : usable && <button className="round" title={tr('Add to {0}', section.name)} aria-label={tr('Add to {0}', section.name)} onClick={() => void add()}><Icon name="plus" size={10} /></button>}
    </div>
  )
}
