import SwiftUI
import FramesCore

/// Where an import is: downloading, then stored in the library (JPEG XL for pictures, when that
/// setting is on), then done.
enum ImportStage: Equatable, Sendable {
    case waiting
    /// Bytes received and the total, -1 when the server doesn't say.
    case downloading(Int64, Int64)
    /// A streamed video being fetched and saved whole (yt-dlp).
    case fetchingVideo
    /// The size of what arrived, being stored.
    case storing(Int64, video: Bool, compressing: Bool)
    /// The size it is stored at.
    case stored(Int64)
}

typealias ImportReport = @Sendable (ImportStage) -> Void

/// Imports on their way to a board: each shows as a frame where it will land, so adding from the
/// browser answers at once.
@MainActor @Observable
final class ImportProgress {
    static let shared = ImportProgress()

    struct Pending: Identifiable, Equatable {
        let id: UUID
        let section: UUID
        let frame: CGRect
        var stage: ImportStage
    }

    private(set) var items: [Pending] = []

    func items(in section: UUID) -> [Pending] { items.filter { $0.section == section } }

    func start(section: UUID, frame: CGRect) -> UUID {
        let id = UUID()
        withAnimation(.snappy(duration: 0.22)) { items.append(Pending(id: id, section: section, frame: frame, stage: .waiting)) }
        return id
    }

    func update(_ id: UUID, _ stage: ImportStage) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].stage != stage else { return }
        // A download reported out of order never goes back.
        if case .downloading = stage, case .storing = items[i].stage { return }
        if case .downloading = stage, case .stored = items[i].stage { return }
        // Nor goes back to zero: a later try of the same file starts again silently.
        if case .downloading(let got, let total) = stage, case .downloading(let before, let was) = items[i].stage,
           total == was, got < before { return }
        items[i].stage = stage
    }

    func finish(_ id: UUID) {
        withAnimation(.snappy(duration: 0.22)) { items.removeAll { $0.id == id } }
    }
}

/// The frame of something still arriving: a ring for the download, then what is being done with it.
struct PendingImportView: View {
    let stage: ImportStage
    @Environment(\.accent) private var accent

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.background.opacity(0.85))
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Theme.hairline, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            VStack(spacing: 8) {
                ring
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .contentTransition(.numericText())
            }
            .padding(8)
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder private var ring: some View {
        if let fraction {
            ZStack {
                Circle().stroke(Theme.hairline, lineWidth: 3)
                Circle().trim(from: 0, to: fraction).stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.12), value: fraction)
            }
            .frame(width: 22, height: 22)
        } else if case .stored = stage {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(accent)
        } else {
            ProgressView().controlSize(.small)
        }
    }

    private var fraction: Double? {
        guard case .downloading(let got, let total) = stage, total > 0 else { return nil }
        return min(1, Double(got) / Double(total))
    }

    private var label: String {
        switch stage {
        case .waiting:
            return String(localized: "Connecting…")
        case .fetchingVideo:
            return String(localized: "Downloading a copy of the video…")
        case .downloading(let got, let total):
            return total > 0 ? "\(Self.size(got)) / \(Self.size(total))" : Self.size(got)
        case .storing(let size, _, let compressing):
            return compressing ? "\(Self.size(size)) → " + String(localized: "Compressing to JPEG XL…")
                               : String(localized: "Importing…")
        case .stored(let size):
            return Self.size(size)
        }
    }

    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
