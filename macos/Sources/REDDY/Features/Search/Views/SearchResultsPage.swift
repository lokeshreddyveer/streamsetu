import SwiftUI

/// Search results, shown in place of the content area while the top search has text. The header and the sidebar stay where
/// they are and nothing is dimmed; clearing the search returns to the screen that was underneath, unchanged.
struct SearchResultsPage: View {
    let model: GlobalSearchModel
    var focusToken = 0
    let isFavorite: (String) -> Bool
    let onActivate: (SearchResult) -> Void
    /// Setu: an Ask row was chosen.
    var onAsk: (String) -> Void = { _ in }
    /// An Atlas row was chosen: open its screen, or point at it.
    var onOpenAtlas: (String) -> Void = { _ in }
    var onShowAtlas: (String) -> Void = { _ in }
    @FocusState private var focused: Bool
    @Environment(\.reddyAccent) private var accent
    @Environment(\.container) private var container
    @Environment(AppRouter.self) private var router
    @Environment(AppState.self) private var state
    @State private var person: PersonRoute?
    /// Read off the main thread when a search finds nothing (the cast-reading progress).
    @State private var castHint = ""

    private static let preview = 6

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    header
                    // A question or request puts "Ask Setu" first; a plain title keeps the command rows on top as before.
                    if SearchIntent.classify(model.settledTerm) == .ask { atlasRows; commandRows } else { commandRows; atlasRows }
                    if let container { SmartPicksCard(container: container, query: model.settledTerm, open: { PlayActions.open($0, router: router) }, openPerson: { person = $0 }, force: model.searched && model.visible.isEmpty && model.settledTerm.split(separator: " ").count >= 2).padding(.bottom, 8) }
                    tabs.padding(.bottom, 6)
                    content
                }
                .padding(.horizontal, LayoutTokens.gutter).padding(.top, 10).padding(.bottom, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .onChange(of: model.selectedID) { _, id in if let id { proxy.scrollTo(id) } }
        }
        .background(ColorTokens.background)
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress(.downArrow) { model.moveSelection(1); return .handled }
        .onKeyPress(.upArrow) { model.moveSelection(-1); return .handled }
        .onKeyPress(.return) { if let r = model.selected { onActivate(r); return .handled }; return .ignored }
        .onChange(of: focusToken) { _, _ in focused = true }
        .sheet(item: $person) { p in PersonSheet(person: p) { person = nil }.frame(minWidth: 640, minHeight: 480) }
        .accessibilityElement(children: .contain).accessibilityLabel("Search results")
    }

    // MARK: pieces

    /// Things the words ask for besides a search ("go to live tv", "play Inception", "add Jersey to watch later"): each is a row, and nothing happens until it is chosen.
    @ViewBuilder private var commandRows: some View {
        let commands = SearchCommands.parse(model.settledTerm)
        if !commands.isEmpty, let container {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(commands) { c in
                    Button { SearchCommandRunner.run(c, container: container, router: router, state: state) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: c.symbol).frame(width: 20).foregroundStyle(accent)
                            Text(c.title).font(Typography.rowMedium).lineLimit(1)
                            Spacer()
                            Image(systemName: "return").font(.caption).foregroundStyle(ColorTokens.textTertiary)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
                        .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
                    }.buttonStyle(.plain).atlas("screen.searchResults")
                }
            }.padding(.bottom, 8)
        }
    }

    /// "Ask Setu" and the settings, screens, menus and shortcuts that match, from the Atlas. Library results stay below, unchanged.
    @ViewBuilder private var atlasRows: some View {
        if let container, !model.settledTerm.trimmingCharacters(in: .whitespaces).isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                AtlasPaletteList(query: model.settledTerm, platform: .mac, appStore: AtlasAssistant.appStore, showAsk: AssistantFeature.isOn && !container.parental.kidsMode, open: onOpenAtlas, show: onShowAtlas, ask: onAsk)
            }.padding(.bottom, 8)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(Typography.pageTitle).tracking(-0.6).accessibilityAddTraits(.isHeader)
            Spacer()
            Text("↑↓ choose · ↩ open · Esc clear").font(Typography.caption).foregroundStyle(ColorTokens.textTertiary)
        }
    }

    private var title: String {
        if model.loading && !model.searched { return "Searching…" }
        let n = model.count(model.tab)
        return Localized.plural(n, one: "%@ result", other: "%@ results")
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            ForEach(SearchTab.allCases) { t in
                Button { model.selectTab(t) } label: {
                    HStack(spacing: 5) {
                        Text(t.rawValue).font(Typography.rowMedium)
                        if model.searched { Text("\(model.count(t))").font(Typography.caption).monospacedDigit().foregroundStyle(ColorTokens.textTertiary) }
                    }
                    .padding(.horizontal, 11).frame(height: 28)
                    .foregroundStyle(model.tab == t ? ColorTokens.textPrimary : ColorTokens.textSecondary)
                    .overlay(alignment: .bottom) { Rectangle().fill(model.tab == t ? accent : Color.clear).frame(height: 2).padding(.horizontal, 11) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(model.tab == t ? .isSelected : []).atlas("screen.searchResults")
            }
            Spacer()
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Result types")
    }

    /// When a name finds nothing, say that the cast is still being read (and how much), so an actor's films missing is not mistaken for them not being there.
    private func castHintText(for term: String) async -> String {
        guard let container, term.split(separator: " ").count >= 2 else { return "" }
        let db = container.db
        let p = await Task.detached(priority: .utility) { PeopleIndex(db: db).progress() }.value
        guard p.total > 0, Double(p.done) / Double(p.total) < 0.9 else { return "" }
        return " If it is an actor, their films may not be read yet: the cast has been read for \(Int(Double(p.done) / Double(p.total) * 100))% of your films. An artwork and details key in Settings finds them right away."
    }

    @ViewBuilder private var content: some View {
        if model.loading && !model.searched {
            ProgressView().controlSize(.small).padding(.vertical, 14)
        } else if model.visible.isEmpty {
            EmptyStateView(symbol: "magnifyingglass", title: "No results", message: "Nothing matches “\(model.settledTerm)” in any of your playlists\(model.tab == .all ? "" : " under \(model.tab.rawValue)")." + castHint).frame(height: 260)
                .task(id: model.settledTerm) { castHint = await castHintText(for: model.settledTerm) }
        } else if model.tab == .all {
            // Each group of results rises in after the one before it.
            ForEach(Array(SearchResultKind.allCases.enumerated()), id: \.element) { i, kind in
                let rows = model.results.byKind[kind] ?? []
                if !rows.isEmpty { group(kind, rows).staggeredAppear(i) }
            }
        } else {
            VStack(spacing: 0) { ForEach(model.visible) { row($0) } }.padding(.vertical, 4).surface()
            ForEach(Array(model.tab.kinds), id: \.self) { kind in
                if model.results.hasMore.contains(kind) {
                    Button { Task { await model.loadMore(kind) } } label: { Label("Show more \(kind.groupTitle.lowercased())", systemImage: "chevron.down") }
                        .buttonStyle(SecondaryButtonStyle()).padding(.top, 10).atlas("screen.searchResults")
                }
            }
        }
    }

    private func group(_ kind: SearchResultKind, _ rows: [SearchResult]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(kind.groupTitle.uppercased()).font(Typography.eyebrow).tracking(1.2).foregroundStyle(ColorTokens.textSecondary)
                Spacer()
                if let tab = SearchTab.allCases.first(where: { $0 != .all && $0.kinds == [kind] }), rows.count > Self.preview || model.results.hasMore.contains(kind) {
                    Button("Show all") { model.selectTab(tab) }.buttonStyle(.plain).font(Typography.captionMedium).foregroundStyle(accent).atlas("screen.searchResults")
                }
            }.padding(.top, 10)
            VStack(spacing: 0) { ForEach(rows.prefix(Self.preview)) { row($0) } }.padding(.vertical, 4).surface()
        }
    }

    private func row(_ r: SearchResult) -> some View {
        let selected = model.selectedID == r.id
        return Button { model.select(r.id); onActivate(r) } label: {
            HStack(spacing: 12) {
                thumbnail(r)
                VStack(alignment: .leading, spacing: 1) {
                    Text(r.title).font(Typography.rowMedium).lineLimit(1).truncationMode(.tail)
                    if !r.subtitle.isEmpty { Text(r.subtitle).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary).lineLimit(1).truncationMode(.tail) }
                }
                Spacer(minLength: 8)
                if isFavorite(r.destinationItemID) { Image(systemName: "heart.fill").font(.system(size: 10)).foregroundStyle(accent) }
                if let rt = r.rating { RatingBadge(value: rt) }
                Text(r.kind.typeLabel).font(Typography.caption).foregroundStyle(ColorTokens.textTertiary)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(selected ? Color.white.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous)).padding(.horizontal, 6)
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(selected && focused ? accent.opacity(0.7) : .clear).padding(.horizontal, 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).id(r.id)
        .modifier(SearchResultMenuModifier(result: r, handlers: { MacTileHandlers.make($0, container: container, toasts: state.toasts, router: router) }, playChannel: { container?.playback.play(channel: $0, queue: [$0]) }))
        .accessibilityLabel("\(r.title), \(r.kind.typeLabel)\(r.sourceName.map { ", from \($0)" } ?? "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .prioritizesArtwork(r.ratingTileIDs).atlas("context.search.result")
    }

    @ViewBuilder private func thumbnail(_ r: SearchResult) -> some View {
        switch r.kind {
        case .channel: ChannelLogo(url: r.artworkURL, name: r.title, size: 30)
        case .movie, .series, .episode:
            ArtworkImage(url: r.artworkURL, kind: r.kind == .episode ? .still : .poster, symbol: r.kind.symbol, tile: .init(title: r.title)).frame(width: 30, height: r.kind == .episode ? 20 : 44)
                .clipShape(RoundedRectangle(cornerRadius: 4)).frame(width: 30, height: 44)
        default: Image(systemName: r.kind.symbol).font(.system(size: 13)).foregroundStyle(ColorTokens.textSecondary).frame(width: 30, height: 30)
        }
    }
}

extension SearchResult {
    /// The id the favorites list uses (the catalog item itself), for the heart.
    var destinationItemID: String {
        switch destination {
        case .playChannel(let id): id
        case .movie(let id): id
        case .series(let id): id
        case .episode(let id, _): id
        case .programme, .folder, .collection, .music, .podcast: ""
        }
    }
}
