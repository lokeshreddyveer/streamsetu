import Testing
import Foundation
@testable import REDDY

/// LEVEL 1. Every language the picker offers, crossed with every place the page offers and with the world, every chart type and every genre case, planned against a fixed set of capabilities.
/// Nothing is asked of a network; the point is that no combination can break the rules the page rests on:
///   - a country's chart is never shown under a language's name, and a language's list is never a country's chart;
///   - a source's own list for a language answers a country only when that list is the country's own dataset;
///   - a source is asked only for what it gives for the place, never for more rows than it gives;
///   - a genre reaches only the source whose taxonomy it belongs to, and no source shows an uncut chart under a genre;
///   - a combination with no list says why and offers only ways on that really have a list, and none is applied by itself.
@Suite("Explore: every language, place and filter (level 1, deterministic)")
struct ExploreWorldwideMatrixTests {
    static let places: [String] = [MusicDiscoveryRegion.worldwide] + ExploreRegions.places().map(\.code)
    static let languages: [String] = MusicLanguage.pickable.map(\.rawValue)

    /// Capabilities with learned tables that cover some places and not others, so both cases are exercised.
    static let registry: ExploreCapabilityRegistry = {
        var learned = ExploreLearnedTables()
        let codes = ExploreRegions.places().map(\.code)
        for (i, c) in codes.enumerated() where i % 2 == 0 { learned.deezerCharts[c] = "pl\(i)" }
        for (i, c) in codes.enumerated() where i % 3 == 0 { learned.youTubeCountries.insert(c) }
        learned.deezerGenres = [ExploreGenre(id: "deezer:10", name: "Parent", parent: nil), ExploreGenre(id: "deezer:11", name: "Child", parent: nil)]
        return .builtIn(learned: learned)
    }()

    private func plan(_ region: String, _ languages: [String] = [], type: ExploreChartType = .songs, genre: String? = nil) -> ExplorePlan {
        ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: region, languages: languages, type: type, genre: genre), registry: Self.registry)
    }

    @Test func theMatrixIsAsBigAsTheAppSays() {
        #expect(Self.languages.count >= 200 && Self.languages.count == MusicLanguage.allCases.count - 1, "every language but the Latin-letters marker")
        #expect(Self.places.count > 240, "the world and every place, without groupings such as the EU or the UN")
        #expect(!Self.places.contains(where: { ["eu", "un", "ez", "qo"].contains($0) }), "a grouping of places is not a place")
    }

    @Test func aLanguageChoiceNeverGivesACountryChartAndAlwaysSaysWhatItIs() {
        var checked = 0
        for region in Self.places {
            for raw in Self.languages {
                let p = plan(region, [raw])
                for source in p.plans {
                    switch source.scope {
                    case .region: Issue.record("\(region)+\(raw): a country chart under a language choice (\(source.providerID))")
                    case .languageCollection(let l): if l != raw { Issue.record("\(region)+\(raw): a list of another language (\(l))") }
                    case .verifiedLanguage(let l, let r):
                        if !l.split(separator: ",").map(String.init).contains(raw) { Issue.record("\(region)+\(raw): checked for another language") }
                        if r != region { Issue.record("\(region)+\(raw): checked over another place (\(r))") }
                    }
                    if source.region != region { Issue.record("\(region)+\(raw): asked for another place (\(source.region))") }
                    checked += 1
                }
            }
        }
        #expect(checked >= Self.places.count * Self.languages.count, Comment(rawValue: "every language in every place has at least one plan (checked \(checked))"))
    }

    @Test func aSourcesOwnLanguageListAnswersACountryOnlyWhenItIsThatCountrysOwn() {
        for region in Self.places where !region.isEmpty {
            for raw in Self.languages {
                for source in plan(region, [raw]).plans {
                    guard case .languageCollection = source.scope else { continue }
                    let cap = Self.registry.capability(source.providerID)
                    if !(cap?.collectionsAreRegional ?? false) || !(cap?.serves(region: region) ?? false) {
                        Issue.record("\(region)+\(raw): \(source.providerID)'s worldwide list was used for a country")
                    }
                }
            }
        }
    }

    @Test func everyPlaceAndTypeHasAListOrAReason() {
        for region in Self.places {
            for type in ExploreChartType.allCases where type != .videos {
                let p = plan(region, type: type)
                if p.plans.isEmpty { #expect(p.unavailable != nil, "\(region)/\(type): no source and no reason") }
                else { #expect(p.unavailable == nil) }
            }
        }
    }

    @Test func aSourceIsAskedOnlyForWhatItGivesForThePlace() {
        for region in Self.places {
            for type in ExploreChartType.allCases {
                for source in plan(region, type: type).plans {
                    let cap = Self.registry.capability(source.providerID)!
                    #expect(cap.types(forRegion: region).contains(type), "\(region)/\(type): \(source.providerID) does not give it")
                    #expect(source.limit <= cap.maxRows, "\(region)/\(type): \(source.providerID) asked for \(source.limit), it gives \(cap.maxRows)")
                    #expect(cap.serves(region: region), "\(region)/\(type): \(source.providerID) does not serve the place")
                    if let w = source.window { #expect(cap.windows.contains(w)) }
                }
            }
        }
    }

    @Test func aGenreReachesOnlyTheSourceItBelongsToAndNothingIsShownUncut() {
        for region in Self.places {
            for genre in [nil, "deezer:10", "g:child", "someone-else:5", "rock"] {
                let p = plan(region, genre: genre)
                for source in p.plans {
                    if let genre {
                        #expect(source.genre == (genre == "g:child" ? "deezer:11" : genre), "\(region)/\(genre): \(source.providerID) was asked without the genre")
                        #expect(Self.registry.capability(source.providerID)?.appliesGenre(genre) == true, "\(region)/\(genre): \(source.providerID) cannot cut to it")
                    } else { #expect(source.genre == nil) }
                }
                if genre == "someone-else:5" || genre == "rock" { #expect(p.plans.isEmpty && p.unavailable == .noSourceForGenre, "\(region)/\(genre!): a genre no source owns must give a reason, not a chart") }
            }
        }
    }

    @Test func everyWayOnThatIsOfferedHasAListAndNoneIsTheChoiceItself() {
        var offered = 0
        for region in Self.places {
            for raw in Self.languages {
                let selection = ExploreSelection(tab: .charts, region: region, languages: [raw])
                let p = ExploreResolver.plan(for: selection, registry: Self.registry)
                for alt in p.alternatives {
                    offered += 1
                    #expect(alt.selection != selection.normalized(), "\(region)+\(raw): an alternative that is the choice itself")
                    #expect(!ExploreResolver.plan(for: alt.selection, registry: Self.registry).plans.isEmpty, "\(region)+\(raw): a way on with no list (\(alt.kind))")
                }
                if p.plans.isEmpty { #expect(p.unavailable != nil) }
            }
        }
        #expect(offered > 0)
    }

    @Test func aLanguageIsNeverCheckedOnlyOverTheFirstFiftySongs() {
        for region in Self.places {
            for source in plan(region, ["spanish"]).plans {
                guard case .verifyRows = source.languageMode else { continue }
                let cap = Self.registry.capability(source.providerID)!
                #expect(source.limit == cap.maxRows, "\(region): a checked chart reads as deep as \(source.providerID) gives (\(cap.maxRows)), not \(source.limit)")
            }
        }
    }
}
