import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General", appearance = "Appearance", playback = "Playback", library = "Library", privacy = "Privacy", advanced = "Advanced"
    var id: String { rawValue }
    var symbol: String {
        switch self { case .general: "gearshape"; case .appearance: "paintbrush"; case .playback: "play.rectangle"; case .library: "books.vertical"; case .privacy: "hand.raised"; case .advanced: "wrench.and.screwdriver" }
    }
}

/// The Settings window: a sidebar of pages and the chosen page as a column of cards. Every control saves the moment it changes.
struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @State private var tab: SettingsTab = .general
    @State private var library = LibrarySettingsViewModel()
    @State private var advanced = AdvancedSettingsViewModel()

    private func page(_ t: SettingsTab) -> some View {
        Group {
            switch t {
            case .general: GeneralSettingsPage().atlasScreen("screen.settings.general")
            case .appearance: AppearanceSettingsPage().atlasScreen("screen.settings.appearance")
            case .playback: PlaybackSettingsPage().atlasScreen("screen.settings.playback")
            case .library: LibrarySettingsPage(vm: library).atlasScreen("screen.settings.library")
            case .privacy: PrivacySettingsPage().atlasScreen("screen.settings.privacy")
            case .advanced: AdvancedSettingsPage(vm: advanced).atlasScreen("screen.settings.advanced")
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Settings".loc).font(.system(size: 20, weight: .bold)).padding(.horizontal, 8).padding(.bottom, 10).accessibilityAddTraits(.isHeader)
                ForEach(SettingsTab.allCases) { t in SettingsRailRow(tab: t, on: tab == t) { withAnimation(AnimationTokens.standard) { tab = t } } }
                Spacer(minLength: 0)
                // Ask Setu sits in the rail, not over the pages: no label or control of any page can ever be hidden under it.
                if AssistantFeature.isOn {
                    Button { AssistantLauncher.shared.ask("I need help with a setting or a problem. What can you check?"); AssistantLauncher.bringMainWindowForward() } label: { Label("Ask Setu", systemImage: "sparkles").font(.callout).frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered).controlSize(.regular).help("Ask the assistant about a setting, or to diagnose a problem").atlas("screen.assistant")
                }
            }
            .padding(14).frame(width: 206).frame(maxHeight: .infinity)
            .background(LinearGradient(colors: [ColorTokens.sidebar.opacity(0.75), ColorTokens.sidebar.opacity(0.4)], startPoint: .top, endPoint: .bottom))
            Rectangle().fill(ColorTokens.line).frame(width: 1)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    SettingsIconTile(symbol: tab.symbol, size: 38)
                    Text(tab.rawValue.loc).font(.system(size: 24, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                }
                .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 2)
                // Cards scroll up under the title and fade out there, instead of being cut off by a hard edge.
                page(tab).id(tab)
                    .mask(VStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 44); Rectangle() })
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toggleStyle(SettingsSwitchStyle())
        .background(ColorTokens.background.ignoresSafeArea())
        .onAppear { if let t = AtlasNavRequests.shared.takeSettingsTab(), let st = SettingsTab(rawValue: t) { tab = st } }
        .onChange(of: AtlasNavRequests.shared.settingsTab) { _, t in if let t, let st = SettingsTab(rawValue: t) { tab = st; _ = AtlasNavRequests.shared.takeSettingsTab() } }
        .frame(width: 900)
        .frame(minHeight: 560, idealHeight: 780, maxHeight: 940)
        .reddyTheme(settings)
    }
}

/// One page's row in the rail. It reads the accent itself, so it takes the theme the window applies to everything inside it.
private struct SettingsRailRow: View {
    let tab: SettingsTab
    let on: Bool
    let action: () -> Void
    @Environment(\.reddyAccent) private var accent

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            HStack(spacing: 10) {
                SettingsIconTile(symbol: tab.symbol, size: 26, active: on)
                Text(tab.rawValue.loc).font(.system(size: 13, weight: on ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(on ? ColorTokens.textPrimary : ColorTokens.textSecondary)
            .background {
                if on {
                    shape.fill(LinearGradient(colors: [accent.opacity(0.26), accent.opacity(0.09)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(shape.strokeBorder(accent.opacity(0.38), lineWidth: 0.75))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.rawValue).accessibilityAddTraits(on ? .isSelected : [])
    }
}
