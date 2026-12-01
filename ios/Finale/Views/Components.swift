import SwiftUI

// MARK: Navigation

enum Route: Hashable {
    case track(Track)
    case album(Album)
    case artist(Artist)
    case user(String)
    case section(username: String, ProfileSection)
    case report(ReportLink)
}

extension View {
    func routes() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .track(let track): TrackView(track: track)
            case .album(let album): AlbumView(album: album)
            case .artist(let artist): ArtistView(artist: artist)
            case .user(let username): ProfileView(username: username, isMe: false)
            case .section(let username, let section): section.destination(username: username)
            case .report(let link): ReportLinkView(link: link)
            }
        }
    }
}

// MARK: Rows

struct Artwork: View {
    let imageID: String?
    let symbol: String
    /// Looks up the image when `imageID` is nil.
    var resolve: (() async -> String?)?
    /// Nil fills the space offered, without rounded corners.
    var size: CGFloat? = 48
    var large = false
    var circular = false

    @State private var resolvedID: String?
    @State private var image: UIImage?
    @State private var loadedURL: URL?

    private var url: URL? {
        (imageID ?? resolvedID).map { Lastfm.imageURL($0, large: large) }
    }

    private var shape: AnyShape {
        circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: (size ?? 0) / 12))
    }

    var body: some View {
        // The image fills the frame from an overlay, so a photo that isn't square can't spill past
        // the frame and widen what the view takes taps for, like a neighboring card's.
        Color.clear
            .frame(width: size, height: size)
            .frame(maxWidth: size == nil ? .infinity : nil, maxHeight: size == nil ? .infinity : nil)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill().accessibilityHidden(true)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: (size ?? 120) * 0.4))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.quaternary)
                        .accessibilityHidden(true)
                }
            }
            .clipShape(shape)
            .contentShape(shape)
            .task(id: imageID) {
                if imageID == nil, resolvedID == nil, let resolve {
                    resolvedID = await resolve()
                }
            }
            // Unlike AsyncImage, this retries when the row reappears after an interrupted load.
            .task(id: url) {
                guard url != loadedURL || image == nil else { return }
                image = nil
                guard let url, let (data, _) = try? await URLSession.shared.data(from: url) else { return }
                image = UIImage(data: data)
                loadedURL = url
            }
    }
}

struct EntityRow: View {
    let title: String
    var subtitle: String?
    var trailing: String?
    var imageID: String?
    var resolveImage: (() async -> String?)?
    var symbol: String
    var circular = false
    var isLoved = false

    var body: some View {
        HStack(spacing: 12) {
            Artwork(imageID: imageID, symbol: symbol, resolve: resolveImage, circular: circular)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if isLoved {
                Image(systemName: "heart.fill").font(.caption).foregroundStyle(.tint)
            }
            if let trailing {
                Text(trailing).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct TrackRow: View {
    let track: Track
    var showsArtist = true
    /// Replaces the trailing date or play count.
    var note: String?

    var body: some View {
        NavigationLink(value: Route.track(track)) {
            EntityRow(
                title: track.name,
                subtitle: showsArtist ? track.artist : nil,
                trailing: trailing,
                imageID: track.imageID,
                resolveImage: { await Lastfm.imageID(for: track) },
                symbol: "music.note",
                isLoved: track.isLoved
            )
        }
    }

    private var trailing: String? {
        if let note { return note }
        if track.isNowPlaying { return "Now playing" }
        if let date = track.date { return formatDate(date) }
        return track.playCount.map(formatScrobbles)
    }
}

struct AlbumRow: View {
    let album: Album

    var body: some View {
        NavigationLink(value: Route.album(album)) {
            EntityRow(
                title: album.name,
                subtitle: album.artist,
                trailing: album.playCount.map(formatScrobbles),
                imageID: album.imageID,
                resolveImage: { await Lastfm.imageID(for: album) },
                symbol: "square.stack"
            )
        }
    }
}

struct ArtistRow: View {
    let artist: Artist

    var body: some View {
        NavigationLink(value: Route.artist(artist)) {
            EntityRow(
                title: artist.name,
                trailing: artist.playCount.map(formatScrobbles),
                resolveImage: { await Lastfm.imageID(for: artist) },
                symbol: "music.mic",
                circular: true
            )
        }
    }
}

struct UserRow: View {
    let user: User

    var body: some View {
        NavigationLink(value: Route.user(user.name)) {
            EntityRow(
                title: user.name,
                subtitle: user.realName,
                imageID: user.imageID,
                symbol: "person.fill",
                circular: true
            )
        }
    }
}

// MARK: Loading

/// An infinitely scrolling list that loads one page at a time.
struct PagedList<Item, Header: View, Row: View>: View {
    let load: (Int) async throws -> [Item]
    @ViewBuilder let header: () -> Header
    @ViewBuilder let row: (Item) -> Row

    @State private var items: [Item] = []
    @State private var nextPage = 1
    @State private var hasMore = true
    @State private var isLoading = false
    @State private var error: Error?

    var body: some View {
        List {
            header()
            ForEach(items.indices, id: \.self) { index in
                row(items[index])
                    .listRowSeparator(index == 0 && Header.self == EmptyView.self ? .hidden : .automatic, edges: .top)
            }
            if let error {
                ErrorView(error: error) {
                    self.error = nil
                    Task { await loadMore() }
                }
            } else if hasMore {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .task(id: items.count) { await loadMore() }
            } else if items.isEmpty {
                Text("Nothing here yet.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .refreshable {
            if let fresh = try? await load(1) {
                items = fresh
                nextPage = 2
                hasMore = fresh.count >= Lastfm.pageSize
                error = nil
            }
        }
    }

    private func loadMore() async {
        guard hasMore, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await load(nextPage)
            items += page
            nextPage += 1
            hasMore = page.count >= Lastfm.pageSize
        } catch is CancellationError {
        } catch let urlError as URLError where urlError.code == .cancelled {
        } catch {
            self.error = error
        }
    }
}

extension PagedList where Header == EmptyView {
    init(load: @escaping (Int) async throws -> [Item], @ViewBuilder row: @escaping (Item) -> Row) {
        self.init(load: load, header: { EmptyView() }, row: row)
    }
}

/// Loads a value once, showing a spinner and then the content or an error.
struct Loader<Value, Content: View>: View {
    let load: () async throws -> Value
    @ViewBuilder let content: (Value) -> Content

    @State private var result: Result<Value, Error>?

    var body: some View {
        switch result {
        case .success(let value):
            content(value)
        case .failure(let error):
            ErrorView(error: error) { result = nil }
        case nil:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task {
                    do {
                        result = .success(try await load())
                    } catch is CancellationError {
                    } catch {
                        result = .failure(error)
                    }
                }
        }
    }
}

struct ErrorView: View {
    let error: Error
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text(error.localizedDescription)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Try Again", action: retry)
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}

// MARK: Detail pages

struct Scoreboard: View {
    let stats: Stats

    var body: some View {
        HStack {
            item("Scrobbles", stats.playCount)
            item("Listeners", stats.listeners)
            item("Your scrobbles", stats.userPlayCount)
        }
    }

    private func item(_ label: String, _ value: Int) -> some View {
        VStack(spacing: 2) {
            Text(value, format: .number).font(.headline)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Tags and wiki text shared by the track, album, and artist pages.
struct AboutSection: View {
    let tags: [String]
    let wiki: String?

    var body: some View {
        if !tags.isEmpty || wiki != nil {
            Section {
                if !tags.isEmpty {
                    Text(tags.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                }
                if let wiki {
                    Text(wiki).font(.subheadline)
                }
            }
        }
    }
}

struct HeaderArtwork: View {
    let imageID: String?
    let symbol: String
    var resolve: (() async -> String?)?

    var body: some View {
        if imageID != nil || resolve != nil {
            Artwork(imageID: imageID, symbol: symbol, resolve: resolve, size: 240, large: true)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
        }
    }
}

// MARK: Formatting

func formatScrobbles(_ count: Int) -> String {
    "\(count.formatted()) \(count == 1 ? "scrobble" : "scrobbles")"
}

func formatDate(_ date: Date) -> String {
    if date.timeIntervalSinceNow > -24 * 60 * 60 {
        return date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
    }
    return date.formatted(date: .abbreviated, time: .shortened)
}
