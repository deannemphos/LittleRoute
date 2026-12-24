import SwiftUI

struct SongRow: View {
    let song: Song
    var isCurrent = false
    var isPlaying = false
    var showsContexts = false
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ListRow(title: song.title, detail: song.artist ?? "Unknown artist") {
            Cover(song: song, size: Size.hit, spinning: isCurrent && isPlaying)
        } trailing: {
            if !typeSize.isAccessibilitySize {
                HStack(spacing: Space.m) {
                    if showsContexts {
                        HStack(spacing: -3) {
                            ForEach(song.taggedContexts.prefix(5), id: \.self) { context in
                                Circle().fill(context.palette[keyPath: context.palette.fill(on: palette)])
                                    .frame(width: 12, height: 12)
                            }
                        }
                    }
                    if let length {
                        Text(length.formatted(.time(pattern: length < .seconds(3_600) ? .minuteSecond : .hourMinuteSecond)))
                            .type(.time).modifier(SubInk())
                    }
                }
                .fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(song.title), \(song.artist ?? "Unknown artist")")
        .accessibilityValue(spokenValue)
    }

    private var length: Duration? { song.duration.map { .seconds($0.rounded()) } }

    private var spokenValue: String {
        var parts = isCurrent ? [isPlaying ? "Now playing" : "Current song"] : []
        if let length {
            parts.append(length.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide)))
        }
        if showsContexts {
            let names = song.taggedContexts.map(\.displayName)
            parts.append(names.isEmpty ? "No contexts" : names.formatted())
        }
        return parts.joined(separator: ", ")
    }
}

/// A 44pt mark, two lines of text, and whatever sits at the far edge.
struct ListRow<Mark: View, Trailing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let mark: Mark
    @ViewBuilder let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: Space.m) {
            mark
            VStack(alignment: .leading, spacing: 0) {
                Text(title).type(.label)
                Text(detail).type(.sub).modifier(SubInk())
            }
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }
}
