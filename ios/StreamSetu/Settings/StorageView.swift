import SwiftUI

/// Storage use, database checks, diagnostics and resets.
struct StorageView: View {
    @Environment(\.container) private var container
    @Environment(AppState.self) private var state
    @State private var storage = StorageBreakdown()
    @State private var message: String?
    @State private var working = false
    @State private var confirm: Reset?
    @State private var report: URL?

    enum Reset: Identifiable { case history, everything; var id: Self { self } }

    var body: some View {
        List {
            Section("Storage on this device") {
                LabeledContent("Library database", value: bytes(storage.database))
                LabeledContent("Artwork cache", value: bytes(storage.artworkCache))
                LabeledContent("Temporary files", value: bytes(storage.temporary))
                LabeledContent("Total", value: bytes(storage.total))
                Button("Clear Artwork Cache") { run { await container?.artwork.clear(); return "Artwork cache cleared." } }.atlas("control.ios.storage.clearArtwork")
                Button("Clear Temporary Files") { let c = container; run { let n = await Task.detached { c?.maintenance.clearTemporaryFiles().files ?? 0 }.value; return "Removed \(n) temporary files." } }.atlas("control.ios.storage.clearTemp")
            }.glossRow()
            Section("Library maintenance") {
                Button("Optimize Database") { let c = container; run { try await Task.detached { try c?.maintenance.optimizeDatabase().summary ?? "" }.value } }.atlas("control.ios.storage.optimize")
                Button("Check Database Integrity") { let c = container; run { try await Task.detached { () throws -> String in let r = try c?.maintenance.verifyDatabase(); return r?.ok == true ? "The database is healthy (schema v\(r?.schemaVersion ?? 0))." : "Problems found: \(r?.problems.joined(separator: "; ") ?? "")" }.value } }.atlas("control.ios.storage.integrity")
                Button("Rebuild Search Index") { let c = container; run { try await Task.detached { try c?.maintenance.rebuildSearchIndex() }.value; state.catalogVersion += 1; return "Search index rebuilt." } }.atlas("control.ios.storage.rebuildSearch")
            }.glossRow()
            if let message { Section { Text(message).font(.callout) }.glossRow() }
            Section {
                Button("Create Diagnostic Report") { makeReport() }.atlas("control.ios.storage.report")
                if let report { ShareLink(item: report) { Label("Share Report", systemImage: "square.and.arrow.up") } }
            } header: { Text("Diagnostics") } footer: { Text("Passwords, tokens and stream addresses are removed from the report.") }.glossRow()
            Section("Reset") {
                Button("Clear Watch History…", role: .destructive) { confirm = .history }.atlas("control.ios.storage.clearHistory")
                Button("Remove Everything…", role: .destructive) { confirm = .everything }.atlas("control.ios.storage.removeEverything")
            }.glossRow()
        }
        .overlay { if working { ProgressView().controlSize(.large) } }
        .navigationTitle("Storage and Maintenance").atlasScreen("screen.ios.settings.storage").themed("Storage and Maintenance")
        .task { refresh() }
        .confirmationDialog(confirm == .everything ? "Remove everything?" : "Clear watch history?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            if confirm == .everything { Button("Remove Everything", role: .destructive) { let c = container; run { try await Task.detached { try c?.dataReset.removeEverything() }.value; state.reload(); return "Everything was removed." } }.atlas("control.ios.storage.removeEverything") }
            else { Button("Clear History", role: .destructive) { let c = container; run { try await Task.detached { try c?.dataReset.clearViewingHistory() }.value; state.catalogVersion += 1; return "Watch history cleared." } }.atlas("control.ios.storage.clearHistory") }
        } message: { Text(confirmMessage) }
    }

    private var confirmMessage: String {
        if confirm == .everything, let s = container?.dataReset.summary() { return s.removeAllLines.joined(separator: "\n") }
        return "Removes the list of what you watched and your resume points. Favourites and collections stay."
    }

    private func bytes(_ v: Int64) -> String { ByteCountFormatter.string(fromByteCount: v, countStyle: .file) }

    private func refresh() {
        guard let c = container else { return }
        Task { storage = await Task.detached { c.maintenance.storage(artworkCacheBytes: StorageService.shared.cacheSize()) }.value }          // the cache folder is measured off the main thread
    }

    /// Runs a maintenance job and shows its result. The database work itself is handed to a background task by each button, so the screen and its
    /// spinner keep drawing during multi-second jobs (optimise, integrity check, index rebuild, remove everything).
    private func run(_ work: @escaping () async throws -> String) {
        working = true
        Task {
            do { message = try await work() } catch { message = (error as? LocalizedError)?.errorDescription ?? "That didn't work." }
            working = false; refresh()
        }
    }

    private func makeReport() {
        guard let c = container else { return }
        let text = c.diagnostics.report(playback: c.playback.current?.title, engines: ["Apple AVPlayer"])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("StreamSetu-diagnostics.txt")
        do { try text.write(to: url, atomically: true, encoding: .utf8); report = url }
        catch { state.toasts.show("Could not write the report: \(error.localizedDescription)", symbol: "exclamationmark.triangle") }
    }
}
