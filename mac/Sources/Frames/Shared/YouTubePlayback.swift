import SwiftUI
import WebKit
import ImageIO

/// Plays a YouTube video inside a tile through YouTube's own embedded player,
/// with the tile's controls in place of YouTube's. Nothing is downloaded.
@MainActor final class YouTubePlayback: NSObject, TilePlayer, WKScriptMessageHandler {
    var loops = true
    var muted = false { didSet { command("v.muted = \(muted)") } }
    var onProgress: ((Double) -> Void)?
    var onFinish: (() -> Void)?
    var onUnavailable: (() -> Void)?

    private let webView: WKWebView
    private var ready = false
    private var duration = 0.0
    /// What to do once the player has loaded.
    private var wanted: (playing: Bool, speed: Float) = (false, 1)

    init(id: String, start: Int) {
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.watcher, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.setValue(false, forKey: "drawsBackground")
        super.init()
        configuration.userContentController.add(WeakHandler(self), name: "youtube")
        // YouTube's embedded player only plays for a page that says where it is
        // embedded (errors 152 and 153 otherwise), so the player itself is the
        // page, opened with the app's address as its referrer.
        var parts = URLComponents(string: "https://www.youtube-nocookie.com/embed/\(id)")!
        parts.queryItems = [("autoplay", "1"), ("controls", "0"), ("disablekb", "1"), ("fs", "0"), ("rel", "0"),
                            ("iv_load_policy", "3"), ("playsinline", "1"), ("start", "\(start)"),
                            ("origin", Self.referrer.absoluteString), ("widget_referrer", Self.referrer.absoluteString)]
            .map { URLQueryItem(name: $0.0, value: $0.1) }
        var request = URLRequest(url: parts.url!)
        request.setValue(Self.referrer.absoluteString, forHTTPHeaderField: "Referer")
        webView.load(request)
    }

    /// Where the player says it is embedded.
    private static let referrer = URL(string: "https://github.com/fuckofflee/frames")!

    func play(speed: Float) {
        wanted = (true, speed)
        command("v.playbackRate = \(speed); v.play()")
    }

    func pause() {
        wanted.playing = false
        command("v.pause()")
    }

    func setSpeed(_ speed: Float, playing: Bool) {
        wanted.speed = speed
        command("v.playbackRate = \(speed)")
    }

    func seek(to fraction: Double) {
        guard duration > 0 else { return }
        command("v.currentTime = \(fraction * duration)")
        onProgress?(fraction)
    }

    /// The frame on screen, read from the page's video. WebKit can hand over
    /// black until it has decoded a frame for drawing, so it asks again for a moment.
    func currentFrame() async -> CGImage? {
        let script = """
        const v = document.querySelector('video');
        if (!v || !v.videoWidth) return null;
        const canvas = document.createElement('canvas');
        canvas.width = v.videoWidth; canvas.height = v.videoHeight;
        const context = canvas.getContext('2d', { willReadFrequently: true });
        for (let attempt = 0; attempt < 12; attempt++) {
          context.drawImage(v, 0, 0, canvas.width, canvas.height);
          const d = context.getImageData(0, 0, canvas.width, canvas.height).data;
          for (let i = 0; i < d.length; i += 4 * 997) if (d[i] > 16 || d[i + 1] > 16 || d[i + 2] > 16) return canvas.toDataURL('image/jpeg', 0.9);
          await new Promise(done => setTimeout(done, 120));
        }
        return null;
        """
        guard let text = try? await webView.callAsyncJavaScript(script, contentWorld: .page) as? String,
              let comma = text.firstIndex(of: ","),
              let data = Data(base64Encoded: String(text[text.index(after: comma)...])),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    func surface(fill: Bool) -> AnyView { AnyView(Surface(webView: webView).allowsHitTesting(false)) }

    /// Runs a line against the page's video, once there is one.
    private func command(_ script: String) {
        guard ready else { return }
        webView.evaluateJavaScript("(() => { const v = document.querySelector('video'); if (v) { \(script); } })()",
                                   completionHandler: nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        if body["ready"] != nil, !ready {
            ready = true
            command("v.muted = \(muted)")
            if wanted.playing { play(speed: wanted.speed) } else { command("v.pause()") }
        }
        if let time = body["time"] as? Double, let length = body["duration"] as? Double, length > 0, length.isFinite {
            duration = length
            onProgress?(min(max(time / length, 0), 1))
        }
        // The video can't be played here, for example when its owner doesn't allow embedding.
        if body["error"] != nil {
            wanted.playing = false
            onUnavailable?()
        }
        if body["ended"] != nil {
            if loops {
                command("v.currentTime = 0; v.play()")
            } else {
                wanted.playing = false
                onFinish?()
                onProgress?(0)
            }
        }
    }

    /// Reports the video's position and its end, and when YouTube shows an error instead.
    private static let watcher = """
    (() => {
      const post = message => window.webkit.messageHandlers.youtube.postMessage(message);
      let watched = null, failed = false;
      setInterval(() => {
        if (!failed && document.querySelector('.ytp-error')) { failed = true; post({ error: true }); }
        const v = document.querySelector('video');
        if (!v) return;
        if (v !== watched) {
          watched = v;
          v.addEventListener('ended', () => post({ ended: true }));
          post({ ready: true });
        }
        post({ time: v.currentTime, duration: v.duration || 0 });
      }, 100);
      // Only the picture: YouTube's own buttons and titles stay hidden.
      const style = document.createElement('style');
      style.textContent = '.ytp-chrome-top, .ytp-chrome-bottom, .ytp-gradient-top, .ytp-gradient-bottom, .ytp-pause-overlay, '
        + '.ytp-large-play-button, .ytp-watermark, .ytp-ce-element, .ytp-endscreen-content { display: none !important; } '
        + 'html, body { background: transparent !important; }';
      document.documentElement.appendChild(style);
    })();
    """

    /// The content controller keeps its handlers alive; this keeps the player from being one of them.
    private final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: WKScriptMessageHandler?
        init(_ target: WKScriptMessageHandler) { self.target = target }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(controller, didReceive: message)
        }
    }

    private struct Surface: NSViewRepresentable {
        let webView: WKWebView

        func makeNSView(context: Context) -> Container {
            let container = Container()
            webView.frame = container.bounds
            webView.autoresizingMask = [.width, .height]
            container.addSubview(webView)
            return container
        }

        func updateNSView(_ view: Container, context: Context) {}

        /// Clicks and drags go to the frame or canvas item underneath.
        final class Container: NSView {
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }
    }
}
