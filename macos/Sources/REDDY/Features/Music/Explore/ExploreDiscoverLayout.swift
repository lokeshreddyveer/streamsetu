import SwiftUI

/// Which sections are hidden and in what order the rest come, by section id (`DiscoverRegistry`). Stored on this Mac; a damaged value gives the defaults, and an order saved before Section 1.1 is carried over.
struct ExploreDiscoverLayout: Codable, Equatable, Sendable {
    var order: [String] = DiscoverRegistry.defaultOrder
    var hidden: Set<String> = []
    static let key = "music.explore.discoverLayout"

    /// The order with old ids carried over, repeats dropped, ids that no longer exist dropped, and any section missing from a stored value put back (a section added later still appears).
    func completed() -> ExploreDiscoverLayout {
        var l = self
        l.order = l.order.map(DiscoverRegistry.migrated)
        l.hidden = Set(l.hidden.map(DiscoverRegistry.migrated))
        l.order = l.order.reduce(into: [String]()) { if !$0.contains($1), DiscoverRegistry.descriptor($1) != nil { $0.append($1) } }
        for id in DiscoverRegistry.defaultOrder where !l.order.contains(id) { l.order.append(id) }
        return l
    }

    static func load(_ defaults: UserDefaults) -> ExploreDiscoverLayout {
        guard let data = defaults.data(forKey: key), let l = try? JSONDecoder().decode(ExploreDiscoverLayout.self, from: data) else { return ExploreDiscoverLayout() }
        return l.completed()
    }
    func save(_ defaults: UserDefaults) { if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) } }

    /// Drag to reorder: `visible` is the list the person sees (in order); the sections in it take their new places among the others, which stay where they are.
    mutating func reorder(visible: [String], from: IndexSet, to: Int) {
        var moved = visible
        moved.move(fromOffsets: from, toOffset: to)
        var next = moved.makeIterator()
        let shown = Set(visible)
        order = order.map { shown.contains($0) ? (next.next() ?? $0) : $0 }
    }

    mutating func move(_ id: String, by delta: Int) {
        guard let i = order.firstIndex(of: id), order.indices.contains(i + delta) else { return }
        order.swapAt(i, i + delta)
    }
}

/// The list behind "Customize Discover": the sections shown (drag to reorder, or move up and down, or hide) and the sections hidden (restore). Every section the sources can fill is in one of the two. The changes are a draft:
/// Done keeps them, closing the list any other way leaves Discover as it was. Reset to default puts the draft back to the original order with everything shown.
struct ExploreCustomizePopover: View {
    @Bindable var model: ExploreModel
    var dismiss: () -> Void = {}
    @State private var draft: ExploreDiscoverLayout

    init(model: ExploreModel, dismiss: @escaping () -> Void = {}) {
        self.model = model; self.dismiss = dismiss; _draft = State(initialValue: model.discoverLayout)
    }

    private func title(_ id: String) -> String { DiscoverRegistry.descriptor(id)?.title ?? id }

    var body: some View {
        let available = draft.order.filter { model.isAvailable($0) }
        let shown = available.filter { !draft.hidden.contains($0) }
        let hidden = available.filter { draft.hidden.contains($0) }
        VStack(alignment: .leading, spacing: MusicSpace.sm) {
            Text(Localized.string("Customize Discover")).font(Typography.bodyMedium)
            List {
                Section(Localized.string("Visible sections")) {
                    ForEach(shown, id: \.self) { id in
                        HStack(spacing: MusicSpace.xs) {
                            Image(systemName: "line.3.horizontal").foregroundStyle(ColorTokens.textTertiary).accessibilityHidden(true)
                            Text(verbatim: title(id))
                            Spacer(minLength: 8)
                            Button { draft.move(id, by: -1) } label: { Image(systemName: "chevron.up") }.buttonStyle(.plain).disabled(id == shown.first).atlas("control.music.exploreCustomizeMove")
                                .accessibilityLabel(Localized.string("Move %@ up", title(id)))
                            Button { draft.move(id, by: 1) } label: { Image(systemName: "chevron.down") }.buttonStyle(.plain).disabled(id == shown.last).atlas("control.music.exploreCustomizeMove")
                                .accessibilityLabel(Localized.string("Move %@ down", title(id)))
                            Button { draft.hidden.insert(id) } label: { Image(systemName: "eye.slash") }.buttonStyle(.plain).atlas("control.music.exploreCustomizeShelf")
                                .accessibilityLabel(Localized.string("Hide %@", title(id)))
                        }
                    }
                    .onMove { from, to in draft.reorder(visible: shown, from: from, to: to) }
                }
                if !hidden.isEmpty {
                    Section(Localized.string("Hidden sections")) {
                        ForEach(hidden, id: \.self) { id in
                            HStack {
                                Text(verbatim: title(id)).foregroundStyle(ColorTokens.textSecondary)
                                Spacer(minLength: 8)
                                Button(Localized.string("Restore")) { draft.hidden.remove(id) }.musicButton(.tertiary, size: .compact).atlas("control.music.exploreCustomizeRestore")
                            }
                        }
                    }
                }
            }
            .listStyle(.plain).frame(height: 360)
            Text(Localized.string("Your library and your history stay separate: this only changes what Explore shows.")).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
            HStack {
                Button(Localized.string("Reset to default")) { draft = ExploreDiscoverLayout() }.musicButton(.tertiary, size: .compact).atlas("control.music.exploreCustomizeRestore")
                Spacer()
                Button(Localized.string("Done")) { model.commitDiscoverLayout(draft); dismiss() }.musicButton(.primary, size: .compact).keyboardShortcut(.defaultAction).atlas("control.music.exploreCustomizeDone")
            }
        }.padding(MusicSpace.md).frame(width: 380)
    }
}
