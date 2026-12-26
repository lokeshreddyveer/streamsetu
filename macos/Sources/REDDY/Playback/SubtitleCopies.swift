import Foundation

/// Reads a subtitle file, works out its encoding and writes the clean UTF-8 copy the player loads, away from the main thread.
/// One request runs at a time (this is an actor), a request that was cancelled while waiting does nothing, and the files it keeps are bounded: one folder per source file, none older than a week.
actor SubtitleCopies {
    static let shared = SubtitleCopies()

    enum Outcome: Sendable, Equatable {
        /// A text subtitle, converted: load `url` instead of the original.
        case text(url: URL, result: SubtitleText.Result)
        /// A picture format (VobSub, .sup), a file that is too big or cannot be read, or nothing to do: hand the original to the player as it is.
        case passthrough
        /// A text subtitle bigger than `maxBytes`: it is neither converted nor handed to the player (it could show garbled text), and the person is told.
        case tooLarge(bytes: Int)
        /// The file could not be read (missing, no permission, not yet downloaded): there is nothing to hand to the player.
        case unreadable
    }

    /// The largest text subtitle converted here (a 10 MB UTF-16 file decodes in about 0.3 s). A bigger text file is refused with a message, never truncated.
    /// Memory is bounded: the file is mapped, and one request runs at a time, so the peak is a few times this size once.
    /// Measured peak (debug build): a 31 MB Windows-1251 file adds about 115 MB while it is converted, a 10 MB one under 30 MB. The iPhone gets a smaller limit.
    #if os(iOS)
    static let maxBytes = 16_000_000
    #else
    static let maxBytes = 32_000_000
    #endif
    /// How long an unused copy is kept.
    static let keepDays = 7

    private let root: URL
    /// Copies made since the app started. They may be in use by a player, so they are never pruned, whatever their age.
    private var madeThisRun: Set<String> = []
    init(root: URL = StorageService.caches.appendingPathComponent("subtitles", isDirectory: true)) { self.root = root }

    /// `forced` is the encoding the person picked (nil: detect). The original file is only ever read.
    func prepare(source: URL, forced: SubtitleEncoding?, hint: String?) -> Outcome {
        guard !Task.isCancelled, SubtitleText.isTextFile(source) else { return .passthrough }
        guard let size = try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return .unreadable }
        guard size <= Self.maxBytes else { return .tooLarge(bytes: size) }
        guard let data = try? Data(contentsOf: source, options: .mappedIfSafe) else { return .unreadable }
        guard !Task.isCancelled else { return .passthrough }
        let result = autoreleasepool { SubtitleText.decode(data, forced: forced, hint: hint) }
        guard !Task.isCancelled else { return .passthrough }
        let name = Self.folderName(for: source)
        let dir = root.appendingPathComponent(name, isDirectory: true)
        let out = dir.appendingPathComponent(source.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var text = result.text            // written straight from its own storage, without a second copy
            try text.withUTF8 { try Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: $0.baseAddress ?? UnsafePointer(bitPattern: 1)!), count: $0.count, deallocator: .none).write(to: out, options: .atomic) }
        } catch { return .passthrough }
        madeThisRun.insert(name)
        prune()
        // Only what the caller needs is returned: the converted text itself stays in the file, not in memory.
        return .text(url: out, result: SubtitleText.Result(text: "", encoding: result.encoding, ambiguous: result.ambiguous, damaged: result.damaged))
    }

    /// A folder per source file, named from its path, so two files with the same name in different places never share a copy.
    static func folderName(for source: URL) -> String {
        String(source.standardizedFileURL.path.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }, radix: 16)
    }

    private func prune() {
        let cutoff = Date().addingTimeInterval(-Double(Self.keepDays) * 86_400)
        guard let items = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for item in items where !madeThisRun.contains(item.lastPathComponent) {
            if let m = try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, m < cutoff { try? FileManager.default.removeItem(at: item) }
        }
    }
}
