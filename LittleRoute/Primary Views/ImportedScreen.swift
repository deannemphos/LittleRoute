import SwiftUI
import SwiftData

/// What came in, what did not, and where to go next.
struct ImportedScreen: View {
    @Binding var path: [Route]
    private let audio = AudioPlayerManager.shared
    @Environment(\.musicPicker) private var musicPicker
    @Environment(\.modelContext) private var modelContext
    @Query private var library: [Song]
    @State private var suggestions = ContextSuggestions()

    var body: some View {
        let session = audio.importSession
        let added = songs(in: session)
        VStack(spacing: 0) {
            ScreenHeader(title: added.isEmpty ? "None added" : "\(added.count) added", onBack: close)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(session?.issues ?? []) { issue($0) }
                    ForEach(added) { SongRow(song: $0) }
                }
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.s)
            }
            .scrollIndicators(.hidden)
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 36)
                }
            }
            SquareRow {
                if added.isEmpty {
                    ActionSquare(icon: .add, label: "Choose other files", primary: true) {
                        close()
                        musicPicker.open()
                    }
                    .squareSpan(3)
                } else {
                    ActionSquare(icon: .play, label: "Play these songs") { play(added) }
                    ActionSquare(icon: .contexts, label: "Choose contexts for these songs", primary: true) {
                        path = [.library, .contexts(added.map(\.persistentModelID), selected: true)]
                    }
                    .squareSpan(2)
                }
            }
            .frame(maxWidth: Size.content)
            .padding(.horizontal, Space.margin)
            .padding(.top, Space.s)
            .padding(.bottom, 56)
        }
        .screen(.paper)
        .task(id: added.count) { await suggestions.find(for: added, in: audio.musicDirectory) }
        .onDisappear(perform: audio.clearImportSession)
    }

    private func songs(in session: ImportSession?) -> [Song] {
        let byName = Dictionary(library.map { ($0.songName, $0) }, uniquingKeysWith: { first, _ in first })
        return session?.added.compactMap { byName[$0.name] } ?? []
    }

    private func issue(_ issue: ImportIssue) -> some View {
        ListRow(title: issue.name, detail: issue.reason) {
            Icon(issue.kind == .duplicate ? .check : .close, size: 20)
                .frame(width: Size.hit, height: Size.hit)
                .surface(in: Circle())
        } trailing: {
            if issue.kind == .duplicate {
                IconButton(icon: .replace, label: "Replace \(issue.name)") {
                    Task { await audio.replaceDuplicate(issue, modelContext: modelContext) }
                }
                .disabled(audio.isImporting)
                .padding(.trailing, -Space.gutter)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func close() {
        if !path.isEmpty { path.removeLast() }
    }

    private func play(_ added: [Song]) {
        guard let first = added.first else { return }
        ContextHold.hold()
        audio.playFromLibrary(first, songs: added)
        path = []
    }
}
