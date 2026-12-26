import Foundation

/// Keeps a few recent backups on this Mac without being asked: when REDDY starts and the last automatic backup is a week old,
/// it writes one (folder order, hidden items, renames, favorites, collections, preferences and playlist names; never passwords)
/// into Application Support/…/Backups and removes all but the newest five.
@MainActor
final class AutoBackupService {
    static let interval: TimeInterval = Retention.autoBackupInterval
    nonisolated static let keep = 5
    private let backup: BackupService
    private let settings: AppSettings
    private let channelPrefs: ChannelPlaybackPrefs
    private let directory: URL
    private let now: () -> Date

    init(backup: BackupService, settings: AppSettings, channelPrefs: ChannelPlaybackPrefs, directory: URL = StorageService.backups, now: @escaping () -> Date = Date.init) {
        self.backup = backup; self.settings = settings; self.channelPrefs = channelPrefs; self.directory = directory; self.now = now
    }

    var isDue: Bool {
        guard settings.autoBackup else { return false }
        guard let last = settings.lastAutoBackup else { return true }
        return now().timeIntervalSince(last) >= Self.interval
    }

    /// Writes a backup if one is due. Returns the file written, or nil.
    @discardableResult
    func runIfDue() -> URL? {
        guard isDue else { return nil }
        return runNow()
    }

    /// The same, with the database reads, the file write and the pruning off the main thread (the weekly backup at launch).
    func runIfDueInBackground() async {
        guard isDue else { return }
        let prefs = settings.snapshot().filter { AppSettings.knownKeys.contains($0.key) }
        let backup = self.backup, channelPrefs = self.channelPrefs, directory = self.directory, stamp = now()
        let written = await Task.detached(priority: .utility) { () -> Bool in
            guard let data = try? backup.export(.standard, preferences: prefs, channelPrefs: channelPrefs) else { return false }
            return Self.write(data, in: directory, at: stamp)
        }.value
        if written { settings.lastAutoBackup = now() }
    }

    private nonisolated static func write(_ data: Data, in directory: URL, at date: Date) -> Bool {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmm"; f.locale = Locale(identifier: "en_US_POSIX")
        let url = directory.appendingPathComponent("StreamSetu-auto-\(f.string(from: date)).json")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch { return false }
        let all = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let mine = all.filter { $0.lastPathComponent.hasPrefix("StreamSetu-auto-") && $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for old in mine.dropFirst(keep) { try? FileManager.default.removeItem(at: old) }
        return true
    }

    @discardableResult
    func runNow() -> URL? {
        guard let data = try? backup.export(.standard, settings: settings, channelPrefs: channelPrefs) else { return nil }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmm"; f.locale = Locale(identifier: "en_US_POSIX")
        let url = directory.appendingPathComponent("StreamSetu-auto-\(f.string(from: now())).json")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch { return nil }
        settings.lastAutoBackup = now()
        prune()
        return url
    }

    /// Newest first.
    func existing() -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return all.filter { $0.lastPathComponent.hasPrefix("StreamSetu-auto-") && $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private func prune() { for old in existing().dropFirst(Self.keep) { try? FileManager.default.removeItem(at: old) } }
}
