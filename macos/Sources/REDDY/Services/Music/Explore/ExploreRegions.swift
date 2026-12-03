import Foundation

/// The places Explore can show a chart for, from the system's own region data: a country or territory is a region that sits in a continent and holds no other regions. Groupings (the EU, the Eurozone,
/// the UN, a part of the world) are not places and are never offered. Nothing here names a country.
enum ExploreRegions {
    /// True for a region that is a place (not a grouping of places).
    static func isPlace(_ code: String) -> Bool {
        let r = Locale.Region(code.uppercased())
        return r.continent != nil && r.subRegions.isEmpty
    }

    /// The region codes the app lists, groupings left out, in the order the app lists them.
    static func places() -> [(code: String, name: String)] { MusicDiscoveryRegion.supported.filter { isPlace($0.code) } }

    /// The continent of a place as the system names it (a UN code such as "150"), or nil. The system's Americas is split the way maps are: North America (003, with Central America and the Caribbean) and South America (005).
    static func continent(of code: String) -> String? {
        let region = Locale.Region(code.uppercased())
        guard let id = region.continent?.identifier else { return nil }
        guard id == americas else { return id }
        return region.containingRegion?.identifier == southAmerica ? southAmerica : northAmerica
    }
    static let americas = "019", northAmerica = "003", southAmerica = "005"

    /// The part of a continent a place sits in as the system names it (a UN sub-region such as "034", Southern Asia), or nil when the system gives none or it is the continent itself.
    static func subregion(of code: String) -> String? {
        guard let id = Locale.Region(code.uppercased()).containingRegion?.identifier, let continent = continent(of: code), id != continent, id != americas, id != southAmerica else { return nil }
        return id
    }

    /// The continent's name in the app's language.
    static func continentName(_ id: String) -> String {
        Locale(identifier: Localized.activeCode).localizedString(forRegionCode: id) ?? id
    }

    /// Places grouped by continent, groups and places each in name order.
    static func byContinent(_ places: [(code: String, name: String)]) -> [(continent: String, name: String, places: [(code: String, name: String)])] {
        var groups: [String: [(code: String, name: String)]] = [:]
        for p in places { groups[continent(of: p.code) ?? "", default: []].append(p) }
        return groups.map { (id, list) in (id, continentName(id), list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The continents the places sit in and the sub-regions of each (from the system's region data; none is written here), by name.
    static func regions(of places: [(code: String, name: String)]) -> [(continent: String, regions: [String])] {
        var map: [String: Set<String>] = [:]
        for p in places { if let c = continent(of: p.code) { map[c, default: []]; if let r = subregion(of: p.code) { map[c, default: []].insert(r) } } }
        func byName(_ a: String, _ b: String) -> Bool { continentName(a).localizedCaseInsensitiveCompare(continentName(b)) == .orderedAscending }
        return map.map { ($0.key, $0.value.sorted(by: byName)) }.sorted { byName($0.0, $1.0) }
    }

    /// True when the id names a continent (as `continent(of:)` gives them), false for a sub-region.
    static func isContinent(_ id: String) -> Bool { id == northAmerica || id == southAmerica || Locale.Region(id).containingRegion?.identifier == "001" && id != americas }

    /// The places of a continent or of one of its sub-regions.
    static func places(in id: String, from places: [(code: String, name: String)]) -> [(code: String, name: String)] {
        places.filter { isContinent(id) ? continent(of: $0.code) == id : subregion(of: $0.code) == id }
    }
}
