import Testing
import SwiftUI
@testable import REDDY

/// The accent a person picks in Settings is drawn as text, underlines and icons over every theme's surfaces. Each of the 21 accents must stay visible on each theme (3:1 for interface parts, the WCAG minimum).
@MainActor struct ThemeAccentContrastTests {
    private func hex(_ c: Color) -> UInt32 {
        let r = c.resolve(in: EnvironmentValues())
        func b(_ v: Float) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return (b(r.red) << 16) | (b(r.green) << 8) | b(r.blue)
    }

    @Test func everyPickedAccentIsVisibleOnEveryThemeSurface() {
        var failures: [String] = []
        for theme in AppTheme.allCases where theme != .custom {
            let p = theme.palette
            for accent in AccentChoice.allCases where accent != .system && accent != .coral {
                let shown = ColorTokens.visibleAccent(accent.color, onSurfaces: [p.background, p.surface, p.card])
                let a = hex(shown)
                for (name, surface) in [("background", p.background), ("card", p.card), ("surface", p.surface)] where ThemeContrastTests.ratio(a, surface) < 3 {
                    failures.append("\(accent.rawValue) on \(theme.rawValue) \(name): \(String(format: "%.2f", ThemeContrastTests.ratio(a, surface)))")
                }
            }
        }
        #expect(failures.isEmpty, "\(failures.prefix(12).joined(separator: "; ")) (\(failures.count) in all)")
    }

    @Test func accentTextMeetsFourPointFiveWhileTheIndicatorKeepsMoreOfTheChosenColour() {
        var failures: [String] = []
        for theme in AppTheme.allCases where theme != .custom {
            let p = theme.palette
            for accent in AccentChoice.allCases where accent != .system && accent != .coral {
                let surfaces = [p.background, p.surface, p.card]
                let text = hex(ColorTokens.visibleAccent(accent.color, onSurfaces: surfaces, minimum: 4.5))
                for s in surfaces where ThemeContrastTests.ratio(text, s) < 4.5 { failures.append("\(accent.rawValue) text on \(theme.rawValue): \(String(format: "%.2f", ThemeContrastTests.ratio(text, s)))") }
                // the 4.5 form is never darker than the 3 form, and an accent already at 4.5 is untouched
                let mark = hex(ColorTokens.visibleAccent(accent.color, onSurfaces: surfaces))
                #expect(ThemeContrastTests.ratio(text, p.background) >= ThemeContrastTests.ratio(mark, p.background) - 0.001)
            }
        }
        #expect(failures.isEmpty, "\(failures.prefix(8).joined(separator: "; ")) (\(failures.count) in all)")
        // the theme's own accent as text: the default accent of every theme, read as text on its surfaces
        for theme in AppTheme.allCases where theme != .custom {
            let p = theme.palette
            let shown = hex(ColorTokens.visibleAccent(Color(hex: p.accent), onSurfaces: [p.background, p.surface, p.card], minimum: 4.5))
            for s in [p.background, p.surface, p.card] { #expect(ThemeContrastTests.ratio(shown, s) >= 4.5, "\(theme.rawValue) own accent as text on \(s)") }
        }
    }

    @Test func anAccentThatIsAlreadyVisibleIsLeftExactlyAsChosen() {
        let blue = AccentChoice.blue.color
        #expect(hex(ColorTokens.visibleAccent(blue, onSurfaces: [AppTheme.cinematic.palette.background])) == hex(blue))
    }

    /// Text on a solid accent fill (a selected chip, a primary button) is dark or light ink picked from the accent itself: 4.5:1 for every accent, as drawn on every theme.
    @Test func theLabelOnAnAccentFilledControlIsReadableOnEveryAccent() {
        var failures: [String] = []
        for theme in AppTheme.allCases where theme != .custom {
            let p = theme.palette
            for accent in AccentChoice.allCases where accent != .system && accent != .coral {
                let fill = ColorTokens.visibleAccent(accent.color, onSurfaces: [p.background, p.surface, p.card])
                let ink = ColorTokens.onAccent(fill)
                let r = ThemeContrastTests.ratio(hex(ink), hex(fill))
                if r < 4.5 { failures.append("\(accent.rawValue) on \(theme.rawValue): \(String(format: "%.2f", r))") }
            }
        }
        #expect(failures.isEmpty, "\(failures.prefix(12).joined(separator: "; ")) (\(failures.count) in all)")
    }
}
