import SwiftUI

struct SearchView: View {
    enum Scope: String, CaseIterable {
        case tracks = "Tracks"
        case artists = "Artists"
        case albums = "Albums"
    }

    @State private var text = ""
    @State private var query = ""
    @State private var scope = Scope.tracks

    var body: some View {
        results
            .id("\(scope)\(query)")
            .navigationTitle("Search")
            .searchable(text: $text, prompt: "Search Last.fm")
            .searchScopes($scope) {
                ForEach(Scope.allCases, id: \.self) { Text($0.rawValue) }
            }
            .task(id: text) {
                // Debounce typing.
                do {
                    try await Task.sleep(for: .milliseconds(400))
                    query = text.trimmingCharacters(in: .whitespaces)
                } catch {}
            }
    }

    @ViewBuilder
    private var results: some View {
        if query.isEmpty {
            ContentUnavailableView("Search for tracks, artists, and albums", systemImage: "magnifyingglass")
        } else {
            switch scope {
            case .tracks:
                PagedList { try await Lastfm.searchTracks(query, page: $0) } row: { TrackRow(track: $0) }
            case .artists:
                PagedList { try await Lastfm.searchArtists(query, page: $0) } row: { ArtistRow(artist: $0) }
            case .albums:
                PagedList { try await Lastfm.searchAlbums(query, page: $0) } row: { AlbumRow(album: $0) }
            }
        }
    }
}
