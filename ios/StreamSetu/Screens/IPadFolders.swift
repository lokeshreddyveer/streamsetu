import SwiftUI

/// The iPad's folder column, beside the content: the folders (categories) of Movies, Series or Live TV. Choosing one changes the content next to it; nothing is pushed.
struct IPadFolderColumn: View {
    let title: String
    let categories: [CatalogCategory]
    @Binding var selection: String?
    @Environment(\.container) private var container
    @State private var lockedPick: String?

    var body: some View {
        List {
            row(id: nil, name: "All", locked: false)
            ForEach(categories) { cat in row(id: cat.id, name: cat.name, locked: container?.parental.isLocked(cat.id) == true) }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(ColorTokens.surface)
        .safeAreaInset(edge: .top, spacing: 0) {
            Text(title).font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 12).background(ColorTokens.surface)
        }
        .sheet(isPresented: Binding(get: { lockedPick != nil }, set: { if !$0 { lockedPick = nil } })) { UnlockSheet { selection = lockedPick } }
        .accessibilityLabel("\(title) folders")
    }

    private func row(id: String?, name: String, locked: Bool) -> some View {
        Button {
            if let id, let p = container?.parental, p.isLocked(id), p.isRestricting { lockedPick = id } else { selection = id }
        } label: {
            HStack {
                Text(name).lineLimit(2).foregroundStyle(.primary)
                Spacer(minLength: 4)
                if locked { Image(systemName: "lock").font(.footnote).foregroundStyle(.secondary) }
                if selection == id { Image(systemName: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(ColorTokens.accentDefault) }
            }.contentShape(Rectangle())
        }
        .listRowBackground(selection == id ? ColorTokens.accentDefault.opacity(0.16) : Color.clear)
        .accessibilityAddTraits(selection == id ? .isSelected : [])
        .atlas("control.ios.ipad.folder")
    }
}

/// Lets a screen show a button that hides and shows the folder column instead of its own folder menu.
private struct FolderColumnToggleKey: EnvironmentKey { static let defaultValue: Binding<Bool>? = nil }
extension EnvironmentValues { var folderColumn: Binding<Bool>? { get { self[FolderColumnToggleKey.self] } set { self[FolderColumnToggleKey.self] = newValue } } }

enum IPadFolderLayout {
    /// Below this width the page and the folders do not both fit (the folders are 260 pt and a poster grid needs about 450): the folders slide over the page instead.
    static let narrowBelow: CGFloat = 760
}

/// A folder column beside Movies or Series, whose model it shares with the screen.
struct IPadLibrary: View {
    let kind: ContentKind
    /// Owned by the shell, which builds this screen again each time it is opened: the folder, sort, loaded pages and place come back as they were.
    @Bindable var model: LibraryModel
    @AppStorage private var shown: Bool
    /// Where the page is narrow (iPad upright with the sidebar), the folders do not squeeze the grid into one column: they slide over it, and stay closed until asked for.
    @State private var shownOver = false          // not saved: the sliding column starts closed each time
    @State private var narrow = false
    init(kind: ContentKind, model: LibraryModel) {
        self.kind = kind; self.model = model
        let name = kind == .movie ? "movies" : "series"
        _shown = AppStorage(wrappedValue: true, "ipad.folders.\(name)")
    }
    var body: some View {
        ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                if shown && !narrow {
                    IPadFolderColumn(title: kind == .movie ? "Movies" : "Series", categories: model.categories, selection: $model.categoryID).frame(width: 260)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    Divider()
                }
                LibraryView(kind: kind, model: model).id(ObjectIdentifier(model)).environment(\.folderColumn, narrow ? $shownOver : $shown)
            }
            if narrow && shownOver {
                HStack(spacing: 0) {
                    IPadFolderColumn(title: kind == .movie ? "Movies" : "Series", categories: model.categories, selection: $model.categoryID).frame(width: 260).background(.regularMaterial)
                    Divider()
                }
                .shadow(radius: 12, x: 4)
                .transition(.move(edge: .leading))
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < IPadFolderLayout.narrowBelow } action: { narrow = $0 }
        .onChange(of: model.categoryID) { _, _ in if narrow { shownOver = false } }          // a folder chosen from the sliding column closes it
        .animation(.easeInOut(duration: 0.25), value: shown)
        .animation(.easeInOut(duration: 0.25), value: shownOver)
    }
}

/// A folder column beside Live TV.
struct IPadLiveTV: View {
    @Environment(\.screenMemory) private var memory
    /// Used only when there is no screen memory (a preview); otherwise the memory's model is the one, so a rebuilt screen keeps its channels and choices.
    @State private var fallback = LiveTVModel()
    private var model: LiveTVModel {
        guard let memory else { return fallback }
        if let kept = memory.live { return kept }
        let made = LiveTVModel()
        memory.live = made
        return made
    }
    @AppStorage("ipad.folders.live") private var shown = true
    @State private var shownOver = false          // not saved: the sliding column starts closed each time
    @State private var narrow = false
    var body: some View {
        let model = model
        ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                if shown && !narrow {
                    IPadFolderColumn(title: "Live TV", categories: model.categories, selection: Bindable(model).categoryID).frame(width: 260)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    Divider()
                }
                LiveTVView(model: model).id(ObjectIdentifier(model)).environment(\.folderColumn, narrow ? $shownOver : $shown)
            }
            if narrow && shownOver {
                HStack(spacing: 0) {
                    IPadFolderColumn(title: "Live TV", categories: model.categories, selection: Bindable(model).categoryID).frame(width: 260).background(.regularMaterial)
                    Divider()
                }
                .shadow(radius: 12, x: 4)
                .transition(.move(edge: .leading))
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < IPadFolderLayout.narrowBelow } action: { narrow = $0 }
        .onChange(of: model.categoryID) { _, _ in if narrow { shownOver = false } }
        .animation(.easeInOut(duration: 0.25), value: shown)
        .animation(.easeInOut(duration: 0.25), value: shownOver)
    }
}

/// The toolbar button that hides and shows the folder column.
struct FolderColumnButton: View {
    @Binding var shown: Bool
    var body: some View {
        Button { shown.toggle() } label: { Image(systemName: "sidebar.leading").pillIcon() }.accessibilityLabel(shown ? "Hide folders" : "Show folders")
            .keyboardShortcut("0", modifiers: [.command, .option])
            .atlas("control.ios.ipad.folderColumn")
    }
}
