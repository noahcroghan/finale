import SwiftUI

struct ArtistView: View {
    let artist: Artist

    var body: some View {
        Loader {
            async let info = Lastfm.artistInfo(artist)
            async let albums = Lastfm.artistTopAlbums(artist, limit: 10)
            async let tracks = Lastfm.artistTopTracks(artist, limit: 10)
            return try await (info: info, albums: albums, tracks: tracks)
        } content: { result in
            List {
                HeaderArtwork(imageID: nil, symbol: "music.mic") { await Lastfm.imageID(for: artist) }
                Section { Scoreboard(stats: result.info.stats) }
                AboutSection(tags: result.info.tags, wiki: result.info.bio)
                if !result.tracks.isEmpty {
                    Section("Top Tracks") {
                        ForEach(result.tracks, id: \.self) { TrackRow(track: $0, showsArtist: false) }
                    }
                }
                if !result.albums.isEmpty {
                    Section("Top Albums") {
                        ForEach(result.albums, id: \.self) { AlbumRow(album: $0) }
                    }
                }
            }
            .toolbar {
                if let url = result.info.artist.url {
                    ShareLink(item: url)
                }
            }
        }
        .navigationTitle(artist.name)
    }
}
