import SwiftUI
import FramesCore

/// The Notes area: the project's notes, written in Markdown, linking to anything on its boards.
struct NotesArea: View {
    let project: Project

    var body: some View {
        NotesView(project: project)
    }
}
