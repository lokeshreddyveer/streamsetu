import SwiftUI

/// A light selector. With `opensMenu` it is a dropdown trigger (label and a small chevron, no capsule, no border, accent text only when a choice is in it); without, it is a selectable word (accent text when chosen) or, with
/// `link`, a quiet navigation chip (a neutral wash, no border). Hover shows a neutral wash; nothing here is a filled accent block.
struct ExplorePill: View {
    let title: String
    var active = false
    var systemImage: String?
    var opensMenu = true
    var link = false
    let action: () -> Void
    @State private var hovering = false

    private var ink: Color {
        if opensMenu { return active ? ColorTokens.accent : ColorTokens.textSecondary }
        if link { return hovering ? ColorTokens.textPrimary : ColorTokens.textSecondary }
        return active ? ColorTokens.accent : (hovering ? ColorTokens.textPrimary : ColorTokens.textSecondary)
    }
    private var wash: Color {
        if link { return hovering ? ColorTokens.line : ColorTokens.surface.opacity(0.55) }
        return hovering ? ColorTokens.line.opacity(0.6) : .clear
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage { Image(systemName: systemImage).font(.caption) }
                Text(verbatim: title).lineLimit(1)
                if opensMenu { Image(systemName: "chevron.down").font(.caption2).foregroundStyle(ColorTokens.textTertiary) }
            }
            .font(!opensMenu && !link && active ? Typography.bodyMedium.weight(.semibold) : Typography.bodyMedium).foregroundStyle(ink)
            .padding(.horizontal, 10).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(wash))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.exploreKeyboardFocus(corner: 8, action: action).accessibilityAddTraits(active ? .isSelected : []).atlas("control.music.exploreFilterPill")
    }
}

/// The label of a dropdown that is a system `Menu`: text and a small chevron, transparent, a neutral wash on hover, the accent only when a choice other than the default is in it.
struct ExploreDropdownLabel: View {
    let title: String
    var active = false
    @State private var hovering = false
    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: title).lineLimit(1)
            Image(systemName: "chevron.down").font(.caption2).foregroundStyle(ColorTokens.textTertiary)
        }
        .font(Typography.bodyMedium).foregroundStyle(active ? ColorTokens.accent : ColorTokens.textSecondary)
        .padding(.horizontal, 8).frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? ColorTokens.line.opacity(0.6) : .clear))
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .onHover { hovering = $0 }
    }
}

/// A filter the person set, as a small removable chip: a restrained accent tint, no border, an x that removes only this filter. Default values never make a chip.
struct ExploreActiveFilterChip: View {
    let title: String
    let remove: () -> Void
    var body: some View {
        Button(action: remove) {
            HStack(spacing: 4) {
                Text(verbatim: title).lineLimit(1)
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
            }
            .font(Typography.caption).foregroundStyle(ColorTokens.textPrimary)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(ColorTokens.accent.opacity(0.12)))
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain).accessibilityLabel(Localized.string("Remove %@", title)).help(Localized.string("Remove %@", title)).atlas("control.music.exploreFilterChip")
    }
}

/// The row of removable chips for the filters that are on, with Clear all beside them. Nothing is drawn when no filter is on.
struct ExploreActiveFilters: View {
    struct Chip: Identifiable { let id: String; let title: String; let remove: () -> Void }
    let chips: [Chip]
    let clearAll: () -> Void
    var body: some View {
        if !chips.isEmpty {
            MusicChipFlow(spacing: MusicSpace.xs) {
                ForEach(chips) { c in ExploreActiveFilterChip(title: c.title, remove: c.remove) }
                Button(Localized.string("Clear all"), action: clearAll).buttonStyle(.plain).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
                    .padding(.horizontal, 6).atlas("control.music.exploreFilterClearAll")
            }
        }
    }
}

extension View {
    /// A `Menu` drawn as its own label (text then chevron), not the system's borderless menu button, which moves the chevron in front of the text and tints the label with the accent.
    func exploreDropdown() -> some View { menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize() }
}

/// One choice of a few (the kind of chart, the period, a page's parts): words in a row, the chosen one in the primary text colour with a thin accent underline. No track, no capsule, no fill.
struct ExploreSegmented<Value: Hashable>: View {
    let items: [Value]
    let selection: Value
    let title: (Value) -> String
    let select: (Value) -> Void
    var atlasID = "control.music.exploreChartType"

    var body: some View {
        HStack(spacing: 20) {
            ForEach(items, id: \.self) { item in
                let on = item == selection
                Button { select(item) } label: {
                    Text(verbatim: title(item)).font(on ? Typography.bodyMedium.weight(.semibold) : Typography.bodyMedium).foregroundStyle(on ? ColorTokens.textPrimary : ColorTokens.textSecondary)
                        .padding(.vertical, 6)
                        .overlay(alignment: .bottom) { Rectangle().fill(on ? ColorTokens.accent : Color.clear).frame(height: 2) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).exploreKeyboardFocus(corner: 4) { select(item) }.accessibilityAddTraits(on ? .isSelected : []).atlas("control.music.exploreSegment")
            }
        }
    }
}

/// Lets a plain button take the keyboard's focus (Tab, then Return or Space presses it) and draws the accent ring only for keyboard focus, never after a click. Plain buttons are skipped by Tab otherwise.
private struct ExploreKeyboardFocus: ViewModifier {
    let corner: CGFloat
    let action: () -> Void
    @FocusState private var focused: Bool
    @State private var hovering = false
    @State private var keyboard = false

    func body(content: Content) -> some View {
        content
            .focusable().focusEffectDisabled().focused($focused)
            .onHover { hovering = $0 }
            .onChange(of: focused) { _, now in keyboard = now && !hovering }
            .onKeyPress(.return) { keyboard = true; action(); return .handled }
            .onKeyPress(.space) { keyboard = true; action(); return .handled }
            .overlay { if focused && keyboard { RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(ColorTokens.accent, lineWidth: 2).allowsHitTesting(false) } }
    }
}

extension View {
    /// See `ExploreKeyboardFocus`: Tab reaches this control and Return or Space does what a click does.
    func exploreKeyboardFocus(corner: CGFloat = 10, action: @escaping () -> Void) -> some View { modifier(ExploreKeyboardFocus(corner: corner, action: action)) }
}

/// The search field of a directory: compact (30 pt), a light neutral wash with no border, its magnifier and a way to clear it.
struct ExploreSearchField: View {
    let prompt: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(ColorTokens.textTertiary)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(Typography.body)
            if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(ColorTokens.textTertiary) }.buttonStyle(.plain).accessibilityLabel(Localized.string("Clear")).atlas("control.music.exploreSearchClear") }
        }
        .padding(.horizontal, 10).frame(height: 30).frame(maxWidth: 420)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ColorTokens.surface.opacity(0.6)))
        .accessibilityElement(children: .contain)
    }
}
