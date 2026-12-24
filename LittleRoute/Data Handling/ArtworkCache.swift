import UIKit
import os

/// Decoded covers in memory and small ones on disk, so scrolling never reopens an audio file.
final class ArtworkCache: @unchecked Sendable {
    static let shared = ArtworkCache(folder: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Artwork", isDirectory: true))

    private static let largestOnDisk = 300

    /// The size and date tell apart two files that had the same name at different times.
    struct Key {
        let fileName: String
        let stamp: String
        let pixels: Int

        init?(url: URL, pixels: Int) {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize, let modified = values.contentModificationDate else { return nil }
            fileName = url.lastPathComponent
            stamp = "\(size)-\(Int(modified.timeIntervalSince1970 * 1_000))"
            self.pixels = pixels
        }

        fileprivate var name: NSString { "\(fileName)/\(stamp)-\(pixels)" as NSString }
    }

    /// Without an image, the file was read and has no cover.
    final class Entry {
        let image: UIImage?
        init(image: UIImage?) { self.image = image }
    }

    private let memory = NSCache<NSString, Entry>()
    private let folder: URL

    init(folder: URL, memoryLimit: Int = 32 * 1_024 * 1_024) {
        self.folder = folder
        memory.totalCostLimit = memoryLimit
    }

    func entry(for key: Key) -> Entry? {
        if let entry = memory.object(forKey: key.name) { return entry }
        let entry: Entry
        if FileManager.default.fileExists(atPath: noCover(key).path) {
            entry = Entry(image: nil)
        } else if key.pixels <= Self.largestOnDisk, let data = try? Data(contentsOf: thumbnail(key)),
                  let image = UIImage(data: data)?.preparingForDisplay() {
            entry = Entry(image: image)
        } else {
            return nil
        }
        remember(entry, for: key)
        return entry
    }

    func store(_ image: UIImage?, for key: Key) {
        remember(Entry(image: image), for: key)
        guard image == nil || key.pixels <= Self.largestOnDisk else { return }
        let file = image == nil ? noCover(key) : thumbnail(key)
        guard let data = image == nil ? Data() : image?.jpegData(compressionQuality: 0.85) else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            Log.library.debug("Cover thumbnail not saved")
        }
    }

    func forget(_ fileName: String) {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(fileName, isDirectory: true))
    }

    private func remember(_ entry: Entry, for key: Key) {
        let cost = entry.image?.cgImage.map { $0.bytesPerRow * $0.height } ?? 64
        memory.setObject(entry, forKey: key.name, cost: cost)
    }

    private func thumbnail(_ key: Key) -> URL {
        folder.appendingPathComponent(key.fileName, isDirectory: true).appendingPathComponent("\(key.stamp)-\(key.pixels).jpg")
    }

    private func noCover(_ key: Key) -> URL {
        folder.appendingPathComponent(key.fileName, isDirectory: true).appendingPathComponent("\(key.stamp).none")
    }
}
