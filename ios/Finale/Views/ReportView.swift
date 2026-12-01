import SwiftUI

// A native take on Last.fm's listening report pages (www.last.fm/user/<name>/listening-report),
// using their layout, colors, chart styles, and interactions.

struct ReportView: View {
    let username: String

    @State private var period = ReportPeriod.latest(.week)
    /// When the user first scrobbled, once known. Reports don't go back further than that.
    @State private var firstScrobble: Date?
    @State private var hasNoScrobbles = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                PeriodBar(period: $period, canGoBack: canGoBack)
                ReportPage(username: username, period: period)
            }
        }
        // A new period starts a fresh report, scrolled to the top.
        .id(period)
        .background(.black)
        .task {
            guard firstScrobble == nil, !hasNoScrobbles else { return }
            let date: Date?
            do {
                date = try await Lastfm.firstScrobbleDate(username)
            } catch {
                return
            }
            guard let date else {
                hasNoScrobbles = true
                return
            }
            firstScrobble = date
            // Someone who started scrobbling recently has nothing in the last finished period.
            if period.end <= date { period = starting(period.kind) }
        }
        .safeAreaInset(edge: .top) {
            Picker("Report", selection: Binding(get: { period.kind }, set: { period = starting($0) })) {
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

    /// Whether the previous period has any time after the user's first scrobble.
    private var canGoBack: Bool {
        if hasNoScrobbles { return false }
        guard let firstScrobble else { return true }
        return period.previous.end > firstScrobble
    }

    /// The latest finished period, or the current one for someone who started scrobbling since.
    private func starting(_ kind: ReportKind) -> ReportPeriod {
        let latest = ReportPeriod.latest(kind)
        if let firstScrobble, latest.end <= firstScrobble {
            return ReportPeriod(kind, containing: .now)
        }
        return latest
    }
}

private struct PeriodBar: View {
    @Binding var period: ReportPeriod
    let canGoBack: Bool

    var body: some View {
        HStack {
            Button("Previous", systemImage: "arrow.left") { period = period.previous }
                .disabled(!canGoBack)
                .opacity(canGoBack ? 1 : 0.3)
            Spacer()
            Text(period.title.uppercased()).font(.reportCondensed(20))
            Spacer()
            Button("Next", systemImage: "arrow.right") { period = period.next }
                .disabled(!period.next.hasStarted)
                .opacity(period.next.hasStarted ? 1 : 0.3)
        }
        .labelStyle(.iconOnly)
        .font(.system(size: 18, weight: .semibold))
        .foregroundStyle(period.kind.accent)
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background(ReportColor.gluon)
        .overlay(alignment: .bottom) { Stripes(color: period.kind.accent).frame(height: 6) }
    }
}

private struct ReportPage: View {
    @State private var model: ReportModel
    @State private var presenter = ReportPresenter()
    @State private var attempt = 0

    init(username: String, period: ReportPeriod) {
        _model = State(initialValue: ReportModel(username: username, period: period))
    }

    private var period: ReportPeriod { model.period }

    var body: some View {
        VStack(spacing: 0) {
            Headline(model: model)
            if let error = model.error, model.content?.headline.total == nil {
                ErrorView(error: error) { attempt += 1 }
            } else if model.content?.headline.total == 0 {
                Text("No scrobbles in this \(period.kind.rawValue).")
                    .foregroundStyle(ReportColor.romanBath)
                    .padding(40)
            } else if let content = model.content {
                sections(content)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 24)
            }
        }
        .environment(presenter)
        .task(id: attempt) { await model.load() }
        .sheet(item: $presenter.presented) { presented in
            switch presented.content {
            case .item(let item):
                ReportItemSheet(item: item, username: model.username)
            case .albumGrid:
                AlbumGridSheet(albums: model.content?.albumGrid ?? [], username: model.username, periodTitle: period.title)
            }
        }
    }

    @ViewBuilder
    private func sections(_ content: ReportContent) -> some View {
        VStack(alignment: .leading, spacing: 40) {
            VStack(spacing: 24) {
                ForEach(content.overview, id: \.kind) { overview in
                    TopItemsCard(overview: overview, hasAlbumGrid: !content.albumGrid.isEmpty)
                    if let new = content.newItems.first(where: { $0.item?.resolvedKind == overview.items.first?.resolvedKind }) {
                        NewItemsCard(new: new)
                    }
                }
            }
            if let fact = content.facts.first {
                FactCard(fact: fact)
            }
            if !content.hours.isEmpty {
                charts(content)
                quickFacts(content)
            }
            ForEach(Array(content.facts.dropFirst().enumerated()), id: \.offset) { _, fact in
                FactCard(fact: fact)
            }
            if !content.leaderboards.isEmpty {
                ReportHeading(text: "Community")
                ForEach(content.leaderboards.indices, id: \.self) { LeaderboardView(board: content.leaderboards[$0]) }
            }
            if model.source == .api, model.progress == nil, content.headline.total != nil {
                Text("Last.fm’s website doesn’t have this report without Last.fm Pro, so it’s worked out from scrobbles and leaves out some sections.")
                    .font(.footnote)
                    .foregroundStyle(ReportColor.romanBath)
            }
        }
    }

    @ViewBuilder
    private func charts(_ content: ReportContent) -> some View {
        ReportHeading(text: "Charts")
        if let weekdays = content.weekdays, !weekdays.bars.isEmpty {
            ReportSection(title: "Weekly scrobbles") {
                ChartLegend(items: [
                    (weekdays.legend.first ?? "This period", ReportColor.watermelon),
                    (weekdays.legend.last ?? "Last period", ReportColor.watermelon.opacity(0.4)),
                ])
                ReportBarChart(bars: weekdays.bars, style: .init(
                    color: ReportColor.watermelon, selected: Color(hex: 0xFC8A8A),
                    previous: ReportColor.watermelon.opacity(0.4), previousSelected: ReportColor.watermelon.opacity(0.65),
                    label: ReportColor.jacaranda, gridLines: true
                ))
                .frame(height: 220)
                if let busiest = weekdays.bars.indices.max(by: { weekdays.bars[$0].value < weekdays.bars[$1].value }) {
                    let bar = weekdays.bars[busiest]
                    StatPair(
                        ("Busiest day", (bar.title?.components(separatedBy: ",").first ?? bar.label ?? "").uppercased()),
                        ("Scrobbles in busiest day", bar.value.formatted())
                    )
                }
            }
        }
        ReportSection(title: "Listening clock") {
            ListeningClock(hours: content.hours)
            if let busiest = content.hours.indices.max(by: { content.hours[$0] < content.hours[$1] }) {
                StatPair(
                    ("Busiest hour", ListeningClock.hourName(busiest).uppercased()),
                    ("Scrobbles in busiest hour", content.hours[busiest].formatted())
                )
            }
        }
        if let tags = content.tags, !tags.series.isEmpty, !tags.labels.isEmpty {
            ReportSection(title: "Top tags") {
                TopTagsChart(tags: tags, sparseLabels: tags.labels.count > 12)
            }
        }
        if !content.countries.isEmpty {
            ReportSection(title: "Artist map") {
                ArtistMap(countries: content.countries) { presenter.show($0) }
            }
        }
        if content.decades.contains(where: { $0.scrobbles > 0 }) {
            ReportSection(title: "Music by decade") {
                DecadeChart(decades: content.decades) { presenter.show($0) }
                if let top = content.decades.first(where: \.isTop), let item = top.item {
                    Button { presenter.show(item) } label: {
                        HStack(spacing: 12) {
                            Artwork(imageID: imageID(fromURL: item.image), symbol: "square.stack", resolve: item.resolveImage, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.label ?? "").font(.system(size: 14, weight: .medium))
                                Text([item.name, item.subtitle].compactMap { $0 }.joined(separator: " by "))
                                    .font(.system(size: 14, weight: .bold))
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        if let ratio = content.ratio {
            ReportSection(title: "Music ratio") {
                MusicRatioRings(ratio: ratio)
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(["Tracks", "Albums", "Artists"].enumerated()), id: \.offset) { index, label in
                        VStack(alignment: .leading, spacing: 2) {
                            ReportStat(label: label, value: [ratio.tracks, ratio.albums, ratio.artists][index].formatted())
                            if index < ratio.comparisons.count, let comparison = ratio.comparisons[index] {
                                Text(comparison)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(ReportColor.romanBath)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        if !content.fingerprint.isEmpty {
            ReportSection(title: "Listening fingerprint") {
                FingerprintChart(categories: content.fingerprint)
            }
        }
    }

    @ViewBuilder
    private func quickFacts(_ content: ReportContent) -> some View {
        if !content.quickFacts.isEmpty {
            ReportHeading(text: "Quick facts")
            VStack(spacing: 12) {
                ForEach(content.quickFacts, id: \.self) { QuickFactCard(fact: $0) }
            }
        }
    }
}

// MARK: Headline

private struct Headline: View {
    let model: ReportModel

    private var period: ReportPeriod { model.period }
    private var headline: ReportContent.Headline? { model.content?.headline }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Scrobbles").font(.system(size: 20, weight: .medium))
            Text(headline?.total?.formatted() ?? "–")
                .font(.reportCondensed(64))
                .contentTransition(.numericText())
            HStack(spacing: 8) {
                if let change = headline?.change {
                    ReportChangeView(change: change, onColor: true)
                }
                if headline?.peak == true {
                    PeakBadge(style: .headline)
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
        if let headline, !headline.bars.isEmpty {
            VStack(alignment: .trailing, spacing: 12) {
                ChartLegend(items: [
                    (headline.series ?? "", .black),
                    (headline.comparisonSeries ?? "", .black.opacity(0.3)),
                ])
                ReportBarChart(
                    bars: headline.bars,
                    style: .init(
                        color: .black, selected: Color(white: 0.3),
                        previous: .black.opacity(0.3), previousSelected: .black.opacity(0.5),
                        label: .black
                    ),
                    axisLabels: headline.bars.count > 12
                        ? headline.bars.indices.filter { $0 % 5 == 0 }.map { headline.bars[$0].label ?? "\($0)" }
                        : nil,
                    opensLinks: true
                )
            }
        } else if let progress = model.progress {
            VStack(spacing: 8) {
                ProgressView(value: Double(progress.loaded), total: Double(max(progress.total, 1)))
                    .tint(.black)
                Text("Loading scrobbles… \(progress.loaded) of \(progress.total) pages")
                    .font(.footnote.weight(.medium))
            }
            .frame(maxHeight: .infinity)
        } else if model.error == nil {
            ProgressView().tint(.black).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: Top items

private struct TopItemsCard: View {
    let overview: ReportContent.Overview
    let hasAlbumGrid: Bool

    @Environment(ReportPresenter.self) private var presenter
    @Environment(\.openURL) private var openURL
    @State private var fullChart: ReportLink?

    private var color: Color {
        switch overview.kind {
        case "album": ReportColor.bruniGreen
        case "track": ReportColor.skyDancer
        default: ReportColor.lavender
        }
    }

    private var title: String {
        switch overview.kind {
        case "album": "Albums"
        case "track": "Tracks"
        default: "Artists"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(title).font(.system(size: 15, weight: .medium))
                        if overview.peak { PeakBadge(style: .card(color)) }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(overview.count?.formatted() ?? "–").font(.reportCondensed(40))
                        if let change = overview.change {
                            ReportChangeView(change: change, onColor: true)
                        }
                    }
                }
                Spacer()
                if !overview.bars.isEmpty {
                    MiniBars(values: overview.bars)
                }
            }
            .foregroundStyle(.black)
            .padding(16)
            .background(color, in: NotchedRectangle())

            if let top = overview.items.first {
                hero(top)
                    .padding(.top, 10)
                VStack(spacing: 14) {
                    ForEach(Array(overview.items.dropFirst().enumerated()), id: \.offset) { offset, item in
                        Button { presenter.show(item) } label: {
                            HStack(spacing: 12) {
                                Text("#\(offset + 2)").frame(width: 26, alignment: .leading)
                                Text(item.name ?? "").lineLimit(1)
                                Spacer()
                                Text(item.scrobbles?.formatted() ?? "")
                            }
                            .contentShape(.rect)
                        }
                    }
                }
                .font(.system(size: 15, weight: .semibold))
                .padding(16)
                .background(ReportColor.gluon)
            } else {
                ProgressView().frame(height: 200)
            }
        }
        .buttonStyle(.plain)
        .navigationDestination(item: $fullChart) { ReportLinkView(link: $0) }
    }

    /// The #1 item's photo card. It's tappable with a gesture rather than a button, because a
    /// button would also take taps meant for the buttons on top of it.
    private func hero(_ item: ReportContent.Item) -> some View {
        heroCard(item)
            .contentShape(.rect)
            .onTapGesture { presenter.show(item) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .overlay(alignment: .topTrailing) { heroButtons }
    }

    private func heroCard(_ item: ReportContent.Item) -> some View {
        ReportColor.gluon
            .frame(height: 340)
            .overlay {
                Artwork(imageID: imageID(fromURL: item.image), symbol: item.symbol, resolve: item.resolveImage, size: nil, large: true)
            }
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 10) {
                    ReportBadge(text: (item.label ?? "").replacingOccurrences(of: "#1 ", with: ""), color: color)
                    HStack(alignment: .lastTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("#1 \(item.name ?? "")").font(.system(size: 21, weight: .bold)).lineLimit(2)
                            if let subtitle = item.subtitle {
                                Text(subtitle).font(.system(size: 15, weight: .medium)).lineLimit(1)
                            }
                        }
                        Spacer()
                        if let scrobbles = item.scrobbles {
                            Text(formatScrobbles(scrobbles)).font(.system(size: 15, weight: .semibold))
                        }
                    }
                }
                .foregroundStyle(.white)
                .padding(16)
            }
            .clipped()
    }

    private var heroButtons: some View {
        HStack(spacing: 8) {
            if overview.kind == "album", hasAlbumGrid {
                Button { presenter.showAlbumGrid() } label: {
                    Label("Album grid", systemImage: "square.grid.2x2.fill")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(.black.opacity(0.6), in: .capsule)
                }
            }
            if let link = ReportLink(overview.fullChartURL) {
                Menu {
                    Button("View Full Chart", systemImage: "list.number") {
                        if case .web(let url) = link { openURL(url) } else { fullChart = link }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .rotationEffect(.degrees(90))
                        .frame(width: 32, height: 32)
                        .background(.black.opacity(0.6), in: .circle)
                }
                .accessibilityLabel("More")
            }
        }
        .foregroundStyle(.white)
        .padding(12)
    }
}

/// The share of new artists, albums, or tracks, and the top new one.
private struct NewItemsCard: View {
    let new: ReportContent.NewItems

    @Environment(ReportPresenter.self) private var presenter

    var body: some View {
        VStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 6) {
                Text(new.title ?? "").font(.system(size: 15, weight: .medium))
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(new.percent ?? "").font(.reportCondensed(40))
                    if let change = new.change { ReportChangeView(change: change) }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ReportColor.gluon, in: NotchedRectangle())

            if let item = new.item {
                Button { presenter.show(item) } label: {
                    HStack(spacing: 12) {
                        Artwork(imageID: imageID(fromURL: item.image), symbol: item.symbol, resolve: item.resolveImage, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("#1 \(item.name ?? "")").font(.system(size: 14, weight: .bold)).lineLimit(1)
                            if let scrobbles = item.scrobbles {
                                Text(formatScrobbles(scrobbles)).font(.system(size: 14))
                            }
                        }
                        Spacer()
                    }
                    .padding(20)
                    .background(ReportColor.gluon)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// "Did you know?" facts, with their highlighted words in blue.
private struct FactCard: View {
    let fact: ReportContent.Fact

    @Environment(ReportPresenter.self) private var presenter

    var body: some View {
        if fact.item != nil {
            Button { presenter.show(fact.item) } label: { card }
                .buttonStyle(.plain)
        } else {
            card
        }
    }

    private var card: some View {
        VStack(spacing: 6) {
            Artwork(
                imageID: imageID(fromURL: fact.image ?? fact.item?.image), symbol: "music.note",
                resolve: fact.item?.resolveImage, size: 130, large: true
            )
            .padding(.top, -56)
            .padding(.bottom, 12)
            Text("Did you know?").font(.system(size: 16, weight: .bold))
            Text(attributed)
                .font(.system(size: 15, weight: .medium))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.bottom, 24)
        .background(ReportColor.gluon)
        .padding(.top, 56)
    }

    private var attributed: AttributedString {
        var string = AttributedString(fact.text)
        for highlight in fact.highlights {
            if let range = string.range(of: highlight) {
                string[range].foregroundColor = fact.item == nil ? .white : ReportColor.skyDancer
                string[range].font = .system(size: 15, weight: .bold)
            }
        }
        return string
    }
}

// MARK: Quick facts

private struct QuickFactCard: View {
    let fact: ReportContent.QuickFact

    var body: some View {
        ReportLinkButton(url: fact.url) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(fact.title ?? "").font(.system(size: 15, weight: .medium))
                    if fact.peak { PeakBadge(style: .fact) }
                    Spacer()
                    if fact.url != nil {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(ReportColor.romanBath)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(fact.value ?? "").font(.reportCondensed(40))
                    if let detail = fact.detail {
                        Text(detail.uppercased()).font(.reportCondensed(20))
                    }
                    if let change = fact.change { ReportChangeView(change: change) }
                }
                if let comparison = fact.comparison {
                    Text(comparison)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(ReportColor.romanBath)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ReportColor.gluon, in: NotchedRectangle())
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

// MARK: Leaderboards

/// The user's rank among the people they follow, and a card for each person.
private struct LeaderboardView: View {
    let board: ReportContent.Leaderboard

    var body: some View {
        ReportSection(title: board.title ?? "Leaderboard") {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Your rank").font(.system(size: 15, weight: .medium))
                    Spacer()
                    if board.direction != .none {
                        Image(systemName: board.direction == .up ? "arrow.up" : "arrow.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(board.direction == .up ? ReportColor.bruniGreen : ReportColor.watermelon)
                            .frame(width: 24, height: 24)
                            .background(.black.opacity(0.3), in: .circle)
                    }
                }
                rank
                if let comparison = board.comparison {
                    Text(comparison).font(.system(size: 14)).foregroundStyle(ReportColor.jacaranda)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: 0x2A1418))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(board.entries, id: \.self) { entry($0) }
                }
            }
        }
    }

    private var rank: some View {
        let parts = (board.rank ?? "").split(separator: "/")
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(parts.first.map(String.init) ?? "").font(.reportCondensed(44))
            if parts.count > 1 {
                Text("/\(parts[1])").font(.reportCondensed(22))
            }
        }
    }

    private func entry(_ entry: ReportContent.Leaderboard.Entry) -> some View {
        NavigationLink(value: Route.user(entry.username ?? "")) {
            ReportColor.gluon
                .frame(width: 200, height: 260)
                .overlay {
                    Artwork(imageID: imageID(fromURL: entry.image), symbol: "music.mic", size: nil, large: true)
                        .overlay(Color.black.opacity(0.5))
                }
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 10) {
                        Artwork(imageID: imageID(fromURL: entry.avatar), symbol: "person.fill", size: 36, circular: true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.username ?? "").font(.system(size: 14, weight: .bold))
                            Text(entry.value ?? "").font(.system(size: 13))
                        }
                    }
                    .padding(12)
                }
                .overlay(alignment: .bottom) {
                    HStack(alignment: .bottom) {
                        Text(entry.rank.map(String.init) ?? "").font(.reportCondensed(44))
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(entry.caption ?? "").font(.system(size: 13))
                            Text(entry.artist ?? "").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        }
                    }
                    .padding(12)
                }
                .clipped()
                .contentShape(.rect)
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }
}

// MARK: Components

/// An arrow and a percentage or difference, as Last.fm shows changes from the previous period.
struct ReportChangeView: View {
    let change: ReportContent.Change
    /// Black text, for the colored cards.
    var onColor = false

    var body: some View {
        HStack(spacing: 3) {
            if change.direction != .none {
                Image(systemName: change.direction == .up ? "arrow.up" : "arrow.down").font(.system(size: 10, weight: .heavy))
            }
            Text(change.text)
        }
        .font(.system(size: 14, weight: .bold))
        .foregroundStyle(color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(change.direction == .down ? "Down" : change.direction == .up ? "Up" : "") \(change.text)")
    }

    private var color: Color {
        if onColor { return .black }
        switch change.direction {
        case .up: return ReportColor.bruniGreen
        case .down: return ReportColor.watermelon
        case .none: return ReportColor.romanBath
        }
    }
}

/// Last.fm's "PEAK" badge, for a period that beat every earlier one.
private struct PeakBadge: View {
    enum Style {
        case headline
        case card(Color)
        case fact
    }

    let style: Style

    var body: some View {
        let colors: (background: Color, foreground: Color) = switch style {
        case .headline: (.black, .white)
        case .card(let color): (.black, color)
        case .fact: (ReportColor.bruniGreen, .black)
        }
        Text("PEAK")
            .font(.system(size: 11, weight: .heavy))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(colors.background)
            .foregroundStyle(colors.foreground)
    }
}

/// The colored label on an item, like "Top Artist" or "#2 Top Album".
struct ReportBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(.black)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(color, in: .rect(cornerRadius: 2))
    }
}

struct ChartLegend: View {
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

struct ReportStat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 15, weight: .medium))
            Text(value).font(.reportCondensed(28))
        }
    }
}

private struct StatPair: View {
    let first: (String, String)
    let second: (String, String)

    init(_ first: (String, String), _ second: (String, String)) {
        self.first = first
        self.second = second
    }

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            ReportStat(label: first.0, value: first.1)
            ReportStat(label: second.0, value: second.1)
        }
    }
}

/// A large heading underlined to its width, like "CHARTS" and "QUICK FACTS".
private struct ReportHeading: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.reportCondensed(30))
            .padding(.bottom, 10)
            .overlay(alignment: .bottom) { Rectangle().frame(height: 2) }
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A chart's title with a rule under it, then the chart.
private struct ReportSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 14) {
                Text(title.uppercased()).font(.reportCondensed(21)).accessibilityAddTraits(.isHeader)
                Rectangle().fill(.white.opacity(0.15)).frame(height: 1)
            }
            content()
        }
    }
}

/// A rectangle with its top right corner cut off.
nonisolated struct NotchedRectangle: Shape {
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

/// Stripes, like the border under the period bar and the decade chart's bars.
struct Stripes: View {
    enum Direction { case diagonal, vertical }

    let color: Color
    var stripe: Color = .black
    var angle = Direction.diagonal

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color))
            var lines = Path()
            switch angle {
            case .diagonal:
                var x = -size.height
                while x < size.width {
                    lines.move(to: CGPoint(x: x, y: size.height))
                    lines.addLine(to: CGPoint(x: x + size.height, y: 0))
                    x += 5
                }
            case .vertical:
                var x: CGFloat = 1
                while x < size.width {
                    lines.move(to: CGPoint(x: x, y: 0))
                    lines.addLine(to: CGPoint(x: x, y: size.height))
                    x += 3.5
                }
            }
            context.stroke(lines, with: .color(stripe), lineWidth: 2)
        }
    }
}

// MARK: Style

extension ReportKind {
    /// The headline color Last.fm uses for each kind of report.
    var accent: Color {
        switch self {
        case .week: Color(hex: 0xFFCACE)
        case .month: Color(hex: 0xC0ECE2)
        case .year: Color(hex: 0xF7D7FF)
        }
    }
}

/// Last.fm's palette, from its listening report pages.
enum ReportColor {
    static let gluon = Color(hex: 0x1A1B1E)
    static let lavender = Color(hex: 0xC490FF)
    static let bruniGreen = Color(hex: 0x51FFC5)
    static let sweetGarden = Color(hex: 0x61D4B6)
    static let skyDancer = Color(hex: 0x469DF8)
    static let watermelon = Color(hex: 0xFA4B4B)
    static let jacaranda = Color(hex: 0xA7ACB7)
    static let romanBath = Color(hex: 0x8E95A3)
    static let storm = Color(hex: 0x697180)
    static let clockStart = Color(hex: 0x0066FF)
    static let clockEnd = Color(hex: 0xAED9FF)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

extension Font {
    /// Stands in for Barlow Semi Condensed, Last.fm's display font.
    static func reportCondensed(_ size: CGFloat) -> Font {
        .system(size: size, weight: .bold).width(.condensed)
    }
}
