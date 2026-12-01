import SwiftUI

struct AlbumView: View {
    let album: Album

    var body: some View {
        Loader { try await Lastfm.albumInfo(album) } content: { info in
            List {
                HeaderArtwork(imageID: info.album.imageID, symbol: "square.stack")
                Section { Scoreboard(stats: info.stats) }
                AboutSection(tags: info.tags, wiki: info.wiki)
                Section {
                    ArtistRow(artist: Artist(name: info.album.artist))
                }
                if !info.tracks.isEmpty {
                    Section("Tracks") {
                        ForEach(info.tracks, id: \.self) { TrackRow(track: $0, showsArtist: false) }
                    }
                }
            }
            .toolbar {
                if let url = info.album.url {
                    ShareLink(item: url)
                }
            }
        }
        .navigationTitle(album.name)
    }
}
