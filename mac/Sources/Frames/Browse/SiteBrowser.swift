import SwiftUI
import WebKit
import FramesCore

/// A website the panel can show.
struct SiteRef: Hashable, Identifiable {
    let id: String
    var name: String
    var home: URL

    static let arena = SiteRef(id: "arena", name: "Are.na", home: URL(string: "https://www.are.na")!)
    static let pinterest = SiteRef(id: "pinterest", name: "Pinterest", home: URL(string: "https://www.pinterest.com")!)
    static let youtube = SiteRef(id: "youtube", name: "YouTube", home: URL(string: "https://www.youtube.com")!)
    /// The Internet Archive's search of GIFs saved from GeoCities pages.
    static let gifcities = SiteRef(id: "gifcities", name: "GifCities", home: URL(string: "https://gifcities.org")!)
    static let web = SiteRef(id: "web", name: "Web", home: URL(string: "https://duckduckgo.com/?ia=images&iax=images")!)

    var isBuiltIn: Bool { ["arena", "pinterest", "youtube", "gifcities", "web"].contains(id) }
}

struct Favourite: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var url: URL
}

/// Starred sites. Are.na, Pinterest, YouTube and GifCities are always among them.
@MainActor @Observable
final class Favourites {
    static let shared = Favourites()
    private static let key = "favouriteSites"

    private(set) var added: [Favourite]

    private init() {
        added = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Favourite].self, from: $0) } ?? []
    }

    var all: [SiteRef] {
        [.arena, .pinterest, .youtube, .gifcities] + added.filter { !sameAddress($0.url, SiteRef.youtube.home) && !sameAddress($0.url, SiteRef.gifcities.home) }.map { SiteRef(id: $0.id, name: $0.name, home: $0.url) }
    }

    func site(_ id: String) -> SiteRef { all.first { $0.id == id } ?? (id == "web" ? .web : .arena) }

    func isFavourite(_ url: URL?) -> Bool { added.contains { favourite in url.map { sameAddress(favourite.url, $0) } ?? false } }

    func toggle(_ url: URL, name: String) {
        if let i = added.firstIndex(where: { sameAddress($0.url, url) }) {
            added.remove(at: i)
        } else {
            added.append(Favourite(id: UUID().uuidString, name: name, url: url))
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(added), forKey: Self.key)
    }
}

/// A website shown inside the app. One web view is kept per site, so your place
/// and sign-in survive closing the panel and switching projects.
@MainActor @Observable
final class SiteBrowser: NSObject, WKUIDelegate, WKScriptMessageHandler {
    private static var open: [String: SiteBrowser] = [:]

    static func of(_ site: SiteRef) -> SiteBrowser {
        if let existing = open[site.id] { return existing }
        let browser = SiteBrowser(site)
        open[site.id] = browser
        return browser
    }

    let site: SiteRef
    private(set) var url: URL?
    private(set) var title = ""
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var loading = false

    @ObservationIgnored let webView: WKWebView
    @ObservationIgnored private var dragged: (forms: [MediaSource], at: Date)?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    private init(_ site: SiteRef) {
        self.site = site
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.dragScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.keyScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.pinterestScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        // Some sites, YouTube among them, offer less to browsers that don't name themselves.
        configuration.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        configuration.preferences.isElementFullscreenEnabled = true
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.configuration.userContentController.add(self, name: "drag")
        webView.configuration.userContentController.add(self, name: "key")
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        // These sites change address without reloading, so watch the properties.
        observations = [
            webView.observe(\.url) { [weak self] _, _ in self?.refresh() },
            webView.observe(\.title) { [weak self] _, _ in self?.refresh() },
            webView.observe(\.canGoBack) { [weak self] _, _ in self?.refresh() },
            webView.observe(\.canGoForward) { [weak self] _, _ in self?.refresh() },
            webView.observe(\.isLoading) { [weak self] _, _ in self?.refresh() },
        ]
        webView.load(URLRequest(url: site.home))
    }

    private nonisolated func refresh() {
        Task { @MainActor in
            url = webView.url
            title = webView.title ?? ""
            canGoBack = webView.canGoBack
            canGoForward = webView.canGoForward
            loading = webView.isLoading
        }
    }

    /// Opens an address, or searches for the words typed.
    func go(_ typed: String) {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let looksLikeAddress = !text.contains(" ") && (text.contains(".") || text.contains("://")) 
        var target: URL?
        if looksLikeAddress {
            target = URL(string: text.contains("://") ? text : "https://" + text)
        } else {
            var parts = URLComponents(string: "https://duckduckgo.com/")!
            parts.queryItems = [URLQueryItem(name: "q", value: text), URLQueryItem(name: "iax", value: "images"),
                                URLQueryItem(name: "ia", value: "images")]
            target = parts.url
        }
        if let target, ["http", "https"].contains(target.scheme) { webView.load(URLRequest(url: target)) }
    }

    // Links that ask for a new window open here instead.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.request.url?.scheme == "https" { webView.load(action.request) }
        return nil
    }

    /// Whether keyboard input currently belongs to a web page.
    static func hasFocus(_ responder: NSResponder?) -> Bool {
        var view = responder as? NSView
        while let current = view {
            if current is WKWebView { return true }
            view = current.superview
        }
        return false
    }

    // MARK: Dragging

    /// Reports which picture and page are under a drag as it starts. Dragging a
    /// thumbnail doesn't reliably carry either one to the app.
    static let dragScript = """
    document.addEventListener('dragstart', event => {
      let node = event.target.nodeType === 1 ? event.target : event.target.parentElement;
      if (!node) return;
      const pages = 'a[href*="/block/"], a[href*="/pin/"], a[href*="/watch?v="], a[href*="/shorts/"]';
      let link = node.closest(pages);
      let image = node.tagName === 'IMG' ? node : node.querySelector('img');
      // The link and picture are often neighbours inside one card.
      for (let up = node, i = 0; up && i < 7 && !(link && image); up = up.parentElement, i++) {
        const links = new Set([...up.querySelectorAll(pages)].map(a => a.href)), images = up.querySelectorAll('img');
        if (!link && links.size === 1) link = up.querySelector(pages);
        if (!image && images.length === 1) image = images[0];
        if (links.size > 1 || images.length > 1) break;
      }
      if (!link) { const any = node.closest('a[href]'); if (any) link = any; }
      const video = node.tagName === 'VIDEO' || !!node.closest('video') || !!node.querySelector('video');
      window.webkit.messageHandlers.drag.postMessage({
        link: link ? link.href : '', image: image ? (image.currentSrc || image.src) : '',
        title: image ? (image.alt || '') : '', video: video ? '1' : ''
      });
    }, true);
    """

    /// Backspace and Delete belong to the board unless you are typing in the page. Outside a search
    /// box or form the page does nothing with them (no going back) and the app gets the key.
    static let keyScript = """
    document.addEventListener('keydown', event => {
      if ((event.key !== 'Backspace' && event.key !== 'Delete') || event.metaKey || event.ctrlKey || event.altKey) return;
      const target = event.composedPath()[0];
      const editing = document.designMode === 'on' || (target instanceof HTMLElement && (target.isContentEditable
        || target instanceof HTMLTextAreaElement || target instanceof HTMLSelectElement
        || (target instanceof HTMLInputElement && !['button', 'checkbox', 'radio', 'range', 'submit', 'reset', 'image', 'file', 'color'].includes(target.type))));
      if (editing) return;
      event.preventDefault();
      window.webkit.messageHandlers.key.postMessage(event.key);
    }, true);
    """

    /// Posted when a page hands Backspace or Delete to the app.
    static let deleteKey = Notification.Name("FramesBrowserDeleteKey")

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "key" {
            NotificationCenter.default.post(name: Self.deleteKey, object: nil)
            return
        }
        guard let body = message.body as? [String: String] else { return }
        let forms = Self.forms(site: site, link: body["link"], image: body["image"], title: body["title"],
                               page: webView.url, video: body["video"] == "1")
        dragged = forms.isEmpty ? nil : (forms, Date())
    }

    private static func forms(site: SiteRef, link: String?, image: String?, title: String?, page: URL?,
                              video: Bool = false) -> [MediaSource] {
        func secure(_ text: String?) -> URL? {
            text.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
        }
        let name = title.flatMap { $0.isEmpty ? nil : $0 }
        if site.id == "arena" {
            let block = secure(link).flatMap { ArenaClient.blockID(from: $0) != nil ? $0 : nil }
            return [block, secure(image)].compactMap { $0.map { .web($0) } }
        }
        // A YouTube video: it plays on the board, shown by its largest thumbnail until then.
        if let id = [secure(link), secure(image)].compactMap({ $0 }).lazy.compactMap(YouTube.videoID).first {
            let pictures = YouTube.thumbnailCandidates(for: id) + [secure(image)].compactMap { $0 }
            let info = AssetInfo(source: YouTube.watchURL(for: id), title: name, video: YouTube.watchURL(for: id))
            return [.credited(.anyOf(pictures.map { .web($0) }), info)]
        }
        // A Pinterest video: Pinterest only streams it, so yt-dlp fetches it, with the still as a fallback.
        if site.id == "pinterest", video || image?.contains("/videos/") == true || secure(image) == nil,
           let pin = secure(link).flatMap({ Pinterest.isPin($0) ? $0 : nil }) ?? page.flatMap({ Pinterest.isPin($0) ? $0 : nil }) {
            let info = AssetInfo(source: pin, title: name)
            let stills = secure(image).map { Pinterest.imageCandidates(for: $0).map { MediaSource.web($0) } } ?? []
            return [.credited(.anyOf([.onlineVideo(pin)] + stills), info)]
        }
        guard let picture = secure(image) else { return [] }
        if site.id == "pinterest" || Pinterest.isSite(picture) || picture.host()?.lowercased() == "i.pinimg.com" {
            let origin = secure(link).flatMap { Pinterest.isPin($0) ? $0 : nil } ?? page
            return Pinterest.imageCandidates(for: picture).map { .credited(.web($0), AssetInfo(source: origin, title: name)) }
        }
        // Any other site: the picture, credited to the page it was on.
        let origin = secure(link).flatMap { $0 == picture ? nil : $0 } ?? page
        return [.credited(.web(picture), AssetInfo(source: origin, title: name))]
    }

    /// What a page last said was being dragged, if that was moments ago. Pictures
    /// from Pinterest and YouTube are listed first, since the page knows a larger copy.
    static func takeDraggedItem() -> (forms: [MediaSource], preferred: Bool)? {
        let recent = open.values.compactMap { browser in browser.dragged.map { (browser, $0) } }
            .filter { Date().timeIntervalSince($0.1.at) < 60 }
            .max { $0.1.at < $1.1.at }
        for browser in open.values { browser.dragged = nil }
        return recent.map { ($0.1.forms, $0.0.site.id != "arena") }
    }

    // MARK: The pin being viewed

    /// Runs in the page: notes the video files Pinterest receives, by pin, since the page only
    /// streams them. The MP4 addresses are in its data.
    static let pinterestScript = """
    (() => {
      // Pinterest: notes the video files the page receives, by pin, so adding a video pin can take its MP4.
      if (!/(^|[.])pinterest[.]/.test(location.hostname) || window.__framesPins) return;
      const found = window.__framesPins = {};
      const mp4s = root => {
        const out = [];
        const walk = v => {
          if (!v || typeof v !== 'object') return;
          const list = v.video_list;
          if (list && typeof list === 'object') {
            const keys = Object.keys(list).filter(k => list[k] && typeof list[k].url === 'string' && list[k].url.includes('.mp4'));
            keys.sort((a, b) => (list[b].width || 0) - (list[a].width || 0));
            for (const k of keys) if (!out.includes(list[k].url)) out.push(list[k].url);
          }
          for (const k in v) walk(v[k]);
        };
        walk(root);
        return out;
      };
      const record = v => {
        if (!v || typeof v !== 'object') return;
        if (typeof v.id === 'string' && (v.videos || v.story_pin_data)) {
          const list = mp4s(v);
          if (list.length) found[v.id] = list;
        }
        for (const k in v) record(v[k]);
      };
      const scan = text => {
        if (typeof text !== 'string' || !text.includes('video_list')) return;
        try { record(JSON.parse(text)); } catch (e) { /* not data */ }
      };
      const isJSON = type => (type || '').includes('json');
      const fetch0 = window.fetch;
      window.fetch = function () {
        return fetch0.apply(this, arguments).then(r => {
          try { if (isJSON(r.headers.get('content-type'))) r.clone().text().then(scan, () => {}); } catch (e) { /* keep the page working */ }
          return r;
        });
      };
      const send0 = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.send = function () {
        this.addEventListener('load', () => {
          try { if ((this.responseType === '' || this.responseType === 'text') && isJSON(this.getResponseHeader('content-type'))) scan(this.responseText); } catch (e) { /* keep the page working */ }
        });
        return send0.apply(this, arguments);
      };
      // The first page can carry its data inside itself.
      document.addEventListener('DOMContentLoaded', () => {
        for (const s of document.querySelectorAll('script[type="application/json"]')) scan(s.textContent || '');
      });
    })();
    """

    /// What the open pin shows now: the slide on screen in a carousel, or the video, with its
    /// still as a fallback. Never a pin from the grid under it.
    func currentPin() async -> (forms: [MediaSource], size: CGSize?) {
        let script = """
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
        """
        guard let found = try? await webView.evaluateJavaScript(script) as? [String], found.count >= 6 else {
            NSLog("[Frames pin] nothing found on %@", url?.absoluteString ?? "-")
            return ([], nil)
        }
        NSLog("[Frames pin] %@ kind=%@ %@ videos=%@ still=%@", url?.absoluteString ?? "-", found[4], found[5],
              found.dropFirst(6).joined(separator: " "), found[0])
        let stills = Self.forms(site: .pinterest, link: url?.absoluteString, image: found[0], title: found[1], page: url)
        let info = AssetInfo(source: url, title: found[1].isEmpty ? nil : found[1])
        var videos: [MediaSource] = found.dropFirst(6).compactMap(URL.init(string:)).map { .credited(.web($0), info) }
        // The page didn't hand over the file: yt-dlp asks Pinterest for it.
        if found[4] == "video", let url { videos.append(.credited(.onlineVideo(url), info)) }
        let size = CGSize(width: Double(found[2]) ?? 0, height: Double(found[3]) ?? 0)
        return (videos + stills, size.width > 0 && size.height > 0 ? size : nil)
    }

    // MARK: The video being watched

    /// The YouTube video on screen, if the page is one.
    var videoID: String? { url.flatMap(YouTube.videoID) }

    /// The frame the largest video on the page is showing, at its own size, and
    /// the moment it was taken. WebKit hands over a black picture until it has
    /// decoded a frame for drawing, so this asks again for a moment before
    /// falling back to a picture of the screen.
    func currentFrame() async -> (data: Data, seconds: Double)? {
        let script = """
        const found = [...document.querySelectorAll('video')].filter(v => v.videoWidth > 0)
          .map(v => ({ v, r: v.getBoundingClientRect() }))
          .sort((a, b) => b.r.width * b.r.height - a.r.width * a.r.height)[0];
        if (!found) return null;
        const v = found.v;
        const result = { x: found.r.x, y: found.r.y, width: found.r.width, height: found.r.height };
        const wait = ms => new Promise(done => setTimeout(done, ms));
        try {
          const canvas = document.createElement('canvas');
          canvas.width = v.videoWidth; canvas.height = v.videoHeight;
          const context = canvas.getContext('2d', { willReadFrequently: true });
          const probe = document.createElement('canvas');
          probe.width = 32; probe.height = 18;
          const small = probe.getContext('2d', { willReadFrequently: true });
          const dark = () => {
            small.drawImage(canvas, 0, 0, 32, 18);
            const d = small.getImageData(0, 0, 32, 18).data;
            for (let i = 0; i < d.length; i += 4) if (d[i] > 16 || d[i + 1] > 16 || d[i + 2] > 16) return false;
            return true;
          };
          for (let attempt = 0; attempt < 15; attempt++) {
            context.drawImage(v, 0, 0, canvas.width, canvas.height);
            if (!dark()) { result.data = canvas.toDataURL('image/jpeg', 0.95); break; }
            // A paused video may need its frame decoded again.
            if (attempt === 4 && v.paused) v.currentTime = v.currentTime;
            await wait(120);
          }
        } catch (e) {}
        result.time = v.currentTime;
        return result;
        """
        guard let found = try? await webView.callAsyncJavaScript(script, contentWorld: .page) as? [String: Any] else { return nil }
        let seconds = (found["time"] as? Double) ?? 0
        if let text = found["data"] as? String, let comma = text.firstIndex(of: ","),
           let data = Data(base64Encoded: String(text[text.index(after: comma)...])) {
            return (data, seconds)
        }
        guard let x = found["x"] as? Double, let y = found["y"] as? Double,
              let width = found["width"] as? Double, let height = found["height"] as? Double, width > 1, height > 1 else { return nil }
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(x: x, y: y, width: width, height: height)
        let snapshot: NSImage? = await withCheckedContinuation { done in
            webView.takeSnapshot(with: configuration) { image, _ in done.resume(returning: image) }
        }
        guard let image = snapshot?.cgImage(forProposedRect: nil, context: nil, hints: nil), !Self.isDark(image) else { return nil }
        let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.95])
        return data.map { ($0, seconds) }
    }

    /// Whether a picture is black all over, as a video that couldn't be captured comes out.
    private static func isDark(_ image: CGImage) -> Bool {
        let width = 32, height = 18
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return false }
        return !stride(from: 0, to: pixels.count, by: 4).contains { i in pixels[i] > 16 || pixels[i + 1] > 16 || pixels[i + 2] > 16 }
    }
}

/// Navigation, the page itself, and a button for the item being viewed.
struct SiteView: View {
    @Environment(LibraryStore.self) private var store
    let site: SiteRef
    let project: Project
    private let favourites = Favourites.shared

    @State private var address = ""
    @FocusState private var editingAddress: Bool

    var body: some View {
        let browser = SiteBrowser.of(site)
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                BarButton(symbol: "chevron.left", help: "Back") { browser.webView.goBack() }
                    .disabled(!browser.canGoBack)
                BarButton(symbol: "chevron.right", help: "Forward") { browser.webView.goForward() }
                    .disabled(!browser.canGoForward)
                BarButton(symbol: "arrow.clockwise", help: "Reload") { browser.webView.reload() }
                BarButton(symbol: "house", help: String(localized: "\(site.name) home")) { browser.webView.load(URLRequest(url: site.home)) }
                if !browser.loading || site.id == "web" || !site.isBuiltIn {
                    TextField("Search or enter an address", text: $address)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .focused($editingAddress)
                        .onSubmit { browser.go(address); editingAddress = false }
                }
                if let url = browser.url, site.id != "arena", site.id != "pinterest" {
                    let starred = favourites.isFavourite(url)
                    BarButton(symbol: starred ? "star.fill" : "star", help: starred ? "Remove from favourites" : "Add to favourites") {
                        favourites.toggle(url, name: browser.title.isEmpty ? (url.host() ?? "Site") : String(browser.title.prefix(24)))
                    }
                }
                if let url = browser.url, url.scheme == "http" || url.scheme == "https" {
                    BarButton(symbol: "arrow.up.right.square", help: "Open in Your Browser") { NSWorkspace.shared.open(url) }
                }
                if browser.loading { ProgressView().controlSize(.small) }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            WebContainer(webView: browser.webView)
                .id(site)
                .padding(.horizontal, 6)
                .padding(.bottom, 6)
            if let id = browser.videoID {
                HStack(spacing: 8) {
                    Button(String(localized: "Add this video to \(AreaStore.shared.addTarget(in: project).name)")) { addVideo(id, browser) }
                        .buttonStyle(AccentButtonStyle())
                        .help("The video plays on the board, from where it is now. Only its address and thumbnail are stored.")
                    Button("Still frame") { addFrame(of: id, browser) }
                        .help("Adds the picture the video is showing now, at the video's own size")
                }
                .lineLimit(1)
                .padding(.bottom, 10)
            } else if let url = browser.url, canAdd(url) {
                Button(site.id == "arena" ? String(localized: "Add this block to \(AreaStore.shared.addTarget(in: project).name)")
                                          : String(localized: "Add this pin to \(AreaStore.shared.addTarget(in: project).name)")) { add(url, browser) }
                    .buttonStyle(AccentButtonStyle())
                    .lineLimit(1)
                    .padding(.bottom, 10)
            }
        }
        .onChange(of: browser.url) { _, new in if !editingAddress { address = new?.absoluteString ?? "" } }
        .onAppear { address = browser.url?.absoluteString ?? "" }
    }

    private func canAdd(_ url: URL) -> Bool {
        site.id == "arena" ? ArenaClient.blockID(from: url) != nil : (site.id == "pinterest" && Pinterest.isPin(url))
    }

    private func add(_ url: URL, _ browser: SiteBrowser) {
        let section = AreaStore.shared.addTarget(in: project)
        Task {
            if site.id == "arena" {
                ArenaImport.fetch([.web(url)], to: section, of: project.id, store: store)
                return
            }
            let pin = await browser.currentPin()
            guard !pin.forms.isEmpty else { store.warning = String(localized: "No picture was found on this pin yet. Try again once it has loaded."); return }
            ArenaImport.fetch([.anyOf(pin.forms)], to: section, of: project.id, store: store, size: pin.size)
        }
    }

    private func addFrame(of id: String, _ browser: SiteBrowser) {
        let section = AreaStore.shared.addTarget(in: project)
        Task {
            guard let frame = await browser.currentFrame() else {
                store.warning = String(localized: "This frame couldn't be captured. Pause the video and try again.")
                return
            }
            let info = AssetInfo(source: YouTube.watchURL(for: id, at: frame.seconds), title: YouTube.videoTitle(fromPageTitle: browser.title))
            ArenaImport.fetch([.credited(.data(frame.data), info)], to: section, of: project.id, store: store,
                              size: CGSize(width: 16, height: 9))
        }
    }

    private func addVideo(_ id: String, _ browser: SiteBrowser) {
        let section = AreaStore.shared.addTarget(in: project)
        Task {
            // Starts where it was being watched.
            let seconds = (try? await browser.webView.evaluateJavaScript(
                "(document.querySelector('video') || {}).currentTime || 0") as? Double) ?? 0
            let video = YouTube.watchURL(for: id, at: seconds)
            let info = AssetInfo(source: video, title: YouTube.videoTitle(fromPageTitle: browser.title), video: video)
            ArenaImport.fetch([.credited(.anyOf(YouTube.thumbnailCandidates(for: id).map { .web($0) }), info)],
                              to: section, of: project.id, store: store, size: CGSize(width: 16, height: 9))
        }
    }

    private struct WebContainer: NSViewRepresentable {
        let webView: WKWebView

        func makeNSView(context: Context) -> NSView {
            let container = NSView()
            container.wantsLayer = true
            container.layer?.cornerRadius = 8
            container.layer?.masksToBounds = true
            webView.frame = container.bounds
            webView.autoresizingMask = [.width, .height]
            container.addSubview(webView)
            return container
        }

        func updateNSView(_ view: NSView, context: Context) {}
    }
}
