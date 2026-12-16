import SwiftUI
import AVFoundation
import FramesCore

/// Shows a stored image, or a video that plays in place.
struct MediaView: View {
    @Environment(LibraryStore.self) private var store
    let asset: AssetRef
    let size: CGSize
    var fill = false
    /// The part of the picture or video to show, in fractions of its size.
    var crop: CGRect?
    /// Pictures: drawn to the box's proportions, even out of shape.
    var stretch = false
    /// Videos start by themselves, without controls: used in presentations.
    var autoplay: Autoplay?

    struct Autoplay: Equatable { var playing: Bool; var muted: Bool }

    var body: some View {
        if asset.isVideo, let autoplay {
            Cropped(crop: crop, size: size) { full in
                AutoVideo(url: store.assets.url(for: asset), asset: asset, size: full, fill: fill, state: autoplay)
            }
            .id(asset.fileName)
        } else if asset.isVideo {
            let url = store.assets.url(for: asset)
            VideoTile(asset: asset, size: size, fill: fill, crop: crop,
                      badge: Duration.seconds(asset.duration ?? 0).formatted(.time(pattern: .minuteSecond))) { Playback(url: url) }
                .id(asset.fileName)
        } else if let video = store.library.info(for: asset).video, let id = YouTube.videoID(from: video) {
            // A YouTube video, shown by its thumbnail until it plays.
            VideoTile(asset: asset, size: size, fill: fill, crop: crop, badge: "YouTube",
                      unavailable: { OfflineCopies.keep(asset, store: store, because: true) }) {
                YouTubePlayback(id: id, start: YouTube.startSeconds(in: video))
            }
            .id(asset.fileName + id)
        } else {
            Cropped(crop: crop, size: size) { full in AssetImage(asset: asset, size: full, fill: fill, stretch: stretch) }
        }
    }
}

/// Shows the whole picture enlarged, then keeps only the chosen part.
private struct Cropped<Content: View>: View {
    let crop: CGRect?
    let size: CGSize
    @ViewBuilder let content: (CGSize) -> Content

    var body: some View {
        if let crop, crop.width > 0, crop.height > 0, crop != CGRect(x: 0, y: 0, width: 1, height: 1) {
            let full = CGSize(width: size.width / crop.width, height: size.height / crop.height)
            content(full)
                .frame(width: full.width, height: full.height)
                .offset(x: -crop.minX * full.width, y: -crop.minY * full.height)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .clipped()
        } else {
            content(size)
        }
    }
}

/// Something a video tile can play: a video file, or a video online.
@MainActor protocol TilePlayer: AnyObject {
    var loops: Bool { get set }
    var muted: Bool { get set }
    var onProgress: ((Double) -> Void)? { get set }
    var onFinish: (() -> Void)? { get set }
    var onUnavailable: (() -> Void)? { get set }
    func play(speed: Float)
    func pause()
    func setSpeed(_ speed: Float, playing: Bool)
    func seek(to fraction: Double)
    /// The frame being shown now.
    func currentFrame() async -> CGImage?
    /// The picture, laid over the poster. It lets clicks through to what is underneath.
    func surface(fill: Bool) -> AnyView
}

/// The frame each playing video tile is showing, by file name, so that
/// colours can be taken from what is on screen rather than the poster.
@MainActor
enum NowShowing {
    private static var frames: [String: () async -> CGImage?] = [:]

    static func set(_ fileName: String, _ frame: (() async -> CGImage?)?) { frames[fileName] = frame }
    static func frame(of fileName: String) async -> CGImage? { await frames[fileName]?() }
}

/// A poster frame with a play button. While playing, hovering shows the speed,
/// looping, sound and a bar to move through the video. Playback stops when the
/// view goes away.
private struct VideoTile: View {
    let asset: AssetRef
    let size: CGSize
    let fill: Bool
    let crop: CGRect?
    /// Shown in a corner while the video isn't being controlled: its length, or where it is from.
    let badge: String
    /// Called when the video can't be played here.
    var unavailable: (() -> Void)?
    let make: () -> TilePlayer

    @State private var playback: TilePlayer?
    @State private var playing = false
    @State private var muted = false
    @State private var loops = true
    @State private var speed: Float = 1
    @State private var progress = 0.0
    @State private var hovering = false

    private static let speeds: [Float] = [1, 2, 0.5]

    var body: some View {
        Cropped(crop: crop, size: size) { full in
            AssetImage(asset: asset, size: full, fill: fill)
                .overlay {
                    if let playback { playback.surface(fill: fill) }
                }
        }
        .frame(width: size.width, height: size.height)
        .overlay {
            if (!playing || hovering) && min(size.width, size.height) >= 56 {
                round(playing ? "pause.fill" : "play.fill", diameter: 40, help: playing ? "Pause" : "Play", action: toggle)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if size.width >= 110 && size.height >= 90 && !showsControls {
                Text(verbatim: badge)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.55), in: Capsule())
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            if showsControls { controls }
        }
        .overlay(alignment: .bottomTrailing) {
            // Too small for every control: only the sound.
            if playing && hovering && !roomForControls && size.width >= 110 {
                round(muted ? "speaker.slash.fill" : "speaker.wave.2.fill", diameter: 24, help: muted ? "Unmute" : "Mute") {
                    muted.toggle()
                    playback?.muted = muted
                }
                .padding(6)
            }
        }
        .onHover { hovering = $0 }
        .onDisappear {
            playback?.pause()
            playback = nil
            playing = false
            NowShowing.set(asset.fileName, nil)
        }
    }

    private var roomForControls: Bool { size.width >= 150 && size.height >= 130 }
    private var showsControls: Bool { hovering && playback != nil && roomForControls }

    private var controls: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                pill(speed == 1 ? "1×" : speed == 2 ? "2×" : "0.5×", help: "Speed: 1×, 2× or 0.5×") {
                    speed = Self.speeds[((Self.speeds.firstIndex(of: speed) ?? 0) + 1) % Self.speeds.count]
                    playback?.setSpeed(speed, playing: playing)
                }
                round("repeat", diameter: 24, help: loops ? "Looping: on" : "Looping: off", dimmed: !loops) {
                    loops.toggle()
                    playback?.loops = loops
                }
                Spacer(minLength: 0)
                round(muted ? "speaker.slash.fill" : "speaker.wave.2.fill", diameter: 24, help: muted ? "Unmute" : "Mute") {
                    muted.toggle()
                    playback?.muted = muted
                }
            }
            Scrubber(progress: progress) { fraction in playback?.seek(to: fraction) }
                .frame(height: 10)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
    }

    private func toggle() {
        if playback == nil {
            let made = make()
            made.onProgress = { progress = $0 }
            made.onFinish = { playing = false }
            made.onUnavailable = { playing = false; unavailable?() }
            NowShowing.set(asset.fileName) { [weak made] in await made?.currentFrame() }
            playback = made
        }
        playing.toggle()
        playback?.muted = muted
        playback?.loops = loops
        if playing { playback?.play(speed: speed) } else { playback?.pause() }
    }

    private func round(_ symbol: String, diameter: CGFloat, help: String, dimmed: Bool = false,
                       action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: diameter * 0.38, weight: .semibold))
                .foregroundStyle(.white.opacity(dimmed ? 0.4 : 1))
                .frame(width: diameter, height: diameter)
                .background(.black.opacity(0.55), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(LocalizedStringKey(help))
        .accessibilityLabel(LocalizedStringKey(help))
    }

    private func pill(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .frame(minWidth: 34, minHeight: 24)
                .background(.black.opacity(0.55), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(LocalizedStringKey(help))
        .accessibilityLabel(LocalizedStringKey(help))
    }
}

/// How far through the video it is. Click or drag along it to move.
private struct Scrubber: View {
    let progress: Double
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3)).frame(height: 3)
                Capsule().fill(.white).frame(width: max(3, geo.size.width * progress), height: 3)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { seek(min(max($0.location.x / max(geo.size.width, 1), 0), 1)) })
        }
        .shadow(color: .black.opacity(0.4), radius: 1)
        .help("Drag to move through the video")
    }
}

private struct AutoVideo: View {
    let url: URL
    let asset: AssetRef
    let size: CGSize
    let fill: Bool
    let state: MediaView.Autoplay
    @State private var playback: LoopingPlayback?

    var body: some View {
        AssetImage(asset: asset, size: size, fill: fill)
            .overlay { if let playback { PlayerSurface(player: playback.player, fill: fill) } }
            .onAppear { playback = LoopingPlayback(url: url); apply() }
            .onChange(of: state) { apply() }
            .onDisappear { playback?.player.pause(); playback = nil }
    }

    private func apply() {
        playback?.player.isMuted = state.muted
        if state.playing { playback?.player.play() } else { playback?.player.pause() }
    }
}

/// Plays a video over and over, without a gap: used in presentations.
private final class LoopingPlayback {
    let player = AVQueuePlayer()
    private let looper: AVPlayerLooper

    init(url: URL) { looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url)) }
}

/// Plays a video at a chosen speed, once or over and over, reporting how far it has got.
@MainActor private final class Playback: TilePlayer {
    let player: AVPlayer
    var loops = true
    var onProgress: ((Double) -> Void)?
    var onFinish: (() -> Void)?
    var onUnavailable: (() -> Void)?
    private var ended: NSObjectProtocol?
    private var ticks: Any?

    init(url: URL) {
        player = AVPlayer(url: url)
        player.actionAtItemEnd = .pause
        // Keeps the sound natural when slowed down or sped up.
        player.currentItem?.audioTimePitchAlgorithm = .timeDomain
        ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem,
                                                       queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reachedEnd() }
        }
        ticks = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, let item = self.player.currentItem, item.duration.isNumeric, item.duration.seconds > 0 else { return }
                self.onProgress?(min(max(time.seconds / item.duration.seconds, 0), 1))
            }
        }
    }

    deinit {
        if let ended { NotificationCenter.default.removeObserver(ended) }
        if let ticks { player.removeTimeObserver(ticks) }
    }

    var muted: Bool {
        get { player.isMuted }
        set { player.isMuted = newValue }
    }

    func play(speed: Float) {
        player.defaultRate = speed
        player.rate = speed
    }

    func pause() { player.pause() }

    func currentFrame() async -> CGImage? {
        guard let asset = player.currentItem?.asset else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try? await generator.image(at: player.currentTime()).image
    }

    func surface(fill: Bool) -> AnyView { AnyView(PlayerSurface(player: player, fill: fill).allowsHitTesting(false)) }

    func setSpeed(_ speed: Float, playing: Bool) {
        player.defaultRate = speed
        if playing { player.rate = speed }
    }

    func seek(to fraction: Double) {
        guard let item = player.currentItem, item.duration.isNumeric else { return }
        player.seek(to: CMTime(seconds: fraction * item.duration.seconds, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        onProgress?(fraction)
    }

    private func reachedEnd() {
        player.seek(to: .zero)
        if loops { player.rate = player.defaultRate } else { onFinish?(); onProgress?(0) }
    }
}

private struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    let fill: Bool

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) {
        view.playerLayer.player = player
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }

    final class Surface: NSView {
        let playerLayer = AVPlayerLayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            playerLayer.masksToBounds = true
            layer = playerLayer
        }

        required init?(coder: NSCoder) { fatalError() }

        /// Clicks and drags go to the frame or canvas item underneath.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
