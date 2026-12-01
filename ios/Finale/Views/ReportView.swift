import Charts
import SwiftUI

// A native take on Last.fm's listening report pages (www.last.fm/user/<name>/listening-report),
// using their layout, colors, and chart styles.

struct ReportView: View {
    let username: String

    @State private var period = ReportPeriod.latest(.week)

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                PeriodBar(period: $period)
                ReportContent(username: username, period: period)
            }
        }
        // A new period starts a fresh report, scrolled to the top.
        .id(period)
        .background(.black)
        .safeAreaInset(edge: .top) {
            Picker("Report", selection: Binding(get: { period.kind }, set: { period = .latest($0) })) {
                ForEach(ReportKind.allCases, id: \.self) { Text($0.title) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 8)
            .background(.black)
        }
        .navigationTitle("Listening Reports")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.black, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .environment(\.colorScheme, .dark)
    }
}

private struct PeriodBar: View {
    @Binding var period: ReportPeriod

    var body: some View {
        HStack {
            Button("Previous", systemImage: "arrow.left") { period = period.previous }
            Spacer()
            Text(period.title.uppercased()).font(.condensed(20))
            Spacer()
            Button("Next", systemImage: "arrow.right") { period = period.next }
                .disabled(!period.next.hasStarted)
        }
        .labelStyle(.iconOnly)
        .font(.system(size: 18, weight: .semibold))
        .foregroundStyle(period.kind.accent)
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background(Color.gluon)
        .overlay(alignment: .bottom) { Stripes(color: period.kind.accent).frame(height: 6) }
    }
}

private struct ReportContent: View {
    @State private var model: ReportModel
    @State private var attempt = 0

    init(username: String, period: ReportPeriod) {
        _model = State(initialValue: ReportModel(username: username, period: period))
    }

    private var period: ReportPeriod { model.period }

    var body: some View {
        VStack(spacing: 0) {
            Headline(model: model)
            if let error = model.error {
                ErrorView(error: error) { attempt += 1 }
            } else if model.total == 0 {
                Text("No scrobbles in this \(period.kind.rawValue).")
                    .foregroundStyle(Color.romanBath)
                    .padding(40)
            } else {
                VStack(alignment: .leading, spacing: 40) {
                    overview
                    if let stats = model.stats {
                        if let first = stats.firstScrobble {
                            FirstScrobble(item: first, period: period)
                        }
                        charts(stats)
                        quickFacts(stats)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 24)
            }
        }
        .task(id: attempt) { await model.load() }
    }

    private var overview: some View {
        VStack(spacing: 24) {
            TopItemsCard(
                title: "Artists", badge: "Top Artist", color: .lavender,
                count: model.stats?.artists, previous: model.previousStats?.artists,
                bars: model.stats?.bucketArtists, items: model.topArtists?.map(TopItem.init)
            )
            TopItemsCard(
                title: "Albums", badge: "Top Album", color: .bruniGreen,
                count: model.stats?.albums, previous: model.previousStats?.albums,
                bars: model.stats?.bucketAlbums, items: model.topAlbums?.map(TopItem.init)
            )
            TopItemsCard(
                title: "Tracks", badge: "Top Track", color: .skyDancer,
                count: model.stats?.tracks, previous: model.previousStats?.tracks,
                bars: model.stats?.bucketTracks, items: model.topTracks?.map(TopItem.init)
            )
        }
    }

    @ViewBuilder
    private func charts(_ stats: ReportStats) -> some View {
        BigHeading(text: "Charts")
        if period.kind != .week {
            WeeklyScrobbles(period: period, stats: stats, previous: model.previousStats)
        }
        ListeningClock(hours: stats.hours)
        if let tags = model.tags, !tags.isEmpty {
            TopTags(period: period, tags: tags)
        }
        MusicRatio(period: period, stats: stats, previous: model.previousStats)
    }

    @ViewBuilder
    private func quickFacts(_ stats: ReportStats) -> some View {
        let previous = model.previousStats
        BigHeading(text: "Quick facts")
        VStack(spacing: 12) {
            FactCard(
                title: "Average scrobbles", value: stats.averagePerDay, unit: "/day",
                previous: previous?.averagePerDay, percent: true, period: period
            )
            FactCard(
                title: "Scrobbles in most active day", value: stats.mostActiveDayCount,
                unit: stats.mostActiveDay?.formatted(.dateTime.day().month()),
                previous: previous?.mostActiveDayCount, period: period
            )
            if period.kind != .week {
                FactCard(
                    title: "Longest streak", value: stats.longestStreak, unit: "days in a row",
                    previous: previous?.longestStreak, period: period
                )
            }
            if let loved = model.lovedCount {
                FactCard(title: "Loved tracks", value: loved, previous: model.previousLovedCount, period: period)
            }
        }
    }
}

// MARK: Headline

private struct Headline: View {
    let model: ReportModel

    private var period: ReportPeriod { model.period }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Scrobbles").font(.system(size: 20, weight: .medium))
            Text(model.total?.formatted() ?? "–")
                .font(.condensed(64))
                .contentTransition(.numericText())
            HStack(spacing: 6) {
                Change(current: model.total, previous: model.previousTotal, onColor: true)
                if model.previousTotal != 0, model.total != nil, model.previousTotal != nil {
                    Text("vs. \(period.previous.comparisonName)")
                }
            }
            .font(.system(size: 15, weight: .bold))
            .frame(minHeight: 20)

            chart
                .frame(height: 170)
                .padding(.top, 24)
        }
        .foregroundStyle(.black)
        .padding(16)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(period.kind.accent)
    }

    @ViewBuilder
    private var chart: some View {
        if let stats = model.stats {
            let current = period.seriesName
            let previous = period.previous.seriesName
            VStack(alignment: .trailing, spacing: 12) {
                Legend(items: [(current, .black), (previous, .black.opacity(0.3))])
                Chart {
                    ForEach(stats.buckets.indices, id: \.self) { index in
                        BarMark(x: .value("Date", period.bucketLabel(index)), y: .value("Scrobbles", stats.buckets[index]))
                            .foregroundStyle(by: .value("Period", current))
                            .position(by: .value("Period", current))
                        if let old = model.previousStats, index < old.buckets.count {
                            BarMark(x: .value("Date", period.bucketLabel(index)), y: .value("Scrobbles", old.buckets[index]))
                                .foregroundStyle(by: .value("Period", previous))
                                .position(by: .value("Period", previous))
                        }
                    }
                }
                .chartForegroundStyleScale([current: Color.black, previous: Color.black.opacity(0.3)])
                .chartLegend(.hidden)
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: axisLabels(stats.buckets.count)) {
                        AxisValueLabel().foregroundStyle(.black).font(.system(size: 12, weight: .medium))
                    }
                }
            }
        } else if let progress = model.progress {
            VStack(spacing: 8) {
                ProgressView(value: Double(progress.loaded), total: Double(max(progress.total, 1)))
                    .tint(.black)
                Text("Loading scrobbles… \(progress.loaded) of \(progress.total) pages")
                    .font(.footnote.weight(.medium))
            }
            .frame(maxHeight: .infinity)
        } else {
            ProgressView().tint(.black).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Every bar is labeled, except in monthly reports where every fifth day is.
    private func axisLabels(_ count: Int) -> [String] {
        (0..<count).filter { period.kind != .month || $0 % 5 == 0 }.map(period.bucketLabel)
    }
}

// MARK: Top items

private struct TopItem {
    var name: String
    var subtitle: String?
    var playCount: Int
    var route: Route
    var symbol: String
    var resolve: () async -> String?

    init(_ artist: Artist) {
        name = artist.name
        playCount = artist.playCount ?? 0
        route = .artist(artist)
        symbol = "music.mic"
        resolve = { await Lastfm.imageID(for: artist) }
    }

    init(_ album: Album) {
        name = album.name
        subtitle = album.artist
        playCount = album.playCount ?? 0
        route = .album(album)
        symbol = "square.stack"
        resolve = { await Lastfm.imageID(for: album) }
    }

    init(_ track: Track) {
        name = track.name
        subtitle = track.artist
        playCount = track.playCount ?? 0
        route = .track(track)
        symbol = "music.note"
        resolve = { await Lastfm.imageID(for: track) }
    }
}

private struct TopItemsCard: View {
    let title: String
    let badge: String
    let color: Color
    let count: Int?
    let previous: Int?
    let bars: [Int]?
    let items: [TopItem]?

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .medium))
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(count?.formatted() ?? "–").font(.condensed(40))
                        Change(current: count, previous: previous, onColor: true)
                    }
                }
                Spacer()
                if let bars {
                    MiniBars(values: bars)
                }
            }
            .foregroundStyle(.black)
            .padding(16)
            .background(color, in: NotchedRectangle())

            if let items, let top = items.first {
                hero(top)
                    .padding(.top, 10)
                VStack(spacing: 14) {
                    ForEach(Array(items.dropFirst().enumerated()), id: \.offset) { offset, item in
                        NavigationLink(value: item.route) {
                            HStack(spacing: 12) {
                                Text("#\(offset + 2)").frame(width: 26, alignment: .leading)
                                Text(item.name).lineLimit(1)
                                Spacer()
                                Text(item.playCount.formatted())
                            }
                            .contentShape(.rect)
                        }
                    }
                }
                .font(.system(size: 15, weight: .semibold))
                .padding(16)
                .background(Color.gluon)
            } else if items == nil {
                ProgressView().frame(height: 200)
            }
        }
        .buttonStyle(.plain)
    }

    private func hero(_ item: TopItem) -> some View {
        NavigationLink(value: item.route) {
            Color.gluon
                .frame(height: 340)
                .overlay {
                    Artwork(imageID: nil, symbol: item.symbol, resolve: item.resolve, size: nil, large: true)
                }
                .overlay {
                    LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(badge)
                            .font(.system(size: 14))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(color, in: .rect(cornerRadius: 2))
                        HStack(alignment: .lastTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("#1 \(item.name)").font(.system(size: 21, weight: .bold)).lineLimit(2)
                                if let subtitle = item.subtitle {
                                    Text(subtitle).font(.system(size: 15, weight: .medium)).lineLimit(1)
                                }
                            }
                            Spacer()
                            Text(formatScrobbles(item.playCount)).font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(16)
                }
                .clipped()
        }
    }
}

/// The small per-day (or per-month) chart on each top items card.
private struct MiniBars: View {
    let values: [Int]

    var body: some View {
        let peak = CGFloat(max(values.max() ?? 0, 1))
        let dense = values.count > 12
        HStack(alignment: .bottom, spacing: dense ? 1.5 : 3) {
            ForEach(values.indices, id: \.self) { index in
                Rectangle().frame(width: dense ? 3 : 6, height: max(1, 44 * CGFloat(values[index]) / peak))
            }
        }
        .frame(height: 44, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

private struct FirstScrobble: View {
    let item: ReportStats.Item
    let period: ReportPeriod

    var body: some View {
        let track = Track(name: item.name, artist: item.artist, album: item.album)
        NavigationLink(value: Route.track(track)) {
            VStack(spacing: 6) {
                Artwork(imageID: nil, symbol: "music.note", resolve: { await Lastfm.imageID(for: track) }, size: 130, large: true)
                    .padding(.top, -56)
                    .padding(.bottom, 12)
                Text("Did you know?").font(.system(size: 16, weight: .bold))
                Text("The first track scrobbled this \(period.kind.rawValue) was \(Text("\(item.name) by \(item.artist)").foregroundStyle(Color.skyDancer)).")
                    .font(.system(size: 15, weight: .medium))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .background(Color.gluon)
            .padding(.top, 56)
        }
        .buttonStyle(.plain)
    }
}

// MARK: Charts

private struct WeeklyScrobbles: View {
    let period: ReportPeriod
    let stats: ReportStats
    let previous: ReportStats?

    private static let calendar = Calendar.autoupdatingCurrent

    var body: some View {
        let current = period.seriesName
        let old = period.previous.seriesName
        let days = (0..<7).map { Self.calendar.shortWeekdaySymbols[($0 + 1) % 7] }
        VStack(alignment: .leading, spacing: 20) {
            SectionHeading(text: "Weekly scrobbles")
            Legend(items: [(current, .watermelon), (old, .watermelon.opacity(0.4))])
            Chart {
                ForEach(0..<7, id: \.self) { index in
                    BarMark(x: .value("Day", days[index]), y: .value("Scrobbles", stats.weekdays[index]), width: .ratio(0.8))
                        .foregroundStyle(by: .value("Period", current))
                        .position(by: .value("Period", current))
                    if let previous {
                        BarMark(x: .value("Day", days[index]), y: .value("Scrobbles", previous.weekdays[index]), width: .ratio(0.8))
                            .foregroundStyle(by: .value("Period", old))
                            .position(by: .value("Period", old))
                    }
                }
            }
            .chartForegroundStyleScale([current: Color.watermelon, old: Color.watermelon.opacity(0.4)])
            .chartLegend(.hidden)
            .chartYAxis {
                AxisMarks { AxisGridLine().foregroundStyle(.white.opacity(0.15)) }
            }
            .chartXAxis {
                AxisMarks { AxisValueLabel().foregroundStyle(Color.jacaranda).font(.system(size: 13, weight: .medium)) }
            }
            .frame(height: 220)

            if let busiest = stats.weekdays.indices.max(by: { stats.weekdays[$0] < stats.weekdays[$1] }) {
                HStack(alignment: .top, spacing: 32) {
                    Stat(label: "Busiest day", value: Self.calendar.weekdaySymbols[(busiest + 1) % 7].uppercased())
                    Stat(label: "Scrobbles in busiest day", value: stats.weekdays[busiest].formatted())
                }
            }
        }
    }
}

/// Last.fm's 24-hour clock, where each wedge's length is that hour's share of the busiest hour.
private struct ListeningClock: View {
    let hours: [Int]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SectionHeading(text: "Listening clock")
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let peak = Double(max(hours.max() ?? 0, 1))
                for hour in 0..<24 {
                    let start = Angle.degrees(Double(hour) * 15 - 90)
                    let end = Angle.degrees(Double(hour + 1) * 15 - 90)
                    context.fill(wedge(center, 120, start, end), with: .color(.gluon))
                    guard hours[hour] > 0 else { continue }
                    let radius = 46 + 74 * Double(hours[hour]) / peak
                    context.fill(
                        wedge(center, radius, start, end),
                        with: .linearGradient(
                            Gradient(colors: [.clockStart, .clockEnd]),
                            startPoint: CGPoint(x: center.x, y: center.y - radius),
                            endPoint: CGPoint(x: center.x, y: center.y + radius)
                        )
                    )
                }
                var spokes = Path()
                for hour in 0..<24 {
                    let angle = Angle.degrees(Double(hour) * 15 - 90).radians
                    spokes.move(to: center)
                    spokes.addLine(to: CGPoint(x: center.x + 130 * cos(angle), y: center.y + 130 * sin(angle)))
                }
                context.stroke(spokes, with: .color(.black), lineWidth: 2)
                context.fill(Path(ellipseIn: CGRect(x: center.x - 46, y: center.y - 46, width: 92, height: 92)), with: .color(.black))
                for (index, label) in ["00", "06", "12", "18"].enumerated() {
                    let angle = Angle.degrees(Double(index) * 90 - 90).radians
                    context.draw(
                        Text(label).font(.system(size: 12)).foregroundStyle(Color.jacaranda),
                        at: CGPoint(x: center.x + 28 * cos(angle), y: center.y + 28 * sin(angle))
                    )
                }
            }
            .frame(width: 240, height: 240)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Scrobbles by hour of the day")

            if let busiest = hours.indices.max(by: { hours[$0] < hours[$1] }) {
                HStack(alignment: .top, spacing: 32) {
                    Stat(label: "Busiest hour", value: hourName(busiest))
                    Stat(label: "Scrobbles in busiest hour", value: hours[busiest].formatted())
                }
            }
        }
    }

    private func wedge(_ center: CGPoint, _ radius: Double, _ start: Angle, _ end: Angle) -> Path {
        var path = Path()
        path.move(to: center)
        path.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
        path.closeSubpath()
        return path
    }

    private func hourName(_ hour: Int) -> String {
        let date = Calendar.autoupdatingCurrent.date(bySettingHour: hour, minute: 0, second: 0, of: .now)!
        return date.formatted(date: .omitted, time: .shortened).uppercased()
    }
}

/// A streamgraph of the top artists' tags over the period, centered like Last.fm's.
private struct TopTags: View {
    let period: ReportPeriod
    let tags: [TagSeries]

    private static let colors: [Color] = [
        .lavender, .sweetGarden, .skyDancer, Color(hex: 0x5911AC), Color(hex: 0x165159), Color(hex: 0x223689), Color(hex: 0x8A4BD2),
    ]

    private struct Band {
        var tag: Int
        var bucket: Int
        var low: Double
        var high: Double
    }

    var body: some View {
        let bands = stack()
        let count = tags.first?.values.count ?? 0
        VStack(alignment: .leading, spacing: 20) {
            SectionHeading(text: "Top tags")
            Chart {
                ForEach(bands.indices, id: \.self) { index in
                    let band = bands[index]
                    AreaMark(
                        x: .value("Date", period.bucketLabel(band.bucket)),
                        yStart: .value("Start", band.low),
                        yEnd: .value("End", band.high),
                        series: .value("Tag", tags[band.tag].name)
                    )
                    .foregroundStyle(Self.colors[band.tag % Self.colors.count])
                }
            }
            .chartYAxis(.hidden)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let plot = proxy.plotFrame.map({ geometry[$0] }) {
                        ForEach(labels(proxy, bands), id: \.name) { label in
                            Text(label.name)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .fixedSize()
                                .position(x: plot.minX + label.point.x, y: plot.minY + label.point.y)
                        }
                    }
                }
                .allowsHitTesting(false)
            }
            .chartXAxis {
                AxisMarks(values: (0..<count).filter { period.kind != .month || $0 % 5 == 0 }.map(period.bucketLabel)) {
                    AxisValueLabel().foregroundStyle(Color.jacaranda)
                }
            }
            .frame(height: 240)
        }
    }

    /// Labels each tag inside its band where the band is thickest, skipping labels that would
    /// overlap a higher-ranked tag's label.
    private func labels(_ proxy: ChartProxy, _ bands: [Band]) -> [(name: String, point: CGPoint)] {
        var placed: [(name: String, point: CGPoint, frame: CGRect)] = []
        for (index, tag) in tags.enumerated() {
            guard let band = labelBand(index, bands),
                  let x = proxy.position(forX: period.bucketLabel(band.bucket)),
                  let y = proxy.position(forY: (band.low + band.high) / 2)
            else { continue }
            // Roughly the size of an 11-point bold label.
            let size = CGSize(width: CGFloat(tag.name.count) * 6.5 + 6, height: 15)
            let frame = CGRect(x: x - size.width / 2, y: y - size.height / 2, width: size.width, height: size.height)
            if !placed.contains(where: { $0.frame.intersects(frame) }) {
                placed.append((tag.name, CGPoint(x: x, y: y), frame))
            }
        }
        return placed.map { ($0.name, $0.point) }
    }

    /// Stacks the tags around a center line, with the top tag on top.
    private func stack() -> [Band] {
        let count = tags.first?.values.count ?? 0
        var bands: [Band] = []
        for bucket in 0..<count {
            var high = tags.reduce(0) { $0 + $1.values[bucket] } / 2
            for (index, tag) in tags.enumerated() {
                bands.append(Band(tag: index, bucket: bucket, low: high - tag.values[bucket], high: high))
                high -= tag.values[bucket]
            }
        }
        return bands
    }

    /// Labels each tag where it's thickest, away from the edges where the label would be cut off.
    private func labelBand(_ tag: Int, _ bands: [Band]) -> Band? {
        let own = bands.filter { $0.tag == tag }
        let inner = own.count > 2 ? Array(own.dropFirst().dropLast()) : own
        return inner.max { $0.high - $0.low < $1.high - $1.low }
    }
}

/// Concentric rings for tracks, albums, and artists, scaled so tracks fill most of a circle.
private struct MusicRatio: View {
    let period: ReportPeriod
    let stats: ReportStats
    let previous: ReportStats?

    var body: some View {
        let scale = Double(max(stats.tracks, 1)) * 1.25
        VStack(alignment: .leading, spacing: 24) {
            SectionHeading(text: "Music ratio")
            ZStack {
                ring(Double(stats.tracks) / scale, radius: 104, width: 24, color: .skyDancer, symbol: "music.note")
                ring(Double(stats.albums) / scale, radius: 78, width: 21, color: .sweetGarden, symbol: "record.circle")
                ring(Double(stats.artists) / scale, radius: 53, width: 24, color: .lavender, symbol: "star")
            }
            .frame(width: 240, height: 240)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)

            HStack(alignment: .top, spacing: 0) {
                column("Tracks", stats.tracks, previous?.tracks)
                column("Albums", stats.albums, previous?.albums)
                column("Artists", stats.artists, previous?.artists)
            }
        }
    }

    private func ring(_ fraction: Double, radius: CGFloat, width: CGFloat, color: Color, symbol: String) -> some View {
        ZStack {
            Circle().stroke(Color.gluon, lineWidth: width)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.black)
                .offset(y: -radius)
        }
        .frame(width: radius * 2, height: radius * 2)
    }

    private func column(_ label: String, _ value: Int, _ old: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Stat(label: label, value: value.formatted())
            if let old {
                Text("vs. \(old.formatted())\n(\(period.previous.comparisonName))")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.romanBath)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Quick facts

private struct FactCard: View {
    let title: String
    let value: Int
    var unit: String?
    let previous: Int?
    var percent = false
    let period: ReportPeriod

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 15, weight: .medium))
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(value.formatted()).font(.condensed(40))
                if let unit {
                    Text(unit.uppercased()).font(.condensed(20))
                }
                Change(current: value, previous: previous, percent: percent)
            }
            if let previous {
                Text("vs. \(previous.formatted()) (\(period.previous.comparisonName))")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.romanBath)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.gluon, in: NotchedRectangle())
    }
}

// MARK: Components

/// An arrow and a percentage or difference, as Last.fm shows changes from the previous period.
private struct Change: View {
    let current: Int?
    let previous: Int?
    var percent = true
    /// Black text, for the colored cards.
    var onColor = false

    var body: some View {
        if let current, let previous, !(percent && previous == 0) {
            let difference = current - previous
            let amount = percent ? Int((Double(abs(difference)) / Double(previous) * 100).rounded()) : abs(difference)
            HStack(spacing: 3) {
                if difference != 0 {
                    Image(systemName: difference > 0 ? "arrow.up" : "arrow.down").font(.system(size: 10, weight: .heavy))
                }
                Text(percent ? "\(amount)%" : amount.formatted())
            }
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(color(difference))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(difference >= 0 ? "Up \(percent ? "\(amount)%" : "\(amount)")" : "Down \(percent ? "\(amount)%" : "\(amount)")")
        }
    }

    private func color(_ difference: Int) -> Color {
        if onColor { return .black }
        return difference > 0 ? .bruniGreen : difference < 0 ? .watermelon : .romanBath
    }
}

private struct Legend: View {
    let items: [(String, Color)]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(items.indices, id: \.self) { index in
                HStack(spacing: 5) {
                    Rectangle().fill(items[index].1).frame(width: 12, height: 12)
                    Text(items[index].0)
                }
            }
        }
        .font(.system(size: 13))
    }
}

private struct Stat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 15, weight: .medium))
            Text(value).font(.condensed(28))
        }
    }
}

/// A large heading underlined to its width, like "CHARTS" and "QUICK FACTS".
private struct BigHeading: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.condensed(30))
            .padding(.bottom, 10)
            .overlay(alignment: .bottom) { Rectangle().frame(height: 2) }
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct SectionHeading: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(text.uppercased()).font(.condensed(21))
            Rectangle().fill(.white.opacity(0.15)).frame(height: 1)
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// A rectangle with its top right corner cut off.
private nonisolated struct NotchedRectangle: Shape {
    func path(in rect: CGRect) -> Path {
        let notch = min(20, rect.height / 3)
        var path = Path()
        path.move(to: rect.origin)
        path.addLine(to: CGPoint(x: rect.maxX - notch, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + notch))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The diagonal stripes under the period bar.
private struct Stripes: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color))
            var lines = Path()
            var x = -size.height
            while x < size.width {
                lines.move(to: CGPoint(x: x, y: size.height))
                lines.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 5
            }
            context.stroke(lines, with: .color(.black), lineWidth: 2)
        }
    }
}

// MARK: Style

private extension ReportKind {
    /// The headline color Last.fm uses for each kind of report.
    var accent: Color {
        switch self {
        case .week: Color(hex: 0xFFCACE)
        case .month: Color(hex: 0xC0ECE2)
        case .year: Color(hex: 0xF7D7FF)
        }
    }
}

// Last.fm's palette, from its listening report pages.
private extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    static let gluon = Color(hex: 0x1A1B1E)
    static let lavender = Color(hex: 0xC490FF)
    static let bruniGreen = Color(hex: 0x51FFC5)
    static let sweetGarden = Color(hex: 0x61D4B6)
    static let skyDancer = Color(hex: 0x469DF8)
    static let watermelon = Color(hex: 0xFA4B4B)
    static let jacaranda = Color(hex: 0xA7ACB7)
    static let romanBath = Color(hex: 0x8E95A3)
    static let clockStart = Color(hex: 0x0066FF)
    static let clockEnd = Color(hex: 0xAED9FF)
}

private extension Font {
    /// Stands in for Barlow Semi Condensed, Last.fm's display font.
    static func condensed(_ size: CGFloat) -> Font {
        .system(size: size, weight: .bold).width(.condensed)
    }
}
