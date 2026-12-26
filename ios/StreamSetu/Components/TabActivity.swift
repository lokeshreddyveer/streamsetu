import SwiftUI

private struct TabActiveKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// True when the screen this view belongs to is the one on show. The tabs stay built after they are first opened (so their scroll position and open pages are remembered) and are
    /// only hidden, so a hidden tab is still "on screen" as far as SwiftUI knows. Anything that runs by itself (a slideshow, a clock, polling) must stop while this is false.
    var tabActive: Bool {
        get { self[TabActiveKey.self] }
        set { self[TabActiveKey.self] = newValue }
    }
}

/// A load that follows an input (usually the catalogue's version) but waits while the screen is hidden: a hidden tab keeps its pages, and every one of them used to read
/// again for each small edit made elsewhere. The load for the newest input runs when the screen is on show again.
private struct TaskWhenShown<ID: Equatable>: ViewModifier {
    let id: ID
    let work: () async -> Void
    @Environment(\.tabActive) private var tabActive
    @State private var ran: ID?
    func body(content: Content) -> some View {
        let live = tabActive || ran == nil
        content.task(id: live ? id : (ran ?? id)) { ran = id; await work() }
    }
}

extension View {
    /// `task(id:)` that does not start a new run while this screen's tab is hidden (see `tabActive`); the first run is never held.
    func taskWhenShown<ID: Equatable>(id: ID, _ work: @escaping () async -> Void) -> some View { modifier(TaskWhenShown(id: id, work: work)) }
}
