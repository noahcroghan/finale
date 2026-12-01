import Foundation

/// A listening report as the views show it. Reports from the Last.fm website decode straight from
/// `ReportPage.js`'s JSON. Reports built from the API (`ReportModel`) fill in what the API allows,
/// leaving the rest empty so those sections don't show. Links are website URLs in both cases, and
/// `ReportLink` turns the ones the app can show itself into app pages.
nonisolated struct ReportContent: Decodable {
    var headline: Headline
    var overview: [Overview] = []
    var albumGrid: [GridAlbum] = []
    var newItems: [NewItems] = []
    var facts: [Fact] = []
    var weekdays: Weekdays?
    var hours: [Int] = []
    var tags: Tags?
    var countries: [Country] = []
    var decades: [Decade] = []
    var fingerprint: [Fingerprint] = []
    var ratio: Ratio?
    var quickFacts: [QuickFact] = []
    var leaderboards: [Leaderboard] = []

    nonisolated struct Change: Decodable, Hashable {
        enum Direction: String, Decodable { case up, down, none }
        var text: String
        var direction: Direction
    }

    /// A bar in the headline or weekday chart, with its tooltip.
    nonisolated struct Bar: Decodable, Hashable {
        var label: String?
        var value: Int
        var title: String?
        var valueText: String?
        var libraryURL: String?
        var previous: Int?
        var previousTitle: String?
        var previousValueText: String?
        var previousLibraryURL: String?
    }

    nonisolated struct Headline: Decodable {
        var title: String?
        var total: Int?
        var change: Change?
        var peak = false
        var series: String?
        var comparisonSeries: String?
        var bars: [Bar] = []
    }

    nonisolated struct Stat: Decodable, Hashable {
        var title: String?
        var value: String?
    }

    /// An artist, album, or track, with what its popup shows.
    nonisolated struct Item: Decodable, Hashable {
        var kind: String?
        var label: String?
        var name: String?
        var subtitle: String?
        var image: String?
        var stats: [Stat] = []
        /// Running totals of the user's scrobbles, and the global listener average.
        var user: [Int]?
        var global: [Int]?
        var labels: [String]?
        var userLabel: String?
        var globalLabel: String?
        var pageURL: String?
        var libraryURL: String?
    }

    nonisolated struct Overview: Decodable {
        var kind: String
        var count: Int?
        var change: Change?
        var peak = false
        var bars: [Int] = []
        var items: [Item] = []
        var fullChartURL: String?
    }

    nonisolated struct GridAlbum: Decodable, Hashable {
        var name: String?
        var artist: String?
        var image: String?
    }

    nonisolated struct NewItems: Decodable {
        var title: String?
        var percent: String?
        var change: Change?
        var item: Item?
    }

    nonisolated struct Fact: Decodable {
        var text: String
        var highlights: [String] = []
        var image: String?
        var item: Item?
    }

    nonisolated struct Weekdays: Decodable {
        var legend: [String] = []
        var bars: [Bar] = []
    }

    nonisolated struct Tags: Decodable {
        var labels: [String] = []
        var series: [TagSeries] = []
    }

    nonisolated struct Country: Decodable, Hashable {
        var code: String
        var name: String?
        var rank: Int?
        var artist: String?
        var image: String?
        var artistURL: String?
        var scrobbles: Int
    }

    nonisolated struct Decade: Decodable, Hashable {
        var name: String?
        var scrobbles: Int
        var isTop = false
        var item: Item?
    }

    nonisolated struct Fingerprint: Decodable, Hashable {
        var category: String?
        var explanation: String?
        var user: Int
        var global: Int
        var valueText: String?
    }

    nonisolated struct Ratio: Decodable {
        var tracks: Int
        var albums: Int
        var artists: Int
        var comparisons: [String?] = []
    }

    nonisolated struct QuickFact: Decodable, Hashable {
        var title: String?
        var peak = false
        var value: String?
        var detail: String?
        var change: Change?
        var comparison: String?
        var url: String?
    }

    nonisolated struct Leaderboard: Decodable {
        var title: String?
        var rank: String?
        var comparison: String?
        var direction: Change.Direction = .none
        var entries: [Entry] = []

        nonisolated struct Entry: Decodable, Hashable {
            var username: String?
            var value: String?
            var avatar: String?
            var image: String?
            var rank: Int?
            var caption: String?
            var artist: String?
        }
    }
}

nonisolated extension ReportContent.Item {
    enum Kind { case artist, album, track }

    /// Country and decade popups don't say what they show, but their labels do.
    var resolvedKind: Kind {
        switch kind {
        case "album": return .album
        case "track": return .track
        case "artist": return .artist
        default:
            if label?.contains("Album") == true { return .album }
            if label?.contains("Track") == true { return .track }
            return .artist
        }
    }

    var scrobbles: Int? {
        stats.first { $0.title == "Scrobbles" }?.value.flatMap { Int($0.filter(\.isNumber)) }
    }
}

/// Where a link on the report goes. The app shows library pages itself, using the API.
nonisolated enum ReportLink: Hashable {
    /// Scrobbles in a day or month, from the headline chart and quick facts.
    case scrobbles(username: String, DateInterval)
    /// The full chart behind a top items card.
    case chart(username: String, kind: String, DateInterval)
    case loved(username: String)
    case web(URL)

    init?(_ string: String?) {
        guard let string, let url = URL(string: string, relativeTo: URL(string: "https://www.last.fm")) else {
            return nil
        }
        let parts = url.path.split(separator: "/").map(String.init)
        let query = Dictionary(
            (URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
            uniquingKeysWith: { $1 }
        )
        let from = query["from"].flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:))
        guard parts.count >= 3, parts[0] == "user", let username = parts[1].removingPercentEncoding else {
            self = .web(url.absoluteURL)
            return
        }
        switch (parts[2], parts.count) {
        case ("library", 3):
            // e.g. /user/<name>/library?from=1737871200&rangetype=1day
            let component: Calendar.Component? = switch query["rangetype"] {
            case "1day": .day
            case "1month": .month
            case "1year": .year
            default: nil
            }
            if let from, let component, let end = Calendar.autoupdatingCurrent.date(byAdding: component, value: 1, to: from) {
                self = .scrobbles(username: username, DateInterval(start: from, end: end))
                return
            }
        case ("library", 4) where ["artists", "albums", "tracks"].contains(parts[3]):
            // e.g. /user/<name>/library/artists?from=1735711200&to=1767247200
            if let from, let to = query["to"].flatMap(TimeInterval.init), to > from.timeIntervalSince1970 {
                self = .chart(username: username, kind: parts[3], DateInterval(start: from, end: Date(timeIntervalSince1970: to)))
                return
            }
        case ("loved", 3):
            self = .loved(username: username)
            return
        default:
            break
        }
        self = .web(url.absoluteURL)
    }

    /// The website URL for a library page, which `init` turns back into an app link.
    static func libraryURL(_ username: String, from: Date, range: String) -> String {
        "https://www.last.fm/user/\(Lastfm.encode(username))/library?from=\(Int(from.timeIntervalSince1970))&rangetype=\(range)"
    }
}

/// The image ID in a Last.fm image URL, e.g. ".../i/u/arG/<id>.jpg", for `Artwork`.
nonisolated func imageID(fromURL string: String?) -> String? {
    guard let string, let url = URL(string: string), url.host?.contains("lastfm") == true else { return nil }
    let id = url.deletingPathExtension().lastPathComponent
    return id.count >= 16 && id.allSatisfy(\.isHexDigit) ? id : nil
}
