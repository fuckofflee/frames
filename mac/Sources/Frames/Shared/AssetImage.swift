import SwiftUI
import ImageIO
import FramesCore

/// Shows a stored image at roughly the resolution it is displayed, decoding off
/// the main thread. The image always keeps its proportions.
struct AssetImage: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.displayScale) private var displayScale

    let asset: AssetRef
    let size: CGSize
    var fill = false
    /// Drawn to the box's own proportions, pulled out of shape if they differ.
    var stretch = false

    @State private var loaded: (name: String, image: CGImage)?
    /// Bumped when the full picture behind a preview arrives, to decode again.
    @State private var generation = 0

    private var bucket: Int {
        // When filling, the image can overflow the box along one axis.
        let box = size.width / max(size.height, 1)
        let long: CGFloat
        if fill || stretch {
            let width = max(size.width, size.height * asset.aspectRatio)
            long = max(width, width / asset.aspectRatio)
        } else {
            long = asset.aspectRatio > box
                ? max(size.width, size.width / asset.aspectRatio)
                : max(size.height, size.height * asset.aspectRatio)
        }
        return ThumbnailCache.bucket(for: long * displayScale)
    }

    /// The box's own proportions, which a stretched picture takes.
    private var boxRatio: CGFloat { size.width / max(size.height, 1) }

    private var isGIF: Bool { asset.fileName.lowercased().hasSuffix(".gif") }

    var body: some View {
        let image = store.thumbnails.cached(asset, bucket: bucket)
            ?? (loaded?.name == asset.fileName ? loaded?.image : nil)
        Color.clear
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        // GIFs are pixel art more often than not: enlarged without smoothing.
                        .interpolation(isGIF ? .none : .high)
                        .aspectRatio(stretch ? boxRatio : nil, contentMode: fill || stretch ? .fill : .fit)
                        // A GIF moves: played in its place. The still stays only for its size, hidden,
                        // or it would show through the transparent parts of later frames.
                        .opacity(isGIF ? 0 : 1)
                        .overlay {
                            if isGIF {
                                AnimatedPicture(url: store.assets.url(for: asset))
                                    .aspectRatio(stretch ? boxRatio : asset.aspectRatio, contentMode: fill || stretch ? .fill : .fit)
                            }
                        }
                } else {
                    Theme.placeholder
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .contentShape(Rectangle())
            .onReceive(NotificationCenter.default.publisher(for: OriginalCache.didArrive)) { note in
                guard note.object as? String == asset.fileName else { return }
                store.thumbnails.forget(asset.fileName)
                generation += 1
            }
            .task(id: "\(asset.fileName)@\(bucket)#\(generation)") {
                let (cache, asset, bucket) = (store.thumbnails, asset, bucket)
                let result = await Task.detached(priority: .userInitiated) {
                    cache.image(asset, bucket: bucket)
                }.value
                if let result { loaded = (asset.fileName, result) }
            }
    }
}

/// A moving picture, such as a GIF, played in a loop at its own frame timings. Enlarged to the
/// nearest pixel, as pixel art wants. Clicks go through it to the board.
struct AnimatedPicture: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PictureView { PictureView(url: url) }
    func updateNSView(_ view: PictureView, context: Context) {}

    final class PictureView: NSView {
        private var frames: [(image: CGImage, seconds: Double)] = []
        private var index = 0
        private var timer: Timer?

        init(url: URL) {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.contentsGravity = .resize
            layer?.magnificationFilter = .nearest
            layer?.minificationFilter = .trilinear
            Task { [weak self] in
                let frames = await Task.detached(priority: .userInitiated) { Self.decode(url) }.value
                guard let self else { return }
                self.frames = frames
                self.layer?.contents = frames.first?.image
                self.play()
            }
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { timer?.invalidate(); timer = nil } else { play() }
        }

        private func play() {
            guard timer == nil, window != nil, frames.count > 1 else { return }
            timer = Timer.scheduledTimer(withTimeInterval: frames[index].seconds, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.timer = nil
                    self.index = (self.index + 1) % self.frames.count
                    self.layer?.contents = self.frames[self.index].image
                    self.play()
                }
            }
        }

        private nonisolated static func decode(_ url: URL) -> [(image: CGImage, seconds: Double)] {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return [] }
            return (0..<CGImageSourceGetCount(source)).compactMap { i in
                guard let image = CGImageSourceCreateImageAtIndex(source, i, nil) else { return nil }
                let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
                let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                    ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
                // Browsers play very short delays at a tenth of a second.
                return (image, delay < 0.011 ? 0.1 : delay)
            }
        }
    }
}
