import SwiftUI

// What a screen keeps when the iPad builds it again (a sidebar switch, a Split View that narrows the window): where its list rested, the pages open over
// it, and the few choices that are not in the data. Kept outside the screen, in one root-owned object, with small fixed bounds; never the views.

/// Where a list rested: the first title fully below the top bar, how far below the top of the view it sat, and the layout it was seen in. A place
/// is put back by title, so another width (turning the device, Split View) shows that title again instead of the same pixels.
struct SavedPlace: Equatable {
    var key: String
    var id: String
    /// How far below the top of the view the title sat.
    var distance: CGFloat
    /// The grid's width then; the same width puts the title back at the same distance.
    var width: CGFloat
    /// How many titles were loaded (a list read in pages brings that many back, never more).
    var loaded: Int
    /// The view's and a title's heights and the view's content insets then, measured at rest.
    var viewHeight: CGFloat
    var itemHeight: CGFloat
    var insets: EdgeInsets
    /// The scroll offset then (the view's top in the content). In the same layout the title is back where it was when the view is at this offset again.
    var offset: CGFloat? = nil
}

/// The last few places, newest last. Bounded by `limit`; a list not seen for a while starts at the top again. Not observed.
@MainActor final class PlaceStore {
    private(set) var places: [SavedPlace] = []
    let limit: Int
    init(limit: Int = 8) { self.limit = limit }
    func keep(_ place: SavedPlace) {
        places.removeAll { $0.key == place.key }
        places.append(place)
        if places.count > limit { places.removeFirst(places.count - limit) }
    }
    func place(_ key: String) -> SavedPlace? { places.last { $0.key == key } }
    func remove(prefix: String) { places.removeAll { $0.key.hasPrefix(prefix) } }
}

/// What a grid is made of, for working out which title is at the top: the titles' ids in order, how wide each card is, and the room the top bar takes.
struct GridSpec {
    var ids: [String]
    var itemWidth: CGFloat
    var barRoom: CGFloat
    /// The gap between cards in a row and between rows (a one-column list passes its own).
    var rowSpacing: CGFloat = 16
    static let spacing: CGFloat = 14
}

/// A scroll view's place and the little of its geometry needed to say which title sits at the top. Not observed: SwiftUI writes the position
/// whenever a row crosses the top while scrolling, and the geometry changes on every frame; as view state either ran the whole page (its toolbar,
/// menus and every card on screen) again each time. The page reads `binding` once per update and is told to update only when it moves the view itself.
@MainActor final class ScrollKeeper {
    private(set) var position: ScrollPosition
    /// The anchor the scroll view is given with the position (`scrollPosition(_:anchor:)`). SwiftUI keeps a title's position stable when the view's size
    /// changes (documented: "the size of the scroll view changes", "the scroll view initially lays out its content" with another identity) by aligning
    /// it at this anchor, not at the anchor of the last `scrollTo`: measured on the iPad, each layout step of a rebuilt screen moved the title from its
    /// kept distance to the top edge, because the view-level anchor was `.top`. It is the anchor of the title put back, so both agree.
    private(set) var anchor = UnitPoint.top
    private var changed: ((String) -> Void)?
    init(_ position: ScrollPosition = ScrollPosition(idType: String.self)) { self.position = position }

    var binding: Binding<ScrollPosition> {
        Binding(get: { [unowned self] in self.position }, set: { [unowned self] new in
            // While a title put back is held, SwiftUI's own write-back of the same title ("this one at the top edge", which it applies after the next
            // layout step: measured on the iPad, it moved the title from its kept distance to the top edge) must not replace the exact position.
            // A write for another title or for an offset is the person scrolling: the hold ends.
            if self.holdOffset != nil { return }          // an offset being put back: SwiftUI's own write-back would undo it
            if let h = self.holding { if new.viewID(type: String.self) == h.id { return } else { self.holding = nil; Perf.event("gridMoved", "hold ended by a write for \(new.viewID(type: String.self) ?? "an offset")") } }
            self.position = new
            if let id = new.viewID(type: String.self) { self.changed?(id) }
        })
    }
    /// The row or title SwiftUI last reported at the top.
    var id: String? { position.viewID(type: String.self) }
    /// What to do with each folder row the person scrolls to. Set from the page's body; replaces the previous one.
    func track(_ f: @escaping (String) -> Void) { changed = f }
    /// Puts a folder row at the top.
    func show(_ id: String) { anchor = .top; position.scrollTo(id: id, anchor: .top) }
    /// Puts a title the given distance below the top of the view. SwiftUI's own scroll to a view brings in a title the lazy grid has not built yet.
    /// The anchor is the point of the title that lines up with the same point of the view less its content insets (measured: with a 38-point bottom
    /// inset under the mini player and tab room, the full height put a title 6 points off after turning the iPad), so a title of height `h` sits
    /// `y * (v - inset.top - inset.bottom - h)` below the top inset of a view of height `v`. `distance` is measured from below that inset too (by the
    /// grid's own reading), so the inset is not taken off it: pages under a navigation bar (an 86-point inset on the iPad) came back 86 points off.
    /// `nudge` moves the anchor by a fraction too small to see (0.0002 of the room is under a fifth of a point): the same title at the same anchor
    /// is not a change to SwiftUI, so it would not be applied again after it had moved the view itself.
    func show(_ id: String, distance: CGFloat, viewHeight v: CGFloat, itemHeight h: CGFloat, insets: EdgeInsets, nudge: CGFloat = 0) {
        let room = v - insets.top - insets.bottom - h
        let y = room > 1 ? min(max(distance / room, 0), 1) : 0
        if nudge == 0 { anchor = UnitPoint(x: 0.5, y: y) }
        position.scrollTo(id: id, anchor: UnitPoint(x: 0.5, y: min(max(y + nudge, 0), 1)))
    }
    /// An exact offset. Used after `show(_ id:)` has brought the title's row in, so the rows between it and the offset are built.
    func showOffset(_ y: CGFloat) { holding = nil; holdOffset = y; asked = y; seen = nil; holdTries = 0; holdStable = 0; tracing = 12; position.scrollTo(y: y); bump?() }
    /// What was last asked of the scroll view while putting an offset back, and where it was then.
    private var asked: CGFloat = 0
    private var seen: CGFloat?
    /// The person put a finger on the view: whatever was being held is theirs to move now.
    func releaseHold() { holding = nil; holdOffset = nil }
    private var holdOffset: CGFloat?
    /// The page asks SwiftUI to read the position again (it only reads a binding when the page updates). Set by the page.
    var bump: (() -> Void)?
    private var holdStable = 0
    /// The view came to rest: the position becomes the exact offset. SwiftUI keeps a title's position aligned at its anchor when the layout changes
    /// (measured on the iPhone: back from another tab, Home moved 78 points to put the shelf's heading at the top), but not a point.
    func rest() { holding = nil; holdOffset = nil; position.scrollTo(y: visible.minY) }
    func showTop() { holding = nil; anchor = .top; position.scrollTo(edge: .top) }
    /// Forgets the place without moving (a list that no longer means anything).
    func forget() { anchor = .top; position = ScrollPosition(idType: String.self) }

    // The page's geometry, in the scrolled content's coordinates, as last laid out.
    var visible: CGRect = .zero
    var insets = EdgeInsets()
    /// The grid's size as last laid out, and where the top of the view sits relative to the top of the grid (positive once the grid has scrolled up
    /// past it): from one proxy on the grid, so no wrapper stack or named space is needed and the page's own layout is untouched.
    var grid: CGRect?
    var gap: CGFloat = 0
    /// The grid's width the last place was put back or kept for, so a new width (turning the device, Split View) puts the title back again.
    var placedWidth: CGFloat = 0
    /// The list whose place was last put back, so a list opened for the first time starts at its top.
    var shownKey = ""
    /// Set while the page puts a place back, so the scroll that causes is not kept as a place of its own.
    var restoring = false
    /// A put-back place to measure once the scroll has happened, for the test log.
    var check: (id: String, want: CGFloat, left: Int)?
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// Waits until `ready` is true, resumed by `laidOut` (a layout event), never by a timer.
    func gridReady(_ ready: @escaping () -> Bool) async {
        while !ready(), !Task.isCancelled {
            await withTaskCancellationHandler {
                await withCheckedContinuation { waiting.append($0) }
            } onCancel: { Task { @MainActor in self.resumeAll() } }
        }
    }
    /// Called when the grid's size or its place in the view changes; `onLayout` is the page's own reaction (a new width puts the kept title back).
    func laidOut(_ frame: CGRect, gap: CGFloat) { grid = frame; self.gap = gap; resumeAll(); onLayout?(frame) }
    var onLayout: ((CGRect) -> Void)?
    /// The width of one card in the grid that reports to this keeper.
    var itemWidth: CGFloat = 110
    var rowSpacing: CGFloat = 16
    /// Called when the scroll view's geometry changes (also wakes a wait for the view's height).
    /// For the test log: the next geometry changes after a title was put back (where the view really went, and when), so a later move is seen.
    private var tracing = 0
    private struct Geometry: Equatable { var height: CGFloat, top: CGFloat, bottom: CGFloat }
    private var holding: (id: String, distance: CGFloat, itemHeight: CGFloat, offset: CGFloat?)?
    private var holdTries = 0
    private var held: Geometry?
    func scrolled(visible: CGRect, insets: EdgeInsets) {
        self.visible = visible; self.insets = insets
        if tracing > 0 { tracing -= 1; Perf.event("gridMoved", "y \(Int(visible.minY)) h \(Int(visible.height)) inset \(Int(insets.top))/\(Int(insets.bottom)) gap \(Int(gap)) hold \(holding != nil) tries \(holdTries) target \(holding?.offset.map { Int($0) } ?? -1) offHold \(holdOffset.map { Int($0) } ?? -1) stable \(holdStable)") }
        // A screen just built is laid out in steps (measured on the iPad: view height 1142 with no insets, then 1160, then 1180 with the 38-pt bottom inset),
        // and SwiftUI applies the position again after each step. A title put back is therefore put back again, with the maths for the geometry now
        // there, until the person scrolls (`keep` ends it), so the last step leaves it where it was kept instead of at the top edge.
        // SwiftUI also applies its own position again a moment after each step ("this title at the top edge"): the view is then somewhere other than the
        // kept offset with nothing to say why, and it is put back again (a few times at most, so a person scrolling is never fought for long).
        if let off = holdOffset {
            // Within half a point is there. Otherwise the request is moved by what is still missing (once for each place the view is seen at), so it
            // does not matter whether the scroll view counts its insets into the number it is asked for.
            if abs(visible.minY - off) <= 0.5 { holdStable += 1; if holdStable >= 2 { holdOffset = nil } }
            else if holdTries < 10 {
                holdTries += 1; holdStable = 0
                if seen != visible.minY { asked += off - visible.minY; seen = visible.minY }
                position.scrollTo(y: asked + (holdTries.isMultiple(of: 2) ? 0.01 : -0.01)); bump?()
            }
            else { holdOffset = nil }
        }
        if let h = holding {
            let g = Geometry(height: visible.height, top: insets.top, bottom: insets.bottom)
            // The title has brought its rows in (within half a view of the kept offset): the offset itself finishes it exactly. The title maths assumes rows
            // of one height, which a grid of movies and series together does not have (40 points off in Watch Later).
            if let o = h.offset, held == g, abs(visible.minY - o) > 0.5, abs(visible.minY - o) <= visible.height / 2 { showOffset(o); if !waiting.isEmpty { resumeAll() }; return }
            let moved = h.offset.map { abs(visible.minY - $0) > 3 } ?? false
            if (held != g || moved), holdTries < 8 {
                held = g; holdTries += 1
                show(h.id, distance: h.distance, viewHeight: visible.height, itemHeight: h.itemHeight, insets: insets, nudge: holdTries.isMultiple(of: 2) ? 0.0002 : -0.0002)
                bump?()
            }
        }
        if !waiting.isEmpty { resumeAll() }
    }
    private func resumeAll() { let w = waiting; waiting = []; w.forEach { $0.resume() } }

    // MARK: the grid's maths. One measurement of the whole grid, never one per title.

    /// The grid's columns and row pitch as laid out: the columns follow from the width as `GridItem.adaptive` lays them out, and the pitch is the grid's
    /// height over its rows.
    func rows(_ grid: CGRect, _ spec: GridSpec) -> (columns: Int, pitch: CGFloat)? {
        let n = spec.ids.count
        guard n > 0, grid.height > 0 else { return nil }
        let columns = max(1, Int((grid.width + GridSpec.spacing) / (spec.itemWidth + GridSpec.spacing)))
        return (columns, (grid.height + spec.rowSpacing) / CGFloat((n + columns - 1) / columns))
    }

    /// The first title fully below the top bar and how far below the top of the view it sits. Not the first one SwiftUI reports as visible: that is
    /// the row under the translucent bar.
    func topPlace(_ spec: GridSpec) -> (id: String, distance: CGFloat, pitch: CGFloat)? {
        guard let grid, let r = rows(grid, spec), visible.height > 0 else { return nil }
        let below = gap + spec.barRoom
        let lastRow = (spec.ids.count - 1) / r.columns
        let row = min(max(0, Int(((below - 1) / r.pitch).rounded(.up))), lastRow)
        return (spec.ids[row * r.columns], CGFloat(row) * r.pitch - gap, r.pitch)
    }

    /// Keeps where the grid came to rest. The caller has checked that the list is whole and no place is being put back. Also replaces what SwiftUI wrote
    /// back while scrolling ("this title at the top edge", which it applies again when the app returns from the background, measured: the title jumped
    /// under the top bar) with the place where the grid really rests, so applying it again moves nothing. Not a page update.
    @discardableResult
    func keep(_ spec: GridSpec, key: String, in store: PlaceStore) -> (id: String, distance: CGFloat, pitch: CGFloat)? {
        guard let grid, let top = topPlace(spec) else { return nil }
        holding = nil          // the person scrolled and it came to rest: this is the place now
        store.keep(SavedPlace(key: key, id: top.id, distance: top.distance, width: grid.width, loaded: spec.ids.count, viewHeight: visible.height, itemHeight: top.pitch - spec.rowSpacing, insets: insets, offset: visible.minY))
        show(top.id, distance: top.distance, viewHeight: visible.height, itemHeight: top.pitch - spec.rowSpacing, insets: insets)
        placedWidth = grid.width; shownKey = key
        return top
    }

    /// Puts a kept title back: at the same distance below the top in the same layout, or with its row just below the top bar in another one. The page
    /// then reads the new position (it updates itself). Returns the distance used.
    @discardableResult
    func putBack(_ saved: SavedPlace, grid: CGRect, spec: GridSpec, in store: PlaceStore) -> CGFloat {
        let same = abs(grid.width - saved.width) < 1
        let distance = same ? saved.distance : spec.barRoom + 12          // another layout: the row just below the bar, with the grid's own breathing room
        // The same layout has the same view height and insets as when the place was kept, measured at rest; the geometry read right after a list
        // changed can be a transitional one.
        let height = same ? saved.viewHeight : visible.height, ins = same ? saved.insets : insets
        // Another layout has other columns and so another poster height (measured on the iPhone: about 195 points upright, 242 turned; with the upright
        // height the title landed 46 points down instead of 64). It comes from the grid as laid out now.
        let item = same ? saved.itemHeight : rows(grid, spec).map { $0.pitch - spec.rowSpacing } ?? saved.itemHeight
        show(saved.id, distance: distance, viewHeight: height, itemHeight: item, insets: ins)
        placedWidth = grid.width; shownKey = saved.key; check = (saved.id, distance, 6); tracing = 12
        holding = (saved.id, distance, item, same ? saved.offset : nil); holdTries = 0; held = Geometry(height: height, top: ins.top, bottom: ins.bottom)
        if !same {          // what was put back is now this layout's place
            store.keep(SavedPlace(key: saved.key, id: saved.id, distance: distance, width: grid.width, loaded: saved.loaded, viewHeight: visible.height, itemHeight: item, insets: insets))
        }
        return distance
    }

    /// For the test log: where a put-back title really landed, measured on the next frames.
    func checkPutBack(_ spec: GridSpec) {
        guard let c = check, let grid, let r = rows(grid, spec), let i = spec.ids.firstIndex(of: c.id) else { return }
        let got = CGFloat(i / r.columns) * r.pitch - gap
        Perf.event("gridCheck", "\(c.id) want \(Int(c.want)) got \(Int(got)) y \(Int(visible.minY))")
        check = abs(got - c.want) < 1 || c.left <= 1 ? nil : (c.id, c.want, c.left - 1)
    }
}

/// Everything the iPad's screens keep between builds, owned by the root view and handed down through the environment. Bounded: one entry per
/// destination for pages, a fixed number of places, a handful of small values, one slot per heavy model.
@MainActor final class ScreenMemory {
    /// The places of simple (fully loaded) grids: Favourites, Watch Later, a collection, Live TV's channels.
    let places = PlaceStore(limit: 24)
    private var paths: [IOSRouter.Tab: NavigationPath] = [:]
    /// The pages open over a destination.
    func path(_ tab: IOSRouter.Tab) -> NavigationPath { paths[tab] ?? NavigationPath() }
    func setPath(_ tab: IOSRouter.Tab, _ path: NavigationPath) { paths[tab] = path }

    /// A choice a screen makes (a sort, a search text, a selected day), by screen and name. At most `maxValues`; the oldest goes first.
    private var values: [(key: String, value: Any)] = []
    static let maxValues = 48
    func value<T>(_ key: String, default initial: T) -> T { (values.last { $0.key == key }?.value as? T) ?? initial }
    func setValue<T>(_ key: String, _ value: T) {
        values.removeAll { $0.key == key }
        values.append((key, value))
        if values.count > Self.maxValues { values.removeFirst(values.count - Self.maxValues) }
    }
    /// A binding to a kept choice. Writing it does not update views that only read the memory; the screen holding the binding is a view that owns it
    /// as `@State` too (see `Retained`).
    func binding<T>(_ key: String, default initial: T) -> Binding<T> {
        Binding(get: { self.value(key, default: initial) }, set: { self.setValue(key, $0) })
    }

    /// Heavy models, one slot each, replaced when the source changes.
    var live: LiveTVModel?

    /// A second tap on a destination takes it back to its start: nothing is kept for it.
    func reset(_ tab: IOSRouter.Tab) {
        paths[tab] = nil
        places.remove(prefix: "\(tab)/")
        values.removeAll { $0.key.hasPrefix("\(tab)/") }
        if tab == .live { live = nil }
    }
}

private struct ScreenMemoryKey: EnvironmentKey { static let defaultValue: ScreenMemory? = nil }
extension EnvironmentValues {
    /// Set once by the root view; a screen shown without one (a preview) simply keeps nothing.
    var screenMemory: ScreenMemory? { get { self[ScreenMemoryKey.self] } set { self[ScreenMemoryKey.self] = newValue } }
}

/// A `@State` whose value is also kept in the screen memory: the screen reads and writes it as it does any state, and a screen built again starts from
/// the last value.
@MainActor @propertyWrapper struct Retained<Value>: DynamicProperty {
    @State private var local: Value?
    @Environment(\.screenMemory) private var memory
    private let key: String, initial: Value
    init(_ key: String, default initial: Value) { self.key = key; self.initial = initial }
    var wrappedValue: Value {
        get { local ?? memory?.value(key, default: initial) ?? initial }
        nonmutating set { local = newValue; memory?.setValue(key, newValue) }
    }
    var projectedValue: Binding<Value> { Binding(get: { wrappedValue }, set: { wrappedValue = $0 }) }
}

/// The navigation stack of a destination the iPad builds again on each switch. Its open pages are kept in the screen memory; on iPad, choosing another
/// destination takes this screen away and the stack going with it writes back a shorter path, which is the screen leaving, not the person going back
/// (measured in Batch 2: the open title page was gone after a trip to Home).
struct RetainedStack<Content: View>: View {
    let tab: IOSRouter.Tab
    @ViewBuilder var content: Content
    @Environment(\.screenMemory) private var memory
    @Environment(IOSRouter.self) private var router
    /// What the stack shows now; the memory is written from the setter, never read while the screen is on screen.
    @State private var path: NavigationPath?

    private var binding: Binding<NavigationPath> {
        Binding(get: { path ?? memory?.path(tab) ?? NavigationPath() }, set: { new in
            let current = path ?? memory?.path(tab) ?? NavigationPath()
            let leaving = router.sidebar && router.tab != tab && IOSRouter.sidebarTab(router.tab) != tab && new.count < current.count
            Perf.event("stackPath", "\(tab) \(current.count)->\(new.count)\(leaving ? " kept: screen leaving" : "")")
            if leaving { return }
            path = new; memory?.setPath(tab, new)
        })
    }
    var body: some View { NavigationStack(path: binding) { content } }
}

extension IOSRouter {
    /// The sidebar destination a tab is shown in (More is the Library on iPad).
    static func sidebarTab(_ t: Tab) -> Tab { t == .more ? .library : t }
}

private struct ScrollKeeperKey: EnvironmentKey { static let defaultValue: ScrollKeeper? = nil }
extension EnvironmentValues {
    /// The keeper of the enclosing scroll view that keeps a grid's place (see `keepsGridPlace`); a grid reports its frame to it.
    var scrollKeeper: ScrollKeeper? { get { self[ScrollKeeperKey.self] } set { self[ScrollKeeperKey.self] = newValue } }
}

extension View {
    /// For a scroll view holding one grid whose titles are all loaded (Favourites, Watch Later, a collection, Live TV's channels): keeps the title at the
    /// top across a screen built again, and puts it back after a new width. The grid is a `TitleGrid` (or applies `.reportsGrid(itemWidth:)`). `key` names the list and everything that orders it (a sort, a search); `ready` is true
    /// once the titles are loaded, so nothing is put back before they are there.
    func keepsGridPlace(_ key: String, ids: [String], ready: Bool = true) -> some View {
        modifier(KeepsGridPlace(key: key, ids: ids, ready: ready))
    }
    /// Marks a grid as the one whose place is kept: its titles are the scroll targets and its frame is reported once, as a whole. `itemWidth` is one card.
    func reportsGrid(itemWidth: CGFloat, rowSpacing: CGFloat = 16) -> some View { modifier(ReportsGrid(itemWidth: itemWidth, rowSpacing: rowSpacing)) }
}

private struct GridFrame: Equatable { var size: CGSize; var gap: CGFloat }

private struct ReportsGrid: ViewModifier {
    let itemWidth: CGFloat, rowSpacing: CGFloat
    @Environment(\.scrollKeeper) private var keeper
    func body(content: Content) -> some View {
        let _ = keeper?.itemWidth = itemWidth
        let _ = keeper?.rowSpacing = rowSpacing
        content.scrollTargetLayout()
            .onGeometryChange(for: GridFrame.self) { GridFrame(size: $0.size, gap: $0.bounds(of: .scrollView)?.minY ?? 0) } action: { keeper?.laidOut(CGRect(origin: .zero, size: $0.size), gap: $0.gap) }
    }
}

private struct KeepsGridPlace: ViewModifier {
    let key: String, ids: [String], ready: Bool
    @Environment(\.screenMemory) private var memory
    @State private var keeper = ScrollKeeper()
    /// One update when the page itself moves the view, so `scrollPosition` reads the new place.
    @State private var jumps = 0
    private struct Wait: Equatable { var ready: Bool; var count: Int; var key: String }
    /// These pages sit under the system's navigation bar: the room it takes is the scroll view's top content inset.
    private var spec: GridSpec { GridSpec(ids: ids, itemWidth: keeper.itemWidth, barRoom: keeper.insets.top, rowSpacing: keeper.rowSpacing) }

    func body(content: Content) -> some View {
        let _ = jumps
        let _ = attach()
        content
            .scrollPosition(keeper.binding, anchor: keeper.anchor)
            .environment(\.scrollKeeper, keeper)
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, g in
                keeper.scrolled(visible: g.visibleRect, insets: g.contentInsets)
                if keeper.check != nil { keeper.checkPutBack(spec) }
            }
            .onScrollPhaseChange { old, new in
                if new == .interacting { keeper.releaseHold() }
                if new == .idle, old != .idle, ready, !keeper.restoring, let memory { keeper.keep(spec, key: key, in: memory.places) }
            }
            .task(id: Wait(ready: ready, count: ids.count, key: key)) { await restore() }
    }

    /// The grid's layout events reach the current values of this modifier (a stale copy would keep an old list).
    private func attach() -> Bool { keeper.onLayout = { frame in layout(frame) }; keeper.bump = { jumps &+= 1 }; return true }

    /// A new width (turning the device, Split View, the folder column) puts the kept title back in the new layout.
    private func layout(_ frame: CGRect) {
        guard let memory, ready, keeper.placedWidth > 0, abs(frame.width - keeper.placedWidth) >= 1, !keeper.restoring,
              let saved = memory.places.place(key), ids.contains(saved.id) else { return }
        keeper.putBack(saved, grid: frame, spec: spec, in: memory.places); jumps &+= 1
    }

    /// Puts the grid back on the title that was at the top, once the titles are loaded and the grid and view have been laid out (an event, not a delay).
    private func restore() async {
        guard ready, let memory, keeper.shownKey != key else { return }          // once for each list: titles or pages arriving later move nothing
        guard let saved = memory.places.place(key), ids.contains(saved.id) else { keeper.shownKey = key; return }
        keeper.restoring = true
        defer { keeper.restoring = false }
        await keeper.gridReady { [keeper] in keeper.grid.map { $0.height > 0 } == true && keeper.visible.height > 0 }
        guard !Task.isCancelled, let grid = keeper.grid else { return }
        if let now = keeper.topPlace(spec), now.id == saved.id, abs(now.distance - saved.distance) < 1, abs(grid.width - saved.width) < 1 {
            keeper.placedWidth = grid.width; keeper.shownKey = key
            return
        }
        keeper.putBack(saved, grid: grid, spec: spec, in: memory.places); jumps &+= 1
        Perf.event("gridRestore", "\(key) \(saved.id)")
    }
}

// MARK: a List's place

/// A `List` cannot be driven by `scrollPosition`, so its offset is read and put back on the scroll view it is made of. Kept as it scrolls to a stop and
/// put back once, when the rows have given it the height (an observation of the content size, not a delay).
private struct ListPlace: UIViewRepresentable {
    let key: String
    let memory: ScreenMemory

    func makeUIView(context: Context) -> Probe { Probe(key: key, memory: memory) }
    func updateUIView(_ view: Probe, context: Context) {}

    final class Probe: UIView {
        private let key: String
        private let memory: ScreenMemory
        private var watching: [NSKeyValueObservation] = []
        private var wanted: CGFloat?
        init(key: String, memory: ScreenMemory) { self.key = key; self.memory = memory; super.init(frame: .zero); isUserInteractionEnabled = false; isHidden = true }
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, watching.isEmpty else { return }
            // The list's collection view is a neighbour of this background view: the nearest scroll view above or beside it.
            var parent = superview
            var found: UIScrollView?
            while found == nil, let p = parent { found = Self.scrollView(in: p); parent = p.superview }
            guard let list = found else { return }
            wanted = memory.value(key, default: CGFloat?.none)
            watching = [list.observe(\.contentSize, options: [.initial, .new]) { [weak self] list, _ in MainActor.assumeIsolated { self?.putBack(list) } },
                        list.observe(\.contentOffset, options: [.new]) { [weak self] list, _ in MainActor.assumeIsolated { self?.keep(list) } }]
        }
        private static func scrollView(in view: UIView) -> UIScrollView? {
            if let s = view as? UIScrollView { return s }
            for v in view.subviews { if let s = scrollView(in: v) { return s } }
            return nil
        }
        private func putBack(_ list: UIScrollView) {
            guard let y = wanted, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom >= y else { return }
            wanted = nil
            list.contentOffset.y = y
        }
        private func keep(_ list: UIScrollView) {
            guard wanted == nil, list.window != nil, list.contentSize.height > 0 else { return }          // not while putting back, nor as the screen is taken down
            memory.setValue(key, CGFloat?.some(list.contentOffset.y))
        }
    }
}

private struct KeepsListPlace: ViewModifier {
    let key: String
    @Environment(\.screenMemory) private var memory
    func body(content: Content) -> some View {
        content.background { if let memory { ListPlace(key: key, memory: memory) } }
    }
}

extension View {
    /// Keeps a `List`'s scroll position under `key` (begin it with the destination's name, so a second tap on the destination forgets it).
    func keepsListPlace(_ key: String) -> some View { modifier(KeepsListPlace(key: key)) }
}
