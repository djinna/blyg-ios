import Foundation

/// A file in the temporary folder that goes when the last thing using it does: a clip removed from a draft, or a
/// composer closed mid-upload, needs no clearing up of its own.
nonisolated final class TemporaryFile: Sendable, Equatable {
    let url: URL

    init(extension ext: String) {
        url = FileManager.default.temporaryDirectory.appending(path: "clip-\(UUID().uuidString).\(ext)")
    }

    /// A copy of a file that's only lent, like the ones the photo picker and the share sheet hand over.
    convenience init(copying lent: URL) throws {
        self.init(extension: lent.pathExtension.isEmpty ? "mov" : lent.pathExtension)
        try FileManager.default.copyItem(at: lent, to: url)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    /// Measured each time: a URL remembers the size it was first asked for.
    var byteCount: Int { (try? URL(filePath: url.path(percentEncoded: false)).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }

    static func == (a: TemporaryFile, b: TemporaryFile) -> Bool { a.url == b.url }
}
