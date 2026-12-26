import SwiftUI

/// Movies and Series as one row per folder: "Name · count" and See all, about 12 tiles, and a last "More ›" tile that opens the whole folder in the grid
/// (with its sort, filter and search). Rows are lazy: a folder's tiles are read the first time its row appears, and the list grows 20 folders at a time.
struct FolderRowsSection: View {
    let kind: ContentKind
    let memoryKey: String
    /// The page's scroll place (the row at the top), and how the page moves the view to a row (a return lands on the row that was at the top).
    let anchor: ScrollAnchor<String>
    let restore: (String) -> Void
    @Environment(\.container) private var container
    @Environment(AppState.self) private var state
    @Environment(AppRouter.self) private var router
    @State private var model: FolderRowsModel

    /// `model` is the one kept for this profile and playlist, so a return does not rebuild the rows or read their tiles again.
    init(kind: ContentKind, memoryKey: String, anchor: ScrollAnchor<String>, restore: @escaping (String) -> Void, model: FolderRowsModel? = nil) {
        self.kind = kind; self.memoryKey = memoryKey; self.anchor = anchor; self.restore = restore; _model = State(initialValue: model ?? FolderRowsModel(kind: kind))
    }

    private var reloadKey: String { "\(kind.rawValue)-\(state.activeSourceID?.uuidString ?? "")-\(state.catalogVersion)-\(state.folderLayoutRevision)-\(container?.parental.restrictionRevision ?? 0)-\(container?.profiles.activeID ?? "")" }

    var body: some View {
        let _ = Perf.bump("FolderRowsSectionBody")
        LazyVStack(alignment: .leading, spacing: 22) {
            if !model.loaded {
                ForEach(0..<3, id: \.self) { _ in skeleton }
            } else if model.rows.isEmpty {
                EmptyStateView(symbol: "folder", title: "No folders yet", message: "This playlist has no \(kind == .movie ? "movie" : "series") folders, or it is still loading.").frame(height: 240)
            } else {
                ForEach(model.visible) { row in
                    FolderRowView(row: row, kind: kind, model: model)
                        .onAppear { if row.id == model.visible.last?.id { model.more() } }
                }
                if model.hasMore { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 8) }
            }
        }
        .scrollTargetLayout()
        .task(id: reloadKey) {
            guard let c = container else { return }
            if model.loaded, model.lastReloadKey == reloadKey {          // the same catalog, profile, playlist and restriction as when the rows were read: keep them
                if anchor.id == nil, let saved = FolderScrollMemory.shared.get(memoryKey), model.reveal(saved) { restore(saved) }
                return
            }
            await model.reload(c, sourceID: state.activeSourceID, profile: c.profiles.activeID, restrictionKey: "\(c.parental.restrictionRevision)-\(c.profiles.activeID)-\(state.activeSourceID?.uuidString ?? "")")
            if !Task.isCancelled { model.lastReloadKey = reloadKey }
            if anchor.id == nil, let saved = FolderScrollMemory.shared.get(memoryKey), model.reveal(saved) { restore(saved) }
        }
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 8) {
            SkeletonBlock(width: 180, height: 16, radius: 4)
            HStack(spacing: 11) { ForEach(0..<7, id: \.self) { _ in SkeletonBlock(width: 130, height: 190, radius: 8) } }
        }
    }
}

private struct FolderRowView: View {
    let row: FolderRowsModel.Row
    let kind: ContentKind
    let model: FolderRowsModel
    @Environment(\.container) private var container
    @Environment(AppState.self) private var state
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tab: AppTab { kind == .movie ? .movies : .series }
    private func open() {
        container?.smartMix.noteFolderOpened(profile: container?.profiles.activeID ?? "main", categoryID: row.id)
        router.openFolder(tab, categoryID: row.id)
    }

    var body: some View {
        let _ = Perf.bump("FolderRowBody")
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                FolderHeaderLabel(row: row, noun: .title, nameSize: 16, countSize: 12, tracking: -0.2).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button(action: open) {
                    HStack(spacing: 3) { Text(row.locked ? "Open" : "See all"); Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)) }
                }.buttonStyle(.plain).font(Typography.captionMedium).foregroundStyle(ColorTokens.textSecondary)
                    .accessibilityLabel(row.locked ? "Open \(row.spokenName), asks for the PIN" : "See all in \(row.spokenName)").atlas("screen.folderRows")
            }
            if !row.locked { tiles }
        }
        .accessibilityElement(children: .contain)
        .task(id: "\(model.epoch)-\(row.id)-\(row.locked)") { if let c = container { await model.ensureTiles(row, c, sourceID: state.activeSourceID, profile: c.profiles.activeID) } }
    }

    @ViewBuilder private var tiles: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 11) {
                if let items = model.slot(row.id).items {
                    ForEach(items) { item in LibraryItemCard(item: item, width: 130, folderLine: .some(FolderTileLine.line(for: item, folder: row.name))) }
                    moreTile
                } else {
                    ForEach(0..<8, id: \.self) { _ in SkeletonBlock(width: 130, height: 190, radius: 8) }
                }
            }.padding(.vertical, 10).padding(.horizontal, 5)
        }
        .scrollIndicators(.hidden).padding(.vertical, -8).padding(.horizontal, -5)
    }

    private var moreTile: some View {
        Button(action: open) {
            VStack(spacing: 8) {
                Image(systemName: "chevron.right.circle").font(.system(size: 26, weight: .light))
                Text("More ›").font(Typography.bodyMedium)
            }
            .foregroundStyle(ColorTokens.textSecondary)
            .frame(width: 130, height: 190).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain).focusable().onKeyPress(.return) { open(); return .handled }
        .accessibilityLabel("More in \(row.display)").atlas("screen.folderRows")
    }
}
