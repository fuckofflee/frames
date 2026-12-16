import SwiftUI
import FramesCore

/// Every keyboard shortcut in one list, the same as on Windows (Help ▸ Keyboard Shortcuts, ⌘/).
struct ShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss

    private static let groups: [(String, [(String, String)])] = [
        ("General", [
            ("New Project", "⌘N"), ("New Section", "⌘T"), ("New Note", "⌥⌘N"),
            ("Find in All Projects…", "⌘F"), ("Show or Hide Research", "⇧⌘A"), ("Show or Hide Notes", "⇧⌘N"),
            ("Hide or Show Sidebar", "⌃⌘S"), ("Keep Above Other Apps", "⌥⌘P"), ("Choose a layout", "⌘1 … ⌘9"),
            ("Export Section…", "⌘E"), ("Present Storyboard", "⌘↩"), ("Undo", "⌘Z"), ("Redo", "⇧⌘Z"), ("Settings…", "⌘,"),
        ]),
        ("Boards", [
            ("Copy, cut, paste", "⌘C  ⌘X  ⌘V"), ("Select All", "⌘A"), ("Duplicate", "⌘D"),
            ("Group", "⌘G"), ("Ungroup", "⇧⌘G"), ("Delete", "⌫"),
            ("Quick Look at the selected pictures", "Space"),
            ("Move by 1 point, or 10 with Shift", "← ↑ → ↓"), ("Bring to Front", "]"), ("Send to Back", "["),
            ("One layer up or down; hold for the top or bottom", "+  −"), ("Zoom in, out, actual size", "⌘=  ⌘−  ⌘0"),
            ("Show everything", "⇧1"), ("Zoom to the selection", "⇧2"),
            ("Move around the board", "⌥ drag"),
        ]),
        ("Mind Map", [("Add Branch", "⇥"), ("Add Sibling", "↩"), ("Go to the next idea", "← ↑ → ↓")]),
        ("Storyboard", [("Previous or next frame", "←  →"), ("Pick several frames", "⌘-click  ⇧-click"), ("Duplicate", "⌘D"),
                        ("Present from the selected frame", "Space"), ("Delete", "⌫")]),
        ("Notes", [("Link", "⌘K"), ("Blocks: headings, lists, quotes", "/"), ("Bold, italic", "⌘B  ⌘I"),
                   ("Highlight", "⇧⌘H"), ("To-do", "⇧⌘L")]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Keyboard Shortcuts").font(.headline).padding([.horizontal, .top], 20).padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Self.groups, id: \.0) { title, rows in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(LocalizedStringKey(title)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                            ForEach(rows, id: \.0) { label, keys in
                                HStack {
                                    Text(LocalizedStringKey(label)).font(.system(size: 13))
                                    Spacer(minLength: 16)
                                    Text(verbatim: keys).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
            HStack {
                Spacer()
                Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 520, height: 560)
    }
}
