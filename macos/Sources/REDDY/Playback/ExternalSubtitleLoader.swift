import Foundation

/// Loads a subtitle file the person chose into the running player, and re-reads it when they pick another text encoding.
/// The file work happens in `SubtitleCopies` (off the main actor); everything here, including the player calls, runs on the main actor, and an answer that comes back after the
/// title or engine changed is dropped. Kept apart from the playback coordinator so it can be tested with a stand-in player.
@MainActor
final class ExternalSubtitleLoader {
    /// A subtitle file as it was read: the original, the UTF-8 copy the engine plays, and the encoding it was read as.
    struct Loaded: Equatable {
        var source: URL
        var copy: URL
        var encoding: SubtitleEncoding
        /// The encoding was chosen from the menu, not guessed.
        var chosen: Bool
        var ambiguous: Bool
    }

    /// What the loader needs from the player side.
    struct Host {
        var supported: () -> Bool
        /// Changes whenever a new playback starts.
        var session: () -> Int
        var hint: () -> String?
        var add: (URL) -> Bool
        var reload: (URL) -> Bool
        var refreshTracks: () -> Void
    }

    private(set) var current: Loaded? { didSet { if current != oldValue { onChange?(current) } } }
    var onChange: ((Loaded?) -> Void)?
    /// A sentence for the person when a file could not be loaded for a reason they can act on (too large, unreadable).
    var onNotice: ((String?) -> Void)?

    private let host: Host
    private let store: SubtitleCopies
    /// How long the player gets to list the new track before the track list is read again.
    private let settle: UInt64
    private var loads: [UUID: Task<Void, Never>] = [:]
    private var pick: Task<Void, Never>?
    private var pickCount = 0

    init(host: Host, store: SubtitleCopies = .shared, settleNanoseconds: UInt64 = 300_000_000) {
        self.host = host; self.store = store; settle = settleNanoseconds
    }

    /// Number of reads still running (for tests).
    var pending: Int { loads.count + (pick == nil ? 0 : 1) }

    /// Starts loading `url`. Returns false when the player cannot take subtitle files; otherwise `completion` is called once with whether the player took the file.
    @discardableResult
    func load(_ url: URL, completion: ((Bool) -> Void)? = nil) -> Bool {
        guard host.supported() else { return false }
        let session = host.session(), hint = host.hint(), id = UUID()
        loads[id] = Task { @MainActor [weak self, store] in
            let outcome = await store.prepare(source: url, forced: nil, hint: hint)
            guard let self else { completion?(false); return }
            defer { self.loads[id] = nil }
            guard !Task.isCancelled, session == self.host.session() else { completion?(false); return }          // another title started meanwhile
            switch outcome {
            case .unreadable: self.onNotice?("That subtitle file could not be read."); completion?(false); return
            case .tooLarge(let bytes):
                self.onNotice?("That subtitle file is \(bytes / 1_000_000) MB. Text subtitles up to \(SubtitleCopies.maxBytes / 1_000_000) MB can be loaded.")
                completion?(false); return
            default: break
            }
            self.onNotice?(nil)
            var toLoad = url
            var loaded: Loaded?
            if case .text(let copy, let result) = outcome {
                toLoad = copy
                loaded = Loaded(source: url, copy: copy, encoding: result.encoding, chosen: false, ambiguous: result.ambiguous)
            }
            // The same file again: the copy path is the same, so the track already in the player is read anew instead of listing the file twice.
            let ok: Bool
            if let loaded, let have = self.current, have.source == url, self.host.reload(loaded.copy) { ok = true } else { ok = self.host.add(toLoad) }
            if ok { self.current = loaded; try? await Task.sleep(nanoseconds: self.settle); if session == self.host.session() { self.host.refreshTracks() } }
            completion?(ok)
        }
        return true
    }

    /// Reads the loaded file again as `encoding` (nil: work it out again). A newer pick replaces an older one still being read.
    func setEncoding(_ encoding: SubtitleEncoding?) {
        guard let have = current else { return }
        pick?.cancel()
        let session = host.session(), hint = host.hint()
        pickCount += 1
        let number = pickCount
        pick = Task { @MainActor [weak self, store] in
            guard case .text(let copy, let result) = await store.prepare(source: have.source, forced: encoding, hint: hint) else { self?.finishPick(number); return }
            guard let self, !Task.isCancelled, number == self.pickCount, session == self.host.session(), self.current?.source == have.source else { self?.finishPick(number); return }
            defer { self.finishPick(number) }
            guard self.host.reload(copy) else {
                // A failed reload can leave the player without the track. The earlier reading is written back and added again, so the file, the player and the menu agree.
                guard case .text(let earlier, _) = await store.prepare(source: have.source, forced: have.chosen ? have.encoding : nil, hint: hint),
                      !Task.isCancelled, number == self.pickCount, session == self.host.session() else { return }
                if !self.host.add(earlier) { self.current = nil }
                self.host.refreshTracks()
                return
            }
            self.current = Loaded(source: have.source, copy: copy, encoding: result.encoding, chosen: encoding != nil, ambiguous: result.ambiguous)
            try? await Task.sleep(nanoseconds: self.settle)
            if session == self.host.session() { self.host.refreshTracks() }
        }
    }

    private func finishPick(_ number: Int) { if number == pickCount { pick = nil } }

    /// Forgets the loaded file and stops reads that are still running (a new title starts, the engine changes).
    func clear() {
        for t in loads.values { t.cancel() }
        loads = [:]
        pick?.cancel(); pick = nil
        current = nil
    }

    /// Waits until nothing is running (for tests).
    func settled() async {
        while pending > 0 { try? await Task.sleep(nanoseconds: 2_000_000) }
    }
}
