import SwiftUI
import FramesCore

/// A side panel for browsing Are.na channels and pulling blocks into a board.
struct ArenaPanel: View {
    let project: Project
    private let session = ArenaSession.shared

    @AppStorage("arenaShowsWebsite") private var showsWebsite = true
    @State private var path: [ArenaChannel] = []
    @State private var linked: String?
    @State private var link = ""
    @State private var linkError: String?

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $showsWebsite) {
                Text("Website").tag(true)
                Text("Channels").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            if showsWebsite {
                SiteView(site: SiteRef.arena, project: project)
            } else if let slug = linked ?? path.last?.slug {
                header(path.last?.title ?? slug)
                ChannelContents(slug: slug, project: project) { channel in
                    if let linked { path = [ArenaChannel(id: 0, slug: linked, title: linked)]; self.linked = nil }
                    path.append(channel)
                }
                .id(slug)
            } else {
                home
            }
        }
        .task { await session.restore() }
        .onChange(of: session.user) { path = []; linked = nil }
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Paste a channel link", text: $link)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if let slug = ArenaClient.slug(from: link) {
                        linked = slug
                        link = ""
                        linkError = nil
                    } else {
                        linkError = "Paste a link like are.na/name/channel."
                    }
                }
            if let linkError { Text(linkError).font(.caption).foregroundStyle(.red) }
            if let user = session.user {
                OwnChannels(userID: user.id) { path = [$0] }
                    .id(user.id)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(session.busy ? "Connecting…" : "Connect your account to see your channels. Public channels work from a link.")
                        .foregroundStyle(.secondary)
                    SettingsLink { Text("Connect in Settings") }
                    if let problem = session.problem { Text(problem).font(.caption).foregroundStyle(.red) }
                }
                .font(.system(size: 12))
                Spacer()
            }
        }
        .padding(12)
    }

    private func header(_ title: String) -> some View {
        HStack(spacing: 8) {
            Button {
                if linked != nil { linked = nil } else { path.removeLast() }
            } label: {
                Image(systemName: "chevron.left").frame(width: 20, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Back")
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// Loads a paged list, one page at a time.
@MainActor @Observable
private final class Pager<Item: Decodable & Identifiable & Sendable> {
    var items: [Item] = []
    var next: Int? = 1
    var loading = false
    var problem: String?

    func more(_ fetch: (Int) async throws -> ArenaPage<Item>) async {
        guard let page = next, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let result = try await fetch(page)
            let known = Set(items.map(\.id))
            items += result.items.filter { !known.contains($0.id) }
            next = result.nextPage
            problem = nil
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }
}

private struct PagerFooter: View {
    let loading: Bool
    let problem: String?
    let hasMore: Bool
    let isEmpty: Bool
    let more: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Try Again", action: more)
            } else if loading {
                ProgressView().controlSize(.small)
            } else if hasMore {
                Button("Load More", action: more)
            } else if isEmpty {
                Text("Nothing here").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}

private struct OwnChannels: View {
    let userID: Int
    let open: (ArenaChannel) -> Void
    @State private var pager = Pager<ArenaChannel>()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(pager.items) { channel in
                    Button { open(channel) } label: {
                        HStack {
                            Text(channel.title).lineLimit(1)
                            Spacer()
                            Text(channel.counts?.contents.map(String.init) ?? "").foregroundStyle(.tertiary)
                        }
                        .font(.system(size: 12))
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().opacity(0.5)
                }
                PagerFooter(loading: pager.loading, problem: pager.problem, hasMore: pager.next != nil,
                            isEmpty: pager.items.isEmpty) { Task { await load() } }
            }
            .background(OverlayScrollers())
        }
        .task { await load() }
    }

    private func load() async {
        let client = ArenaSession.shared.client
        await pager.more { try await client.channels(of: userID, page: $0) }
    }
}

private struct ChannelContents: View {
    let slug: String
    let project: Project
    let open: (ArenaChannel) -> Void
    @State private var pager = Pager<ArenaEntry>()

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                ForEach(pager.items) { entry in
                    switch entry {
                    case .block(let block):
                        BlockTile(block: block, project: project)
                    case .channel(let channel):
                        Button { open(channel) } label: {
                            Label(channel.title, systemImage: "folder")
                                .font(.system(size: 11))
                                .lineLimit(3)
                                .padding(8)
                                .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96)
                                .background(Theme.placeholder)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 12)
            .background(OverlayScrollers())
            PagerFooter(loading: pager.loading, problem: pager.problem, hasMore: pager.next != nil,
                        isEmpty: pager.items.isEmpty) { Task { await load() } }
        }
        .task { await load() }
    }

    private func load() async {
        await ArenaSession.shared.restore()
        let client = ArenaSession.shared.client
        await pager.more { try await client.contents(of: slug, page: $0) }
    }
}

private struct BlockTile: View {
    @Environment(LibraryStore.self) private var store
    let block: ArenaBlock
    let project: Project

    @State private var hovering = false
    @State private var adding = false

    /// Text can only go on a moodboard.
    private var usable: ArenaBlock.Media? {
        if case .text = block.media, AreaStore.shared.addTarget(in: project).isStoryboard { return nil }
        return block.media
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96)
            .background(Theme.placeholder)
            .clipped()
            .contentShape(Rectangle())
            .opacity(usable == nil ? 0.4 : 1)
            .overlay(alignment: .topTrailing) {
                if adding {
                    ProgressView().controlSize(.small).padding(4)
                } else if hovering, usable != nil {
                    Button(action: add) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(.black.opacity(0.6), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(4)
                    .help("Add to \(AreaStore.shared.addTarget(in: project).name)")
                }
            }
            .overlay(alignment: .bottomLeading) {
                if case .video = block.media {
                    Image(systemName: "play.fill").font(.system(size: 9)).foregroundStyle(.white)
                        .padding(5).background(.black.opacity(0.55), in: Circle()).padding(4)
                }
            }
            .onHover { hovering = $0 }
            .modifier(Draggable(block: usable == nil ? nil : block))
            .help(block.title ?? block.type)
    }

    @ViewBuilder private var content: some View {
        if case .text(let string) = block.media {
            Text(string).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(6).padding(6)
        } else if let url = block.thumbnail {
            Color.clear.overlay {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
            }
        } else {
            Text(block.title ?? block.type).font(.system(size: 10)).foregroundStyle(.secondary).padding(6)
        }
    }

    private func add() {
        guard usable != nil else { return }
        adding = true
        Task {
            defer { adding = false }
            do { try await ArenaImport.add(block, to: AreaStore.shared.addTarget(in: project), in: project.id, store: store) }
            catch { store.warning = error.localizedDescription }
        }
    }

    private struct Draggable: ViewModifier {
        let block: ArenaBlock?

        func body(content: Content) -> some View {
            switch block?.media {
            case .image, .video: content.onDrag { ArenaDrag.dragProvider(for: block!) }
            default: content
            }
        }
    }
}
