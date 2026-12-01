import Charts
import SwiftUI

// Pages and sheets opened from a listening report: item popups, the album grid, and the
// library pages that the report links to on the website.

// MARK: Links

/// Opens a report link: the app's own page for library links, the website for the rest.
struct ReportLinkButton<Label: View>: View {
    let url: String?
    @ViewBuilder let label: () -> Label

    var body: some View {
        switch ReportLink(url) {
        case .web(let url)?:
            Link(destination: url, label: label)
        case let link?:
            NavigationLink(value: Route.report(link), label: label)
        case nil:
            label()
        }
    }
}

/// The app's version of a library page on the website.
struct ReportLinkView: View {
    let link: ReportLink

    var body: some View {
        switch link {
        case .scrobbles(let username, let interval):
            PagedList {
                try await Lastfm.recentTracks(username, page: $0, from: interval.start, to: interval.end)
            } row: { track in
                if !track.isNowPlaying { TrackRow(track: track) }
            }
            .navigationTitle(title(interval))
        case .chart(let username, let kind, let interval):
            ReportChartList(username: username, kind: kind, interval: interval)
        case .loved(let username):
            PagedList { try await Lastfm.lovedTracks(username, page: $0) } row: { TrackRow(track: $0) }
                .navigationTitle("Loved Tracks")
        case .web(let url):
            Link(url.absoluteString, destination: url)
        }
    }

    private func title(_ interval: DateInterval) -> String {
        interval.duration > 2 * 86_400
            ? interval.start.formatted(.dateTime.month(.wide).year())
            : interval.start.formatted(date: .complete, time: .omitted)
    }
}

/// Every artist, album, or track in a report period, like "View full chart" on the website.
private struct ReportChartList: View {
    let username: String
    let kind: String
    let interval: DateInterval

    var body: some View {
        Group {
            switch kind {
            case "albums":
                Loader { try await Lastfm.topAlbums(username, in: interval) } content: { albums in
                    List(albums.indices, id: \.self) { AlbumRow(album: albums[$0]) }.listStyle(.plain)
                }
            case "tracks":
                Loader { try await Lastfm.topTracks(username, in: interval) } content: { tracks in
                    List(tracks.indices, id: \.self) { TrackRow(track: tracks[$0]) }.listStyle(.plain)
                }
            default:
                Loader { try await Lastfm.topArtists(username, in: interval) } content: { artists in
                    List(artists.indices, id: \.self) { ArtistRow(artist: artists[$0]) }.listStyle(.plain)
                }
            }
        }
        .navigationTitle("Top \(kind.capitalized)")
    }
}

// MARK: Item popup

/// Shows popups for the report's items. The report page puts one in the environment.
@Observable
final class ReportPresenter {
    /// One sheet shows either, since a view can only present one sheet at a time.
    struct Presented: Identifiable {
        enum Content {
            case item(ReportContent.Item)
            case albumGrid
        }

        let id = UUID()
        let content: Content
    }

    var presented: Presented?

    func show(_ item: ReportContent.Item?) {
        if let item { presented = Presented(content: .item(item)) }
    }

    func showAlbumGrid() {
        presented = Presented(content: .albumGrid)
    }
}

extension ReportContent.Item {
    var route: Route? {
        guard let name else { return nil }
        switch resolvedKind {
        case .artist: return .artist(Artist(name: name))
        case .album: return .album(Album(name: name, artist: subtitle ?? ""))
        case .track: return .track(Track(name: name, artist: subtitle ?? ""))
        }
    }

    var color: Color {
        switch resolvedKind {
        case .artist: ReportColor.lavender
        case .album: ReportColor.bruniGreen
        case .track: ReportColor.skyDancer
        }
    }

    var symbol: String {
        switch resolvedKind {
        case .artist: "music.mic"
        case .album: "square.stack"
        case .track: "music.note"
        }
    }

    /// Looks up the image when the report doesn't have one.
    var resolveImage: () async -> String? {
        let name = name ?? ""
        let artist = subtitle ?? ""
        switch resolvedKind {
        case .artist: return { await Lastfm.imageID(for: Artist(name: name)) }
        case .album: return { await Lastfm.imageID(for: Album(name: name, artist: artist)) }
        case .track: return { await Lastfm.imageID(for: Track(name: name, artist: artist)) }
        }
    }
}

/// The website's popup for an item: its image, scrobbles, listener bracket, and listening over time.
struct ReportItemSheet: View {
    let item: ReportContent.Item
    let username: String

    @Environment(\.dismiss) private var dismiss

    private var noun: String {
        switch item.resolvedKind {
        case .artist: "Artist"
        case .album: "Album"
        case .track: "Track"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ReportColor.gluon
                        .frame(height: 270)
                        .overlay {
                            Artwork(
                                imageID: imageID(fromURL: item.image), symbol: item.symbol,
                                resolve: item.resolveImage, size: nil, large: true
                            )
                        }
                        .clipped()
                        .overlay(alignment: .bottomLeading) {
                            if let label = item.label {
                                ReportBadge(text: label, color: item.color)
                                    .padding(.leading, 20)
                                    .alignmentGuide(.bottom) { $0[VerticalAlignment.center] }
                            }
                        }

                    VStack(alignment: .leading, spacing: 24) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name ?? "").font(.system(size: 26, weight: .bold))
                            if let subtitle = item.subtitle {
                                Text(subtitle).font(.system(size: 15, weight: .semibold))
                            }
                        }
                        if !item.stats.isEmpty {
                            HStack(alignment: .top, spacing: 36) {
                                ForEach(item.stats, id: \.self) { stat in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(stat.title ?? "").font(.system(size: 15, weight: .medium))
                                        Text((stat.value ?? "").uppercased()).font(.reportCondensed(26))
                                    }
                                }
                            }
                        }
                        if let user = item.user, let labels = item.labels, user.count == labels.count {
                            ListeningOverTime(item: item, user: user, labels: labels)
                        }
                        Rectangle().fill(.white.opacity(0.3)).frame(height: 1)
                        VStack(alignment: .leading, spacing: 16) {
                            if let route = item.route {
                                NavigationLink(value: route) { arrowLabel("View \(noun)’s page") }
                            }
                            if let library = item.libraryURL.flatMap(URL.init(string:)) {
                                let owner = username == Session.shared.username ? "your" : "\(username)’s"
                                Link(destination: library) { arrowLabel("View \(noun) in \(owner) library") }
                            }
                        }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(item.color)
                    }
                    .padding(20)
                    .padding(.top, 12)
                }
            }
            .background(ReportColor.gluon)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            .routes()
        }
        .tint(.white)
        .environment(\.colorScheme, .dark)
        .presentationBackground(ReportColor.gluon)
    }

    private func arrowLabel(_ text: String) -> some View {
        HStack(spacing: 8) {
            Text(text)
            Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold))
        }
    }
}

/// The user's running total of scrobbles across the period, against the average listener's.
private struct ListeningOverTime: View {
    let item: ReportContent.Item
    let user: [Int]
    let labels: [String]

    var body: some View {
        let global = item.global.flatMap { $0.count == labels.count ? $0 : nil }
        Chart {
            if let global {
                series(global, name: item.globalLabel ?? "Average", color: .white.opacity(0.6))
            }
            series(user, name: item.userLabel ?? "You", color: item.color)
        }
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks { AxisValueLabel().foregroundStyle(ReportColor.romanBath).font(.system(size: 11)) }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(Color(hex: 0x333333))
                AxisValueLabel().foregroundStyle(ReportColor.romanBath).font(.system(size: 11))
            }
        }
        .frame(height: 180)
    }

    @ChartContentBuilder
    private func series(_ values: [Int], name: String, color: Color) -> some ChartContent {
        ForEach(values.indices, id: \.self) { index in
            AreaMark(
                x: .value("Month", labels[index]),
                yStart: .value("Start", 0),
                yEnd: .value("Scrobbles", values[index]),
                series: .value("Listener", name)
            )
            .foregroundStyle(LinearGradient(colors: [color.opacity(0.45), color.opacity(0)], startPoint: .top, endPoint: .bottom))
            LineMark(x: .value("Month", labels[index]), y: .value("Scrobbles", values[index]), series: .value("Listener", name))
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 1.5))
        }
        if let last = values.indices.last {
            PointMark(x: .value("Month", labels[last]), y: .value("Scrobbles", values[last]))
                .symbolSize(0)
                .annotation(position: .top, alignment: .trailing, spacing: 4) {
                    Text(name).font(.system(size: 11, weight: .medium)).foregroundStyle(color)
                }
        }
    }
}

// MARK: Album grid

/// The website's 5×5 grid of the period's top albums, to share as an image.
struct AlbumGridSheet: View {
    let albums: [ReportContent.GridAlbum]
    let username: String
    let periodTitle: String

    @State private var showsInfo = false
    @State private var bordered = false
    @State private var images: [Int: UIImage] = [:]
    @State private var rendered: Image?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    grid
                    VStack(spacing: 4) {
                        Toggle("Album info on grid", isOn: $showsInfo)
                        Toggle("Include borders", isOn: $bordered)
                    }
                    .tint(ReportColor.bruniGreen)
                    .font(.system(size: 15, weight: .medium))
                    .padding(.horizontal, 24)
                    if let rendered {
                        ShareLink(item: rendered, preview: SharePreview("Album grid", image: rendered)) {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .font(.system(size: 15, weight: .semibold))
                                .padding(.horizontal, 24)
                                .padding(.vertical, 12)
                                .background(.white, in: .capsule)
                                .foregroundStyle(.black)
                        }
                    } else {
                        ProgressView()
                    }
                }
                .padding(.vertical, 16)
            }
            .background(ReportColor.gluon)
            .navigationTitle("Album grid")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .tint(.white)
        .environment(\.colorScheme, .dark)
        .presentationBackground(ReportColor.gluon)
        .task { await loadImages() }
        .onChange(of: showsInfo) { render() }
        .onChange(of: bordered) { render() }
    }

    private var grid: some View {
        AlbumGrid(albums: albums, images: images, showsInfo: showsInfo, bordered: bordered, username: username, periodTitle: periodTitle)
            .padding(.horizontal, 16)
    }

    private func loadImages() async {
        await withTaskGroup(of: (Int, UIImage?).self) { group in
            for (index, album) in albums.prefix(25).enumerated() {
                group.addTask {
                    var id = imageID(fromURL: album.image)
                    if id == nil {
                        id = await Lastfm.imageID(for: Album(name: album.name ?? "", artist: album.artist ?? ""))
                    }
                    guard let id else { return (index, nil) }
                    // Some downloads fail when all 25 start at once, so fall back to the small size.
                    for large in [true, false] {
                        if let (data, _) = try? await URLSession.shared.data(from: await Lastfm.imageURL(id, large: large)),
                           let image = UIImage(data: data) {
                            return (index, image)
                        }
                    }
                    return (index, nil)
                }
            }
            for await (index, image) in group {
                images[index] = image
            }
        }
        render()
    }

    /// Draws the grid at a fixed size for sharing, since the images are already loaded.
    private func render() {
        let renderer = ImageRenderer(
            content: AlbumGrid(albums: albums, images: images, showsInfo: showsInfo, bordered: bordered, username: username, periodTitle: periodTitle)
                .frame(width: 400)
                .environment(\.colorScheme, .dark)
        )
        renderer.scale = 3
        rendered = renderer.uiImage.map { Image(uiImage: $0) }
    }
}

private struct AlbumGrid: View {
    let albums: [ReportContent.GridAlbum]
    let images: [Int: UIImage]
    let showsInfo: Bool
    let bordered: Bool
    let username: String
    let periodTitle: String

    var body: some View {
        let spacing: CGFloat = bordered ? 6 : 0
        VStack(spacing: 0) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: 5), spacing: spacing) {
                ForEach(albums.prefix(25).indices, id: \.self) { index in
                    cell(index)
                }
            }
            .padding(bordered ? 10 : 0)
            HStack(spacing: 6) {
                Text(username).bold()
                Text("|")
                Text(periodTitle)
                Spacer()
            }
            .font(.system(size: 13))
            .foregroundStyle(.white)
            .padding(12)
            ReportColor.lavender.frame(height: 3)
        }
        .background(.black)
    }

    private func cell(_ index: Int) -> some View {
        Color(white: 0.12)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = images[index] {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .overlay(alignment: .bottomLeading) {
                if showsInfo {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(albums[index].name ?? "").bold()
                        Text(albums[index].artist ?? "")
                    }
                    .font(.system(size: 7))
                    .lineLimit(1)
                    .foregroundStyle(.white)
                    .padding(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: bordered ? 6 : 0))
    }
}
