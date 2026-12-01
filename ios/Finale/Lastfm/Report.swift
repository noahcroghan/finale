import Foundation

// Listening reports like the ones on www.last.fm/user/<name>/listening-report.
// Last.fm only shows them on its website, so they're worked out from scrobbles.

nonisolated enum ReportKind: String, CaseIterable, Codable {
    case week, month, year

    var title: String { rawValue.capitalized }

    var component: Calendar.Component {
        switch self {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }

    /// Each bar of the headline chart is a day, or a month in a yearly report.
    var bucketComponent: Calendar.Component { self == .year ? .month : .day }
}

/// A calendar week, month, or year.
nonisolated struct ReportPeriod: Hashable {
    let kind: ReportKind
    let start: Date

    private static var calendar: Calendar { .autoupdatingCurrent }
    private var calendar: Calendar { Self.calendar }

    init(_ kind: ReportKind, containing date: Date) {
        self.kind = kind
        start = Self.calendar.dateInterval(of: kind.component, for: date)!.start
    }

    /// The last period that has ended, which is what Last.fm shows.
    static func latest(_ kind: ReportKind) -> ReportPeriod {
        ReportPeriod(kind, containing: .now).previous
    }

    var end: Date { calendar.date(byAdding: kind.component, value: 1, to: start)! }
    var interval: DateInterval { DateInterval(start: start, end: end) }
    var previous: ReportPeriod { ReportPeriod(kind, containing: start.addingTimeInterval(-1)) }
    var next: ReportPeriod { ReportPeriod(kind, containing: end) }
    var hasStarted: Bool { start <= .now }
    var hasEnded: Bool { end <= .now }

    var title: String {
        switch kind {
        case .week:
            let last = calendar.date(byAdding: .day, value: -1, to: end)!
            return "\(start.formatted(.dateTime.day().month())) – \(last.formatted(.dateTime.day().month().year()))"
        case .month:
            return start.formatted(.dateTime.month(.wide).year())
        case .year:
            return start.formatted(.dateTime.year())
        }
    }

    /// Names this period in a chart legend.
    var seriesName: String {
        switch kind {
        case .week: start.formatted(.dateTime.day().month())
        case .month: start.formatted(.dateTime.month(.wide))
        case .year: title
        }
    }

    /// Names this period as the one being compared with, as in "vs. 286 (last week)".
    var comparisonName: String {
        switch kind {
        case .week: "previous week"
        case .month: start.formatted(.dateTime.month(.wide))
        case .year: title
        }
    }

    var bucketCount: Int {
        calendar.dateComponents([kind.bucketComponent], from: start, to: end).value(for: kind.bucketComponent)!
    }

    func bucketStart(_ index: Int) -> Date {
        calendar.date(byAdding: kind.bucketComponent, value: index, to: start)!
    }

    func bucket(for date: Date) -> Int {
        let unit = kind.bucketComponent
        return calendar.dateComponents([unit], from: start, to: calendar.startOfDay(for: date)).value(for: unit)!
    }

    func bucketLabel(_ index: Int) -> String {
        let date = bucketStart(index)
        switch kind {
        case .week: return date.formatted(.dateTime.weekday())
        case .month: return date.formatted(.dateTime.day())
        case .year: return date.formatted(.dateTime.month())
        }
    }

    /// Days so far, for averages.
    var elapsedDays: Int {
        let to = min(end, .now)
        return max(1, Int((to.timeIntervalSince(start) / 86_400).rounded(.up)))
    }
}

/// Everything in a report that comes from the period's scrobbles.
nonisolated struct ReportStats: Codable {
    nonisolated struct Item: Codable {
        var name: String
        var artist: String
        var album: String?
    }

    nonisolated struct ArtistBuckets: Codable {
        var name: String
        var counts: [Int]
    }

    var scrobbles = 0
    var artists = 0
    var albums = 0
    var tracks = 0
    /// Scrobbles in each day, or each month in a yearly report.
    var buckets: [Int]
    var bucketArtists: [Int]
    var bucketAlbums: [Int]
    var bucketTracks: [Int]
    /// Scrobbles on each day of the week, starting on Monday.
    var weekdays = Array(repeating: 0, count: 7)
    /// Scrobbles in each hour of the day.
    var hours = Array(repeating: 0, count: 24)
    var mostActiveDay: Date?
    var mostActiveDayCount = 0
    var longestStreak = 0
    var averagePerDay = 0
    var firstScrobble: Item?
    /// The most played artists' scrobbles in each bucket, for the top tags chart.
    var topArtists: [ArtistBuckets] = []

    init(scrobbles tracks: [Track], period: ReportPeriod) {
        let calendar = Calendar.autoupdatingCurrent
        let count = period.bucketCount
        buckets = Array(repeating: 0, count: count)
        var artistSets = Array(repeating: Set<String>(), count: count)
        var albumSets = Array(repeating: Set<String>(), count: count)
        var trackSets = Array(repeating: Set<String>(), count: count)
        var artistCounts: [String: (name: String, counts: [Int])] = [:]
        var days: [Date: Int] = [:]
        var first: (date: Date, track: Track)?

        for track in tracks {
            guard let date = track.date, period.interval.contains(date) else { continue }
            let bucket = min(max(period.bucket(for: date), 0), count - 1)
            // Last.fm treats names that differ only in case as the same.
            let artist = track.artist.lowercased()
            buckets[bucket] += 1
            artistSets[bucket].insert(artist)
            if let album = track.album, !album.isEmpty {
                albumSets[bucket].insert("\(artist)\u{0}\(album.lowercased())")
            }
            trackSets[bucket].insert("\(artist)\u{0}\(track.name.lowercased())")
            artistCounts[artist, default: (track.artist, Array(repeating: 0, count: count))].counts[bucket] += 1

            let weekday = calendar.component(.weekday, from: date)
            weekdays[(weekday + 5) % 7] += 1
            hours[calendar.component(.hour, from: date)] += 1
            days[calendar.startOfDay(for: date), default: 0] += 1
            if first == nil || date < first!.date {
                first = (date, track)
            }
        }

        self.scrobbles = buckets.reduce(0, +)
        artists = artistSets.reduce(into: Set()) { $0.formUnion($1) }.count
        albums = albumSets.reduce(into: Set()) { $0.formUnion($1) }.count
        self.tracks = trackSets.reduce(into: Set()) { $0.formUnion($1) }.count
        bucketArtists = artistSets.map(\.count)
        bucketAlbums = albumSets.map(\.count)
        bucketTracks = trackSets.map(\.count)

        if let (day, count) = days.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }) {
            mostActiveDay = day
            mostActiveDayCount = count
        }
        var streak = 0
        var day = period.start
        while day < period.end {
            streak = days[day] != nil ? streak + 1 : 0
            longestStreak = max(longestStreak, streak)
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        averagePerDay = Int((Double(scrobbles) / Double(period.elapsedDays)).rounded())
        firstScrobble = first.map { Item(name: $0.track.name, artist: $0.track.artist, album: $0.track.album) }
        topArtists = artistCounts.values
            .sorted { $0.counts.reduce(0, +) > $1.counts.reduce(0, +) }
            .prefix(25)
            .map { ArtistBuckets(name: $0.name, counts: $0.counts) }
    }
}

/// Saves stats for periods that can no longer change, since a year of scrobbles takes a while to load.
nonisolated enum ReportCache {
    private static let directory = URL.cachesDirectory.appending(path: "reports-v1")

    private static func fileURL(_ username: String, _ period: ReportPeriod) -> URL {
        directory.appending(path: "\(username.lowercased())-\(period.kind.rawValue)-\(Int(period.start.timeIntervalSince1970)).json")
    }

    static func stats(_ username: String, _ period: ReportPeriod) -> ReportStats? {
        guard let data = try? Data(contentsOf: fileURL(username, period)) else { return nil }
        return try? JSONDecoder().decode(ReportStats.self, from: data)
    }

    static func save(_ stats: ReportStats, _ username: String, _ period: ReportPeriod) {
        // Scrobbles from the last 14 days can still be added, edited, or deleted.
        guard period.end < Date.now.addingTimeInterval(-14 * 86_400) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(stats).write(to: fileURL(username, period), options: .atomic)
    }
}

/// A tag's share of listening in each bucket.
nonisolated struct TagSeries: Identifiable {
    var name: String
    var values: [Double]
    var id: String { name }
}

/// Loads a report piece by piece, so the quick parts show while the scrobbles load.
@Observable
final class ReportModel {
    let username: String
    let period: ReportPeriod

    var total: Int?
    var previousTotal: Int?
    var topArtists: [Artist]?
    var topAlbums: [Album]?
    var topTracks: [Track]?
    var stats: ReportStats?
    var previousStats: ReportStats?
    var tags: [TagSeries]?
    var lovedCount: Int?
    var previousLovedCount: Int?
    /// Pages of scrobbles loaded so far.
    var progress: (loaded: Int, total: Int)?
    var error: Error?

    init(username: String, period: ReportPeriod) {
        self.username = username
        self.period = period
    }

    func load() async {
        error = nil
        async let summary: Void = loadSummary()
        async let stats: Void = loadStats()
        async let loved: Void = loadLoved()
        _ = await (summary, stats, loved)
    }

    private func loadSummary() async {
        await attempt {
            async let total = Lastfm.scrobbleCount(username, in: period.interval)
            async let previousTotal = Lastfm.scrobbleCount(username, in: period.previous.interval)
            async let artists = Lastfm.topArtists(username, in: period.interval)
            async let albums = Lastfm.topAlbums(username, in: period.interval)
            async let tracks = Lastfm.topTracks(username, in: period.interval)
            self.total = try await total
            self.previousTotal = try await previousTotal
            topArtists = Array(try await artists.prefix(5))
            topAlbums = Array(try await albums.prefix(5))
            topTracks = Array(try await tracks.prefix(5))
        }
    }

    private func loadStats() async {
        await attempt {
            let stats = try await stats(for: period)
            self.stats = stats
            async let tags: Void = loadTags(stats)
            previousStats = try await self.stats(for: period.previous)
            await tags
        }
        progress = nil
    }

    private func stats(for period: ReportPeriod) async throws -> ReportStats {
        if let stats = ReportCache.stats(username, period) { return stats }
        let done = progress?.total ?? 0
        let scrobbles = try await Lastfm.scrobbles(username, in: period.interval) { loaded, total in
            progress = (done + loaded, done + total)
        }
        let stats = ReportStats(scrobbles: scrobbles, period: period)
        ReportCache.save(stats, username, period)
        return stats
    }

    /// Weights each top artist's tags by how much they were played in each bucket.
    private func loadTags(_ stats: ReportStats) async {
        var totals: [String: [Double]] = [:]
        for artist in stats.topArtists {
            guard let tags = try? await Lastfm.tags(for: artist.name) else { continue }
            let useful = tags.filter { tag in
                let name = tag.name.lowercased()
                return tag.count > 0 && name != "seen live" && name != artist.name.lowercased()
            }
            for tag in useful.prefix(5) {
                let name = tag.name.lowercased()
                var values = totals[name] ?? Array(repeating: 0, count: artist.counts.count)
                for (index, count) in artist.counts.enumerated() {
                    values[index] += Double(count) * Double(tag.count) / 100
                }
                totals[name] = values
            }
        }
        tags = totals
            .sorted { $0.value.reduce(0, +) > $1.value.reduce(0, +) }
            .prefix(7)
            .map { TagSeries(name: $0.key, values: $0.value) }
    }

    /// Loved tracks are newest first, so this reads pages until it passes the previous period.
    private func loadLoved() async {
        await attempt {
            var current = 0
            var previous = 0
            pages: for page in 1... {
                let tracks = try await Lastfm.lovedTracks(username, page: page)
                for track in tracks {
                    guard let date = track.date else { continue }
                    if date < period.previous.start { break pages }
                    if period.interval.contains(date) { current += 1 }
                    if period.previous.interval.contains(date) { previous += 1 }
                }
                if tracks.count < Lastfm.pageSize { break }
            }
            lovedCount = current
            previousLovedCount = previous
        }
    }

    private func attempt(_ work: () async throws -> Void) async {
        do {
            try await work()
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if self.error == nil { self.error = error }
        }
    }
}
