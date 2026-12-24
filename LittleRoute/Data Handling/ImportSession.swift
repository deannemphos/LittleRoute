import Foundation

/// A file that was left out, and why in a few words.
struct ImportIssue: Identifiable, Equatable {
    enum Kind { case failed, duplicate }

    let id = UUID()
    let kind: Kind
    let name: String
    let reason: String
    /// The picked file, kept so a duplicate can still replace the copy in the library.
    let source: URL
    /// The `Song.listeningID` a duplicate matched.
    var songID: String?
}

/// One import, from the first file to the moment its results are dismissed.
struct ImportSession: Equatable {
    struct Track: Equatable {
        /// The song's `songName`.
        let name: String
        let fileName: String
        let title: String
        let artist: String
    }

    let total: Int
    /// The library was empty when this began, so its progress takes the whole screen.
    var isFirst = false
    var done = 0
    var added: [Track] = []
    var issues: [ImportIssue] = []
    var isFinished = false

    var progress: Double { total > 0 ? Double(done) / Double(total) : 1 }
}
