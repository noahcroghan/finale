import SwiftUI

struct TrackView: View {
    let track: Track

    var body: some View {
        Loader { try await Lastfm.trackInfo(track) } content: { info in
            Content(info: info)
        }
        .navigationTitle(track.name)
    }

    private struct Content: View {
        let info: TrackInfo
        @State private var isLoved: Bool
        @State private var isScrobbling = false

        init(info: TrackInfo) {
            self.info = info
            _isLoved = State(initialValue: info.isLoved)
        }

        var body: some View {
            List {
                HeaderArtwork(imageID: info.track.imageID, symbol: "music.note")
                Section { Scoreboard(stats: info.stats) }
                AboutSection(tags: info.tags, wiki: info.wiki)
                Section {
                    ArtistRow(artist: Artist(name: info.track.artist))
                    if let album = info.album {
                        AlbumRow(album: album)
                    }
                }
            }
            .toolbar {
                ToolbarItemGroup {
                    if let url = info.track.url {
                        ShareLink(item: url)
                    }
                    Button("Scrobble", systemImage: "plus.circle") { isScrobbling = true }
                    Button(isLoved ? "Unlove" : "Love", systemImage: isLoved ? "heart.fill" : "heart") {
                        Task {
                            if (try? await Lastfm.setLoved(info.track, !isLoved)) != nil {
                                isLoved.toggle()
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $isScrobbling) {
                NavigationStack { ScrobbleView(track: info.track) }
            }
        }
    }
}
