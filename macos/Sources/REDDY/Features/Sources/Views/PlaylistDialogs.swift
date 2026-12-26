import SwiftUI

struct AddPlaylistDialog: View {
    @Environment(AppState.self) private var state
    @Environment(AppRouter.self) private var router

    var body: some View {
        GeometryReader { geo in
            // The dialog never grows past the window: the tiles or fields scroll, while the buttons stay pinned and visible.
            // 300 covers the margin around the dialog, its title bar and the pinned buttons with the legal line.
            ReddyDialog(title: "Add playlist", width: 560, onClose: { router.modal = nil }) {
                AddSourceForm(scrollHeight: max(200, geo.size.height - 300)) { added in
                    state.reload()
                    state.playlistAdded(added.id)
                    router.modal = nil
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .startMotionGate()
    }
}

struct AboutDialog: View {
    @Environment(AppRouter.self) private var router
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }
    private var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0" }

    var body: some View {
        ReddyDialog(title: "About StreamSetu", width: 420, onClose: { router.modal = nil }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    BrandIcon(size: 72)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("StreamSetu").font(Typography.rowMedium)
                        Text("Version \(version) (\(build))").font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
                        Text(AppLinks.copyright).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
                    }
                    Spacer()
                }
                .padding(.bottom, 4)
                Text("StreamSetu is a player. It does not include, sell or link to any channels, movies or series — it plays the playlists and logins you add yourself.")
                    .font(Typography.row).foregroundStyle(ColorTokens.textSecondary).fixedSize(horizontal: false, vertical: true)
                Divider().overlay(ColorTokens.line)
                Label("Your library, history and favorites are stored only on this Mac.", systemImage: "internaldrive")
                Label("Logins are kept in your Keychain. Nothing is sent to us unless you choose to share a playback log when a stream fails (Settings → Send Feedback).", systemImage: "lock.shield")
                Label("Formats AVPlayer can't play (such as MKV) use the bundled libmpv engine (GPL).", systemImage: "play.rectangle")
                HStack(spacing: 14) {
                    Link("Website", destination: AppLinks.home)
                    Link("Support", destination: AppLinks.support)
                    Link("Privacy", destination: AppLinks.privacy)
                    Link("Release Notes", destination: AppLinks.releaseNotes)
                }
            }
            .font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
        }
    }
}
