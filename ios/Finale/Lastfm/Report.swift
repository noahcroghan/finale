import Foundation

// Listening reports like the ones on www.last.fm/user/<name>/listening-report. When the website
// has the report (the latest week and year, plus months and older reports for Last.fm Pro), it's
// read from there by `LastfmWeb.report`. Otherwise it's worked out from scrobbles with the API.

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

/// A report week, month, or year.
nonisolated struct ReportPeriod: Hashable {
    let kind: ReportKind
    let start: Date

    /// Weeks run Friday to Thursday, like Last.fm's weekly reports.
    /// Months and years follow the device's calendar.
    static func calendar(for kind: ReportKind) -> Calendar {
        var calendar = Calendar.autoupdatingCurrent
        if kind == .week { calendar.firstWeekday = 6 }
        return calendar
    }

    private var calendar: Calendar { Self.calendar(for: kind) }

    init(_ kind: ReportKind, containing date: Date) {
        self.kind = kind
        start = Self.calendar(for: kind).dateInterval(of: kind.component, for: date)!.start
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
    var isLatest: Bool { self == .latest(kind) }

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

    /// The previous period as Last.fm names it, as in "vs. 286 (last week)".
    var previousName: String {
        switch kind {
        case .week: "last week"
        case .month: "last month"
        case .year: previous.title
        }
    }

    /// Legend names for this period and the previous one in the headline chart.
    var seriesNames: (current: String, previous: String) {
        switch kind {
        case .week: ("This week", "Last week")
        case .month: ("This month", "Last month")
        case .year: (title, previous.title)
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

    /// A bucket's name in a tooltip, like Last.fm's "Friday" or "Jan 2025".
    func bucketTitle(_ index: Int) -> String {
        let date = bucketStart(index)
        switch kind {
        case .week: return date.formatted(.dateTime.weekday(.wide))
        case .month: return date.formatted(.dateTime.weekday(.wide).day().month())
        case .year: return date.formatted(.dateTime.month().year())
        }
    }

    /// Days so far, for averages.
    var elapsedDays: Int {
        let to = min(end, .now)
        return max(1, Int((to.timeIntervalSince(start) / 86_400).rounded(.up)))
    }

    /// The report's page on the Last.fm website. Only the latest week and year are free.
    func webPath(username: String) -> String {
        let base = "user/\(Lastfm.encode(username))/listening-report"
        if isLatest { return "\(base)/\(kind.rawValue)" }
        let gregorian = Calendar.autoupdatingCurrent
        let year = gregorian.component(.year, from: start)
        switch kind {
        case .year:
            return "\(base)/year/\(year)"
        case .month:
            return "\(base)/year/\(year)/month/\(gregorian.component(.month, from: start))"
        case .week:
            // Last.fm numbers weeks from the first Friday of the year.
            var firstFriday = gregorian.date(from: DateComponents(year: year, month: 1, day: 1))!
            while gregorian.component(.weekday, from: firstFriday) != 6 {
                firstFriday = gregorian.date(byAdding: .day, value: 1, to: firstFriday)!
            }
            let days = gregorian.dateComponents([.day], from: firstFriday, to: start).day ?? 0
            return "\(base)/year/\(year)/week/\(days / 7 + 1)"
        }
    }

    /// Whether a website report is for this period, since its URLs are partly guesses.
    func matches(_ content: ReportContent) -> Bool {
        if kind == .year { return content.headline.title == title }
        guard case .scrobbles(_, let first)? = ReportLink(content.headline.bars.first?.libraryURL) else { return false }
        // The website uses the time zone in the user's Last.fm settings.
        return abs(first.start.timeIntervalSince(start)) < 12 * 3600
    }
}

/// Everything in an API report that comes from the period's scrobbles.
nonisolated struct ReportStats: Codable {
    nonisolated struct Item: Codable {
        var name: String
        var artist: String
        var album: String?
    }

    /// An artist's, album's, or track's scrobbles in each bucket.
    nonisolated struct ItemBuckets: Codable {
        var name: String
        var artist: String?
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
    var topArtists: [ItemBuckets] = []
    var topAlbums: [ItemBuckets] = []
    var topTracks: [ItemBuckets] = []

    init(scrobbles tracks: [Track], period: ReportPeriod) {
        let calendar = Calendar.autoupdatingCurrent
        let count = period.bucketCount
        buckets = Array(repeating: 0, count: count)
        var artistSets = Array(repeating: Set<String>(), count: count)
        var albumSets = Array(repeating: Set<String>(), count: count)
        var trackSets = Array(repeating: Set<String>(), count: count)
        var artistCounts: [String: ItemBuckets] = [:]
        var albumCounts: [String: ItemBuckets] = [:]
        var trackCounts: [String: ItemBuckets] = [:]
        var days: [Date: Int] = [:]
        var first: (date: Date, track: Track)?
        let empty = Array(repeating: 0, count: count)

        for track in tracks {
            guard let date = track.date, period.interval.contains(date) else { continue }
            let bucket = min(max(period.bucket(for: date), 0), count - 1)
            // Last.fm treats names that differ only in case as the same.
            let artist = track.artist.lowercased()
            let trackKey = "\(artist)\u{0}\(track.name.lowercased())"
            buckets[bucket] += 1
            artistSets[bucket].insert(artist)
            artistCounts[artist, default: ItemBuckets(name: track.artist, counts: empty)].counts[bucket] += 1
            if let album = track.album, !album.isEmpty {
                let albumKey = "\(artist)\u{0}\(album.lowercased())"
                albumSets[bucket].insert(albumKey)
                albumCounts[albumKey, default: ItemBuckets(name: album, artist: track.artist, counts: empty)].counts[bucket] += 1
            }
            trackSets[bucket].insert(trackKey)
            trackCounts[trackKey, default: ItemBuckets(name: track.name, artist: track.artist, counts: empty)].counts[bucket] += 1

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

        func top(_ counts: [String: ItemBuckets], _ limit: Int) -> [ItemBuckets] {
            Array(counts.values.sorted { $0.counts.reduce(0, +) > $1.counts.reduce(0, +) }.prefix(limit))
        }
        topArtists = top(artistCounts, 50)
        topAlbums = top(albumCounts, 50)
        topTracks = top(trackCounts, 50)
    }

    /// An item's scrobbles in each bucket, if it was one of the most played.
    func buckets(_ kind: ReportContent.Item.Kind, name: String, artist: String?) -> [Int]? {
        let items = switch kind {
        case .artist: topArtists
        case .album: topAlbums
        case .track: topTracks
        }
        return items.first {
            $0.name.lowercased() == name.lowercased() && (kind == .artist || $0.artist?.lowercased() == artist?.lowercased())
        }?.counts
    }
}

/// Saves reports for periods that can no longer change, since a year of scrobbles takes a while to load.
nonisolated enum ReportCache {
    private static let directory = URL.cachesDirectory.appending(path: "reports-v2")

    private static func fileURL(_ prefix: String, _ username: String, _ period: ReportPeriod) -> URL {
        directory.appending(path: "\(prefix)-\(username.lowercased())-\(period.kind.rawValue)-\(Int(period.start.timeIntervalSince1970)).json")
    }

    /// Scrobbles from the last 14 days can still be added, edited, or deleted.
    private static func isFinal(_ period: ReportPeriod) -> Bool {
        period.end < Date.now.addingTimeInterval(-14 * 86_400)
    }

    static func stats(_ username: String, _ period: ReportPeriod) -> ReportStats? {
        guard let data = try? Data(contentsOf: fileURL("stats", username, period)) else { return nil }
        return try? JSONDecoder().decode(ReportStats.self, from: data)
    }

    static func save(_ stats: ReportStats, _ username: String, _ period: ReportPeriod) {
        guard isFinal(period) else { return }
        write(try? JSONEncoder().encode(stats), to: fileURL("stats", username, period))
    }

    /// A website report, which Last.fm doesn't change once it's out. Recent ones are kept for a few
    /// hours in case scrobbles are edited.
    static func web(_ username: String, _ period: ReportPeriod) -> Data? {
        let url = fileURL("web", username, period)
        guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              isFinal(period) || modified.timeIntervalSinceNow > -6 * 3600
        else { return nil }
        return try? Data(contentsOf: url)
    }

    static func saveWeb(_ data: Data, _ username: String, _ period: ReportPeriod) {
        write(data, to: fileURL("web", username, period))
    }

    private static func write(_ data: Data?, to url: URL) {
        guard let data else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// A tag's share of listening in each bucket.
nonisolated struct TagSeries: Identifiable, Decodable {
    var name: String
    var values: [Double]
    var id: String { name }
}

/// Loads a report from the website, or piece by piece from the API so the quick parts show
/// while the scrobbles load.
@Observable
final class ReportModel {
    enum Source { case website, api }

    let username: String
    let period: ReportPeriod

    private(set) var content: ReportContent?
    private(set) var source: Source?
    /// Pages of scrobbles loaded so far.
    private(set) var progress: (loaded: Int, total: Int)?
    private(set) var error: Error?

    private var total: Int?
    private var previousTotal: Int?
    private var artistChart: [Artist]?
    private var albumChart: [Album]?
    private var trackChart: [Track]?
    private var stats: ReportStats?
    private var previousStats: ReportStats?
    private var tags: [TagSeries]?
    private var lovedCount: Int?
    private var previousLovedCount: Int?

    init(username: String, period: ReportPeriod) {
        self.username = username
        self.period = period
    }

    func load() async {
        error = nil
        if await loadFromWebsite() {
            await fillAlbumGrid()
            return
        }
        source = .api
        async let summary: Void = loadSummary()
        async let stats: Void = loadStats()
        async let loved: Void = loadLoved()
        _ = await (summary, stats, loved)
    }

    // MARK: Website

    private func loadFromWebsite() async -> Bool {
        if let data = ReportCache.web(username, period), use(data) { return true }
        // Monthly and past reports need Last.fm Pro, so stop asking once the website says no.
        let needsPro = !period.isLatest || period.kind == .month
        if needsPro, LastfmWeb.reportsNeedPro { return false }
        do {
            switch try await LastfmWeb.report(path: period.webPath(username: username)) {
            case .report(let data):
                guard use(data) else { return false }
                ReportCache.saveWeb(data, username, period)
                return true
            case .locked:
                LastfmWeb.reportsNeedPro = true
            }
        } catch {}
        return false
    }

    /// The website only has the album grid on the logged-in user's own report.
    private func fillAlbumGrid() async {
        guard content?.albumGrid.isEmpty == true,
              let albums = try? await Lastfm.topAlbums(username, in: period.interval)
        else { return }
        content?.albumGrid = albums.prefix(25).map { ReportContent.GridAlbum(name: $0.name, artist: $0.artist) }
    }

    private func use(_ data: Data) -> Bool {
        guard let content = try? JSONDecoder().decode(ReportContent.self, from: data), period.matches(content) else {
            return false
        }
        self.content = content
        source = .website
        return true
    }

    // MARK: API

    private func loadSummary() async {
        await attempt {
            async let total = Lastfm.scrobbleCount(username, in: period.interval)
            async let previousTotal = Lastfm.scrobbleCount(username, in: period.previous.interval)
            async let artists = Lastfm.topArtists(username, in: period.interval)
            async let albums = Lastfm.topAlbums(username, in: period.interval)
            async let tracks = Lastfm.topTracks(username, in: period.interval)
            self.total = try await total
            self.previousTotal = try await previousTotal
            artistChart = try await artists
            albumChart = try await albums
            trackChart = try await tracks
            rebuild()
        }
    }

    private func loadStats() async {
        await attempt {
            let stats = try await stats(for: period)
            self.stats = stats
            rebuild()
            async let tags: Void = loadTags(stats)
            previousStats = try await self.stats(for: period.previous)
            rebuild()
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
        for artist in stats.topArtists.prefix(25) {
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
        rebuild()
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
            rebuild()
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

    /// Puts what the API has loaded so far into the shape the website report has.
    private func rebuild() {
        typealias Content = ReportContent
        let names = period.seriesNames
        let previousName = period.previousName
        let total = total ?? stats?.scrobbles
        let previousTotal = previousTotal ?? previousStats?.scrobbles

        var content = Content(headline: Content.Headline(
            title: period.title,
            total: total,
            change: Self.change(total, previousTotal, suffix: " vs. \(previousName)"),
            series: names.current,
            comparisonSeries: names.previous,
            bars: stats.map { stats in
                stats.buckets.indices.map { index in
                    let old = previousStats.flatMap { index < $0.buckets.count ? $0.buckets[index] : nil }
                    let range = period.kind == .year ? "1month" : "1day"
                    return Content.Bar(
                        label: period.bucketLabel(index),
                        value: stats.buckets[index],
                        title: period.bucketTitle(index),
                        valueText: formatScrobbles(stats.buckets[index]),
                        libraryURL: ReportLink.libraryURL(username, from: period.bucketStart(index), range: range),
                        previous: old,
                        previousTitle: old.map { _ in period.previous.bucketTitle(index) },
                        previousValueText: old.map(formatScrobbles),
                        previousLibraryURL: old.map { _ in
                            ReportLink.libraryURL(username, from: period.previous.bucketStart(index), range: range)
                        }
                    )
                }
            } ?? []
        ))

        let labels = (0..<period.bucketCount).map(period.bucketLabel)
        func item(_ kind: Content.Item.Kind, rank: Int, name: String, artist: String?, playCount: Int?, url: URL?) -> Content.Item {
            let noun = switch kind {
            case .artist: "Artist"
            case .album: "Album"
            case .track: "Track"
            }
            let running = stats?.buckets(kind, name: name, artist: artist).map { counts in
                counts.reduce(into: [Int]()) { $0.append(($0.last ?? 0) + $1) }
            }
            let page = url?.absoluteString
            return Content.Item(
                kind: "\(kind)",
                label: "#\(rank) Top \(noun)",
                name: name,
                subtitle: artist,
                stats: [Content.Stat(title: "Scrobbles", value: playCount?.formatted())],
                user: running,
                labels: running == nil ? nil : labels,
                userLabel: username,
                pageURL: page,
                libraryURL: page?.replacingOccurrences(of: "last.fm/music/", with: "last.fm/user/\(Lastfm.encode(username))/library/music/")
            )
        }
        func chartURL(_ kind: String) -> String {
            "https://www.last.fm/user/\(Lastfm.encode(username))/library/\(kind)"
                + "?from=\(Int(period.start.timeIntervalSince1970))&to=\(Int(period.end.timeIntervalSince1970))"
        }
        content.overview = [
            Content.Overview(
                kind: "artist", count: stats?.artists, change: Self.change(stats?.artists, previousStats?.artists),
                bars: stats?.bucketArtists ?? [],
                items: (artistChart ?? []).prefix(5).enumerated().map {
                    item(.artist, rank: $0 + 1, name: $1.name, artist: nil, playCount: $1.playCount, url: $1.url)
                },
                fullChartURL: chartURL("artists")
            ),
            Content.Overview(
                kind: "album", count: stats?.albums, change: Self.change(stats?.albums, previousStats?.albums),
                bars: stats?.bucketAlbums ?? [],
                items: (albumChart ?? []).prefix(5).enumerated().map {
                    item(.album, rank: $0 + 1, name: $1.name, artist: $1.artist, playCount: $1.playCount, url: $1.url)
                },
                fullChartURL: chartURL("albums")
            ),
            Content.Overview(
                kind: "track", count: stats?.tracks, change: Self.change(stats?.tracks, previousStats?.tracks),
                bars: stats?.bucketTracks ?? [],
                items: (trackChart ?? []).prefix(5).enumerated().map {
                    item(.track, rank: $0 + 1, name: $1.name, artist: $1.artist, playCount: $1.playCount, url: $1.url)
                },
                fullChartURL: chartURL("tracks")
            ),
        ]
        content.albumGrid = (albumChart ?? []).prefix(25).map { Content.GridAlbum(name: $0.name, artist: $0.artist) }

        guard let stats else {
            self.content = content
            return
        }
        let previous = previousStats
        let unit = period.kind.rawValue

        if let first = stats.firstScrobble {
            content.facts = [Content.Fact(
                text: "The first track scrobbled this \(unit) was \(first.name) by \(first.artist).",
                highlights: ["\(first.name) by \(first.artist)"],
                item: Content.Item(kind: "track", label: "First track", name: first.name, subtitle: first.artist)
            )]
        }
        if period.kind != .week {
            let weekdayNames = Calendar.autoupdatingCurrent.weekdaySymbols
            content.weekdays = Content.Weekdays(
                legend: period.kind == .year ? ["This year", "Last year"] : ["This month", "Last month"],
                bars: (0..<7).map { index in
                    let name = weekdayNames[(index + 1) % 7]
                    return Content.Bar(
                        label: Calendar.autoupdatingCurrent.shortWeekdaySymbols[(index + 1) % 7],
                        value: stats.weekdays[index],
                        title: "\(name), \(period.title)",
                        valueText: formatScrobbles(stats.weekdays[index]),
                        previous: previous?.weekdays[index],
                        previousTitle: "\(name), \(period.previous.title)",
                        previousValueText: previous.map { formatScrobbles($0.weekdays[index]) }
                    )
                }
            )
        }
        content.hours = stats.hours
        if let tags, !tags.isEmpty {
            content.tags = Content.Tags(labels: labels, series: tags)
        }
        content.ratio = Content.Ratio(
            tracks: stats.tracks,
            albums: stats.albums,
            artists: stats.artists,
            comparisons: [previous?.tracks, previous?.albums, previous?.artists].map { old in
                old.map { "vs. \($0.formatted()) (\(previousName))" }
            }
        )

        func comparison(_ value: Int?) -> String? {
            value.map { "vs. \($0.formatted()) (\(previousName))" }
        }
        content.quickFacts = [
            Content.QuickFact(
                title: "Average scrobbles", value: stats.averagePerDay.formatted(), detail: "/day",
                change: Self.change(stats.averagePerDay, previous?.averagePerDay),
                comparison: comparison(previous?.averagePerDay)
            ),
            Content.QuickFact(
                title: "Scrobbles in most active day", value: stats.mostActiveDayCount.formatted(),
                detail: stats.mostActiveDay?.formatted(.dateTime.day().month()),
                change: Self.change(stats.mostActiveDayCount, previous?.mostActiveDayCount, percent: false),
                comparison: comparison(previous?.mostActiveDayCount),
                url: stats.mostActiveDay.map { ReportLink.libraryURL(username, from: $0, range: "1day") }
            ),
        ]
        if period.kind != .week {
            content.quickFacts.append(Content.QuickFact(
                title: "Longest streak", value: stats.longestStreak.formatted(), detail: "days in a row",
                change: Self.change(stats.longestStreak, previous?.longestStreak, percent: false),
                comparison: comparison(previous?.longestStreak)
            ))
        }
        if let lovedCount {
            content.quickFacts.append(Content.QuickFact(
                title: "Loved tracks", value: lovedCount.formatted(),
                change: Self.change(lovedCount, previousLovedCount, percent: false),
                comparison: comparison(previousLovedCount),
                url: "https://www.last.fm/user/\(Lastfm.encode(username))/loved"
            ))
        }
        self.content = content
    }

    /// A change from the previous period, as a percentage or a difference.
    private static func change(_ current: Int?, _ previous: Int?, percent: Bool = true, suffix: String = "") -> ReportContent.Change? {
        guard let current, let previous, !(percent && previous == 0) else { return nil }
        let difference = current - previous
        let amount = percent ? Int((Double(abs(difference)) / Double(previous) * 100).rounded()) : abs(difference)
        return ReportContent.Change(
            text: (percent ? "\(amount)%" : amount.formatted()) + suffix,
            direction: difference > 0 ? .up : difference < 0 ? .down : .none
        )
    }
}
