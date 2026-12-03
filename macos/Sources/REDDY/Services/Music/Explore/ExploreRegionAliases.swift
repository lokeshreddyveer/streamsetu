import Foundation

/// Short and informal forms of country names that services use in their own titles ("Top UK"), which the system's English region names do not carry. DATA, not code: a form is used only when it names a
/// region the app lists (a form for a region that is not listed adds nothing), and a service's title that matches neither the system's name nor one of these is simply not matched.
enum ExploreRegionAliases {
    static let shortForms: [String: String] = [
        "UK": "gb", "USA": "us", "US": "us", "South Korea": "kr", "Korea": "kr", "Ivory Coast": "ci", "Czech Republic": "cz", "UAE": "ae", "United Arab Emirates": "ae",
        "Russia": "ru", "Vietnam": "vn", "Turkey": "tr", "Taiwan": "tw", "Hong Kong": "hk", "Macedonia": "mk", "Palestine": "ps", "Congo": "cg",
    ]
}
