import SwiftUI

struct ProfileView: View {
    enum Tab: String, CaseIterable {
        case recent = "Recent"
        case artists = "Artists"
        case albums = "Albums"
        case tracks = "Tracks"
        case friends = "Friends"
    }

    let username: String
    let isMe: Bool

    @State private var tab = Tab.recent
    @State private var scrobbleChanges: [Track: ScrobbleChange] = [:]
    @State private var isManagingScrobbles = false
    @AppStorage("period") private var period = Period.sevenDays

    var body: some View {
        content
            .id("\(tab)\(period)")
            .safeAreaInset(edge: .top) {
                Picker("Tab", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.bottom, 8)
                .background(.bar)
            }
            .navigationTitle(username)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if [.artists, .albums, .tracks].contains(tab) {
                    ToolbarItem {
                        Picker("Period", selection: $period) {
                            ForEach(Period.allCases, id: \.self) { Text($0.title) }
                        }
                        .pickerStyle(.menu)
                    }
                }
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

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .recent:
            PagedList { try await Lastfm.recentTracks(username, page: $0) } header: {
                UserHeader(username: username)
            } row: { track in
                if isMe {
                    RecentScrobbleRow(track: track, change: $scrobbleChanges[track])
                } else {
                    TrackRow(track: track)
                }
            }
        case .artists:
            PagedList { try await Lastfm.topArtists(username, period: period, page: $0) } row: { ArtistRow(artist: $0) }
        case .albums:
            PagedList { try await Lastfm.topAlbums(username, period: period, page: $0) } row: { AlbumRow(album: $0) }
        case .tracks:
            PagedList { try await Lastfm.topTracks(username, period: period, page: $0) } row: { TrackRow(track: $0) }
        case .friends:
            PagedList { try await Lastfm.friends(username, page: $0) } row: { UserRow(user: $0) }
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
