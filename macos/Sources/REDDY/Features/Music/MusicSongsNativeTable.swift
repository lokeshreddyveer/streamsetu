#if os(macOS)
import AppKit
import SwiftUI

// The Songs table as a native AppKit table. The earlier SwiftUI `Table` aborted the app when Music was left while the table was on screen (an internal
// SwiftUI row-enumeration fault that a bare Table does not show, so it came from the Table's lifecycle inside this page). Here the lifecycle is explicit:
// the table is created once, fed rows by id, and dismantled in a fixed order (callbacks first, then data source and delegate). Selection is always by the
// recording's own id, never a row number. Only the Title cell hosts SwiftUI (the artwork pipeline), and cells are reused, so a few dozen exist at a time.

/// What every column shows and how it starts: one definition shared by the table, the header menu and the saved arrangement.
struct MusicSongColumn: Sendable {
    let id: String
    let title: String
    let minWidth: CGFloat
    let idealWidth: CGFloat
    let hiddenByDefault: Bool
    let monospaced: Bool
    let text: @Sendable (MusicSongRow) -> String?

    static func clock(_ s: TimeInterval) -> String {
        guard s.isFinite, s >= 0 else { return "0:00" }
        let t = Int(s); return String(format: "%d:%02d", t / 60, t % 60)
    }

    /// Title is first and can never be hidden; the rest follow the order of the earlier table.
    static let all: [MusicSongColumn] = [
        MusicSongColumn(id: "title", title: Localized.string("Title"), minWidth: 180, idealWidth: 280, hiddenByDefault: false, monospaced: false, text: { $0.title }),
        MusicSongColumn(id: "artist", title: Localized.string("Artist"), minWidth: 80, idealWidth: 160, hiddenByDefault: false, monospaced: false, text: { $0.artist.isEmpty ? nil : $0.artist }),
        MusicSongColumn(id: "album", title: Localized.string("Album"), minWidth: 80, idealWidth: 160, hiddenByDefault: false, monospaced: false, text: { $0.album.isEmpty ? nil : $0.album }),
        MusicSongColumn(id: "duration", title: Localized.string("Length"), minWidth: 48, idealWidth: 60, hiddenByDefault: false, monospaced: true, text: { $0.track.durationMs > 0 ? clock($0.track.duration) : nil }),
        MusicSongColumn(id: "added", title: Localized.string("Date added"), minWidth: 80, idealWidth: 100, hiddenByDefault: true, monospaced: false, text: { $0.added.map { $0.formatted(date: .abbreviated, time: .omitted) } }),
        MusicSongColumn(id: "last", title: Localized.string("Last played"), minWidth: 80, idealWidth: 100, hiddenByDefault: true, monospaced: false, text: { $0.lastPlayed.map { $0.formatted(date: .abbreviated, time: .omitted) } }),
        MusicSongColumn(id: "plays", title: Localized.string("Plays"), minWidth: 40, idealWidth: 50, hiddenByDefault: true, monospaced: true, text: { $0.plays > 0 ? $0.plays.formatted() : nil }),
        MusicSongColumn(id: "year", title: Localized.string("Year"), minWidth: 44, idealWidth: 56, hiddenByDefault: true, monospaced: true, text: { $0.year.map { String($0) } }),
        MusicSongColumn(id: "genre", title: Localized.string("Genre"), minWidth: 70, idealWidth: 100, hiddenByDefault: true, monospaced: false, text: { $0.genre.isEmpty ? nil : $0.genre }),
        MusicSongColumn(id: "language", title: Localized.string("Language"), minWidth: 70, idealWidth: 100, hiddenByDefault: true, monospaced: false, text: { $0.language.isEmpty ? nil : $0.language }),
        MusicSongColumn(id: "discTrack", title: Localized.string("Disc / Track"), minWidth: 50, idealWidth: 70, hiddenByDefault: true, monospaced: true, text: { $0.discTrack.isEmpty ? nil : $0.discTrack }),
        MusicSongColumn(id: "download", title: Localized.string("Download"), minWidth: 70, idealWidth: 90, hiddenByDefault: true, monospaced: false,
                        text: { $0.downloaded ? Localized.string("Downloaded") : ($0.imported ? Localized.string("On this Mac") : nil) }),
        MusicSongColumn(id: "format", title: Localized.string("Format"), minWidth: 50, idealWidth: 60, hiddenByDefault: true, monospaced: false, text: { $0.format.isEmpty ? nil : $0.format }),
        MusicSongColumn(id: "bitrate", title: Localized.string("Bitrate"), minWidth: 60, idealWidth: 80, hiddenByDefault: true, monospaced: true, text: { $0.bitrate.map { Localized.string("%@ kbps", String($0)) } }),
    ]
}

/// The Title cell's picture, name and favorite mark: the same SwiftUI pieces as before, so artwork lookup and its look are unchanged.
struct MusicSongTitleCell: View {
    let row: MusicSongRow
    let liked: Bool
    var body: some View {
        HStack(spacing: MusicSpace.xs) {
            MusicArtwork(row.track.thumbnails, size: MusicSpace.xl, corner: MusicCorner.control, subject: MusicArtworkSubject.derive(.track(row.track)))
            Text(verbatim: row.title).lineLimit(1).foregroundStyle(ColorTokens.textPrimary)
            if liked { Image(systemName: "heart.fill").font(.system(size: 10)).foregroundStyle(ColorTokens.textTertiary).accessibilityLabel(Localized.string("Favorite")) }
            Spacer(minLength: 0)
        }
        .id(row.id)   // a reused cell starts a new picture lookup; the old one is cancelled with its view
    }
}

final class SongsTableView: NSTableView {
    var onReturn: (() -> Void)?
    var onEscape: (() -> Void)?
    var menuProvider: ((NSEvent) -> NSMenu?)?
    var onLayout: (() -> Void)?
    override func layout() { super.layout(); onLayout?() }
    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 36 || event.keyCode == 76), !selectedRowIndexes.isEmpty { onReturn?() } else { super.keyDown(with: event) }
    }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?(event) }
}

private final class MenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
}

struct MusicSongsNativeTable: NSViewRepresentable {
    let rows: [MusicSongRow]
    /// Changes whenever favorites change: the visible rows are then redrawn (favorites are looked up per visible row, never for every row).
    let likedRevision: Int
    let isLiked: (MusicTrack) -> Bool
    @Binding var selection: Set<String>
    let hub: MusicHub
    let canRemove: Bool
    let onPlay: (Set<String>) -> Void
    let onRemoveRequest: (Set<String>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(hub: hub) }

    func makeNSView(context: Context) -> NSScrollView {
        let c = context.coordinator
        let table = SongsTableView()
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        table.backgroundColor = .clear
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.allowsColumnReordering = true
        table.allowsColumnResizing = true
        table.allowsColumnSelection = false
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.rowHeight = 32
        table.intercellSpacing = NSSize(width: 8, height: 0)
        table.setAccessibilityLabel(Localized.string("Songs table"))
        c.attach(table: table)
        c.configure(self)
        c.apply(rows: rows, likedRevision: likedRevision, selection: selection, restoreScroll: true)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.configure(self)
        c.apply(rows: rows, likedRevision: likedRevision, selection: selection, restoreScroll: false)
    }

    /// The fixed teardown order: callbacks and menus first, then the data source and delegate, so nothing can ask a discarded table for rows.
    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) { coordinator.tearDown() }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        private let hub: MusicHub
        private weak var table: SongsTableView?
        private var rows: [MusicSongRow] = []
        private var ids: [String] = []
        private var likedRevision = -1
        private var isLiked: (MusicTrack) -> Bool = { _ in false }
        private var canRemove = false
        private var setSelection: ((Set<String>) -> Void)?
        private var onPlay: ((Set<String>) -> Void)?
        private var onRemoveRequest: ((Set<String>) -> Void)?
        private var isApplying = false
        private var pendingRestoreID: String?
        private var restoreAttempts = 0
        private var wantsRestore = true
        private var scrollObserver: NSObjectProtocol?
        private var sizeObserver: NSObjectProtocol?
        private(set) var isTornDown = false
        private var headerMenu: NSMenu?
        #if DEBUG
        /// The table on screen, for the Debug test driver only (nothing in a release build).
        static weak var active: Coordinator?
        #endif
        /// Where the list was scrolled to when it was last left (the id of the first visible row), kept for the next time the table is shown.
        private static var lastTopID: String?

        init(hub: MusicHub) { self.hub = hub }

        // MARK: setup and teardown

        func attach(table: SongsTableView) {
            self.table = table
            #if DEBUG
            Self.active = self
            #endif
            let saved = MusicSongsTableLayout.load()
            var order: [MusicSongColumn] = saved.compactMap { e in MusicSongColumn.all.first { $0.id == e.id } }
            for col in MusicSongColumn.all where !order.contains(where: { $0.id == col.id }) { order.append(col) }
            if let t = order.firstIndex(where: { $0.id == "title" }), t != 0 { order.move(fromOffsets: [t], toOffset: 0) }
            for def in order {
                let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(def.id))
                col.title = def.title
                col.minWidth = def.minWidth
                let entry = saved.first { $0.id == def.id }
                col.width = CGFloat(entry?.width ?? Double(def.idealWidth))
                col.isHidden = def.id == "title" ? false : (entry?.hidden ?? def.hiddenByDefault)
                col.resizingMask = def.id == "title" ? [.autoresizingMask, .userResizingMask] : .userResizingMask
                table.addTableColumn(col)
            }
            let menu = NSMenu(); menu.delegate = self; headerMenu = menu
            table.headerView?.menu = menu
            table.dataSource = self
            table.delegate = self
            table.target = self
            table.doubleAction = #selector(doubleClicked)
            table.onReturn = { [weak self] in guard let self else { return }; self.onPlay?(self.selectedIDs()) }
            table.onEscape = { [weak self] in self?.table?.deselectAll(nil) }
            table.menuProvider = { [weak self] e in self?.rowMenu(for: e) }
            table.onLayout = { [weak self] in self?.restoreScrollIfNeeded() }
            // The place the list is scrolled to is remembered as it changes, so it is still known when the table is dismantled.
            if let clip = table.enclosingScrollView?.contentView ?? table.superview as? NSClipView {
                clip.postsBoundsChangedNotifications = true
                scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, !self.isTornDown else { return }
                        if self.pendingRestoreID != nil { self.restoreScrollIfNeeded(); return }
                        guard self.table?.window != nil, let id = self.firstVisibleID() else { return }
                        Self.lastTopID = id
                    }
                }
                // The scroll view gets its real size after the table is made: the remembered place is applied once it has one.
                if let sv = table.enclosingScrollView {
                    sv.postsFrameChangedNotifications = true
                    sizeObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: sv, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.restoreScrollIfNeeded() }
                    }
                }
            }
        }

        func configure(_ t: MusicSongsNativeTable) {
            isLiked = t.isLiked; canRemove = t.canRemove; onPlay = t.onPlay; onRemoveRequest = t.onRemoveRequest
            let binding = t.$selection
            setSelection = { binding.wrappedValue = $0 }
        }

        func tearDown() {
            guard !isTornDown, let table else { isTornDown = true; return }
            isTornDown = true
            if let o = scrollObserver { NotificationCenter.default.removeObserver(o); scrollObserver = nil }
            if let o = sizeObserver { NotificationCenter.default.removeObserver(o); sizeObserver = nil }
            table.onLayout = nil
            saveLayout()
            table.onReturn = nil; table.onEscape = nil; table.menuProvider = nil
            table.menu = nil; table.headerView?.menu = nil; headerMenu?.delegate = nil; headerMenu = nil
            table.target = nil; table.doubleAction = nil
            setSelection = nil; onPlay = nil; onRemoveRequest = nil
            table.delegate = nil
            table.dataSource = nil
            rows = []; ids = []
        }

        // MARK: data

        func apply(rows new: [MusicSongRow], likedRevision newRevision: Int, selection: Set<String>, restoreScroll: Bool) {
            guard !isTornDown, let table else { return }
            isApplying = true; defer { isApplying = false }
            let newIDs = new.map(\.id)
            if newIDs == ids {
                // Same songs in the same order: only the rows whose values or favorite mark changed are redrawn.
                var changed = IndexSet()
                for i in new.indices where new[i] != rows[i] { changed.insert(i) }
                if newRevision != likedRevision { let v = table.rows(in: table.visibleRect); if v.length > 0, v.location != NSNotFound { changed.insert(integersIn: v.location..<min(v.location + v.length, new.count)) } }
                rows = new; likedRevision = newRevision
                if !changed.isEmpty { table.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(0..<table.numberOfColumns)) }
            } else {
                rows = new; ids = newIDs; likedRevision = newRevision
                table.reloadData()
            }
            let want = IndexSet(ids.enumerated().filter { selection.contains($0.element) }.map(\.offset))
            if table.selectedRowIndexes != want { table.selectRowIndexes(want, byExtendingSelection: false) }
            // The page makes the table before its rows exist: the remembered place is armed when the first rows arrive.
            if wantsRestore, !ids.isEmpty {
                wantsRestore = false
                if let top = Self.lastTopID, ids.contains(top) { pendingRestoreID = top; restoreAttempts = 0 }
            }
        }

        /// The remembered place is applied on the first layout that has a real size, never before.
        private func restoreScrollIfNeeded() {
            guard let id = pendingRestoreID, let table, !isTornDown, table.numberOfRows > 0, table.frame.height > 0, table.enclosingScrollView?.contentView.bounds.height ?? 0 > 0 else { return }
            // The scroll view may still settle its own position while it is being set up, so the place is re-applied until it holds (a few tries at most, then it is left alone).
            if firstVisibleID() == id { pendingRestoreID = nil; return }
            restoreAttempts += 1
            if restoreAttempts > 8 { pendingRestoreID = nil; return }
            if let i = ids.firstIndex(of: id), i > 0 { table.scroll(NSPoint(x: 0, y: table.rect(ofRow: i).minY - (table.headerView?.frame.height ?? 0))) }
        }

        private func selectedIDs() -> Set<String> {
            guard let table else { return [] }
            return Set(table.selectedRowIndexes.compactMap { $0 < ids.count ? ids[$0] : nil })
        }

        private func firstVisibleID() -> String? {
            guard let table, let clip = table.enclosingScrollView?.contentView else { return nil }
            let r = table.row(at: NSPoint(x: max(table.bounds.midX, 1), y: max(clip.bounds.minY + (table.headerView?.frame.height ?? 0) + 2, 12)))
            return r >= 0 && r < ids.count ? ids[r] : nil
        }

        // MARK: data source and delegate

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard !isTornDown, row >= 0, row < rows.count, let col = tableColumn, let def = MusicSongColumn.all.first(where: { $0.id == col.identifier.rawValue }) else { return nil }
            let r = rows[row]
            if def.id == "title" {
                let id = NSUserInterfaceItemIdentifier("songs.title")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? TitleCellView) ?? TitleCellView(identifier: id)
                cell.show(MusicSongTitleCell(row: r, liked: isLiked(r.track)))
                return cell
            }
            let id = NSUserInterfaceItemIdentifier("songs.text")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? TextCellView) ?? TextCellView(identifier: id)
            cell.show(def.text(r), monospaced: def.monospaced)
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isApplying, !isTornDown else { return }
            setSelection?(selectedIDs())
        }

        func tableViewColumnDidMove(_ notification: Notification) { if !isApplying { saveLayout() } }
        func tableViewColumnDidResize(_ notification: Notification) { if !isApplying { saveLayout() } }

        private func saveLayout() {
            guard let table else { return }
            let e = table.tableColumns.map { MusicSongsTableLayout.Entry(id: $0.identifier.rawValue, width: Double($0.width), hidden: $0.isHidden) }
            if !e.isEmpty { MusicSongsTableLayout.save(e) }
        }

        @objc private func doubleClicked() {
            guard let table, table.clickedRow >= 0, table.clickedRow < ids.count else { return }
            let sel = selectedIDs(), id = ids[table.clickedRow]
            onPlay?(sel.contains(id) ? sel : [id])
        }

        // MARK: header menu (column visibility)

        func menuNeedsUpdate(_ menu: NSMenu) {
            guard menu === headerMenu, let table else { return }
            menu.removeAllItems()
            for def in MusicSongColumn.all where def.id != "title" {
                let item = NSMenuItem(title: def.title, action: #selector(toggleColumn(_:)), keyEquivalent: "")
                item.target = self; item.representedObject = def.id
                item.state = (table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(def.id))?.isHidden ?? true) ? .off : .on
                menu.addItem(item)
            }
        }

        @objc private func toggleColumn(_ item: NSMenuItem) {
            guard let id = item.representedObject as? String, let col = table?.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(id)) else { return }
            col.isHidden.toggle()
            saveLayout()
        }

        // MARK: context menu

        private func rowMenu(for event: NSEvent) -> NSMenu? {
            guard !isTornDown, let table else { return nil }
            let row = table.row(at: table.convert(event.locationInWindow, from: nil))
            guard row >= 0, row < ids.count else { return nil }
            if !table.isRowSelected(row) { table.selectRowIndexes([row], byExtendingSelection: false) }
            return menuForSelection()
        }

        private func menuForSelection() -> NSMenu? {
            guard !isTornDown else { return nil }
            let chosenIDs = selectedIDs()
            let chosen = rows.filter { chosenIDs.contains($0.id) }.map(\.track)
            guard !chosen.isEmpty else { return nil }
            let hub = self.hub
            let menu = NSMenu()
            func add(_ title: String, _ symbol: String, _ run: @escaping () -> Void) {
                let item = NSMenuItem(title: title, action: #selector(runMenuAction(_:)), keyEquivalent: "")
                item.target = self; item.representedObject = MenuAction(run)
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                menu.addItem(item)
            }
            add(Localized.string("Play"), "play.fill") { hub.play(chosen, at: 0, sourceName: Localized.string("Songs")) }
            add(Localized.string("Play Next"), "text.insert") { hub.player.playNext(chosen) }
            add(Localized.string("Add to Queue"), "text.append") { hub.player.enqueue(chosen) }
            add(Localized.string("Add to Playlist…"), "music.note.list") { MusicChromeState.shared.addToPlaylist = chosen }
            let allLiked = chosen.allSatisfy { hub.library.isLiked($0) }
            add(allLiked ? Localized.string("Remove from Favorites") : Localized.string("Add to Favorites"), allLiked ? "heart.slash" : "heart") {
                for t in chosen where hub.library.isLiked(t) == allLiked { hub.library.toggleLike(t) }
            }
            if canRemove, chosen.contains(where: { hub.library.isLiked($0) }) {
                menu.addItem(.separator())
                add(Localized.string("Remove from Favorites…"), "trash") { [weak self] in self?.onRemoveRequest?(chosenIDs) }
            }
            return menu
        }

        @objc private func runMenuAction(_ item: NSMenuItem) { (item.representedObject as? MenuAction)?.run() }

        #if DEBUG
        /// Runs the row-menu item with this title on the current selection, as a click on it would.
        func debugMenu(_ title: String) -> Bool {
            guard let item = menuForSelection()?.items.first(where: { $0.title == title }) else { return false }
            runMenuAction(item); return true
        }
        func debugHeader(_ title: String) -> Bool {
            guard let m = headerMenu else { return false }
            menuNeedsUpdate(m)
            guard let item = m.items.first(where: { $0.title == title }) else { return false }
            toggleColumn(item); return true
        }
        /// The same calls a header drag makes on the table, so the saved layout is exercised without a mouse.
        func debugResize(_ id: String, _ w: CGFloat) { table?.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(id))?.width = w }
        func debugMove(_ id: String, to i: Int) { if let t = table, let from = t.tableColumns.firstIndex(where: { $0.identifier.rawValue == id }) { t.moveColumn(from, toColumn: i) } }
        func debugScroll(toRow i: Int) { table?.scrollRowToVisible(i); if let t = table, i >= 0, i < ids.count { t.scroll(NSPoint(x: 0, y: t.rect(ofRow: i).minY - (t.headerView?.frame.height ?? 0))) } }
        func debugState() -> [String: Any] {
            guard let t = table else { return ["table": "gone"] }
            let sel = t.selectedRowIndexes.map { $0 }
            var geom: [String: Any] = [:]
            if let w = t.window, let screen = NSScreen.screens.first {
                func cg(_ r: NSRect) -> NSRect { let s = w.convertToScreen(t.convert(r, to: nil)); return NSRect(x: s.minX, y: screen.frame.height - s.maxY, width: s.width, height: s.height) }
                let first = t.rows(in: t.visibleRect).location
                let r0 = cg(t.rect(ofRow: max(first, 0)))
                geom = ["firstRow": first, "firstRowY": Int(r0.midY), "rowH": Int(r0.height), "rowX": Int(r0.minX + 300)]
                // The header sits at the top of the scroll view, above the first visible row.
                if let sv = t.enclosingScrollView, let h = t.headerView {
                    let s = w.convertToScreen(sv.convert(sv.bounds, to: nil))
                    geom["hdrY"] = Int(screen.frame.height - s.maxY + h.frame.height / 2)
                }
                var cols: [[String: Any]] = []
                for (i, c) in t.tableColumns.enumerated() where !c.isHidden { let r = cg(t.rect(ofColumn: i)); cols.append(["id": c.identifier.rawValue, "minX": Int(r.minX), "maxX": Int(r.maxX)]) }
                geom["cols"] = cols
            }
            return ["geom": geom, "table": "live", "rows": rows.count, "selectedCount": sel.count, "selectedRows": Array(sel.prefix(8)), "selectedLast": sel.last ?? -1,
                    "selectedIDs": Array(selectedIDs().sorted().prefix(6)), "firstVisible": firstVisibleID() ?? "",
                    "columns": t.tableColumns.map { ["id": $0.identifier.rawValue, "w": Int($0.width), "hidden": $0.isHidden] as [String: Any] },
                    "focused": t.window?.firstResponder === t, "torn": isTornDown,
                    "probe": "last=\(Self.lastTopID ?? "nil") pending=\(pendingRestoreID ?? "nil") tries=\(restoreAttempts) clip=\(t.enclosingScrollView?.contentView.bounds ?? .zero) table=\(t.bounds) row=\(t.row(at: NSPoint(x: max(t.bounds.midX, 1), y: (t.enclosingScrollView?.contentView.bounds.minY ?? 0) + 20)))"]
        }
        #endif
    }
}

final class TitleCellView: NSTableCellView {
    private let host = NSHostingView(rootView: AnyView(EmptyView()))
    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor), host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor), host.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ v: MusicSongTitleCell) { host.rootView = AnyView(v) }
    override func prepareForReuse() { super.prepareForReuse(); host.rootView = AnyView(EmptyView()) }
}

private final class TextCellView: NSTableCellView {
    private let label = NSTextField(labelWithString: "")
    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor), label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ s: String?, monospaced: Bool) {
        label.stringValue = s ?? "–"
        label.textColor = NSColor(s == nil ? ColorTokens.textTertiary : ColorTokens.textSecondary)
        label.font = monospaced ? .monospacedDigitSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 13)
    }
}
#endif
