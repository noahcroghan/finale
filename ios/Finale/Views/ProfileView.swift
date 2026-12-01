import SwiftUI

/// A user's page: their stats, links to each section of their profile, and their recent scrobbles.
struct ProfileView: View {
    let username: String
    let isMe: Bool

    @State private var scrobbleChanges: [Track: ScrobbleChange] = [:]
    @State private var isManagingScrobbles = false

    var body: some View {
        PagedList { try await Lastfm.recentTracks(username, page: $0) } header: {
            UserHeader(username: username)
            ForEach(ProfileSection.allCases, id: \.self) { section in
                NavigationLink(value: Route.section(username: username, section)) {
                    Label(section.title, systemImage: section.symbol)
                }
            }
            Text("Recent Scrobbles")
                .font(.title3.bold())
                .padding(.top, 12)
                .listRowSeparator(.hidden, edges: .bottom)
        } row: { track in
            if isMe {
                RecentScrobbleRow(track: track, change: $scrobbleChanges[track])
            } else {
                TrackRow(track: track)
            }
        }
        .navigationTitle(username)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isMe {
                ToolbarItem {
                    Menu("Account", systemImage: "person.crop.circle") {
                        Button("Manage Scrobbles", systemImage: "pencil") { isManagingScrobbles = true }
                        Link("View on Last.fm", destination: URL(string: "https://www.last.fm/user/\(username)")!)
                        Button("Log Out", role: .destructive) { Session.shared.logOut() }
                    }
                }
            }
        }
        .navigationDestination(isPresented: $isManagingScrobbles) {
            ScrobbleManagerView(username: username)
        }
    }
}

/// The pages linked from a profile. New profile features go here, so the profile stays one list.
enum ProfileSection: CaseIterable, Hashable {
    case topArtists
    case topAlbums
    case topTracks
    case reports
    case friends

    var title: String {
        switch self {
        case .topArtists: "Top Artists"
        case .topAlbums: "Top Albums"
        case .topTracks: "Top Tracks"
        case .reports: "Listening Reports"
        case .friends: "Friends"
        }
    }

    var symbol: String {
        switch self {
        case .topArtists: "music.mic"
        case .topAlbums: "square.stack"
        case .topTracks: "music.note"
        case .reports: "chart.bar.xaxis"
        case .friends: "person.2"
        }
    }

    @ViewBuilder
    func destination(username: String) -> some View {
        switch self {
        case .topArtists, .topAlbums, .topTracks:
            TopChartView(username: username, section: self)
        case .reports:
            ReportView(username: username)
        case .friends:
            PagedList { try await Lastfm.friends(username, page: $0) } row: { UserRow(user: $0) }
                .navigationTitle(title)
        }
    }
}

/// A user's top artists, albums, or tracks over a chosen period.
private struct TopChartView: View {
    let username: String
    let section: ProfileSection

    @AppStorage("period") private var period = Period.sevenDays

    var body: some View {
        content
            .id(period)
            .navigationTitle(section.title)
            .toolbar {
                ToolbarItem {
                    Picker("Period", selection: $period) {
                        ForEach(Period.allCases, id: \.self) { Text($0.title) }
                    }
                    .pickerStyle(.menu)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .topArtists:
            PagedList { try await Lastfm.topArtists(username, period: period, page: $0) } row: { ArtistRow(artist: $0) }
        case .topAlbums:
            PagedList { try await Lastfm.topAlbums(username, period: period, page: $0) } row: { AlbumRow(album: $0) }
        default:
            PagedList { try await Lastfm.topTracks(username, period: period, page: $0) } row: { TrackRow(track: $0) }
        }
    }
}

private struct UserHeader: View {
    let username: String
    @State private var user: User?

    var body: some View {
        HStack(spacing: 16) {
            Artwork(imageID: user?.imageID, symbol: "person.fill", size: 64, circular: true)
            VStack(alignment: .leading, spacing: 4) {
                if let user {
                    Text(formatScrobbles(user.playCount)).font(.headline)
                    if let registered = user.registered {
                        Text("Scrobbling since \(registered.formatted(date: .long, time: .omitted))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .frame(minHeight: 64)
        .listRowSeparator(.hidden, edges: .top)
        .task { user = try? await Lastfm.user(username) }
    }
}
