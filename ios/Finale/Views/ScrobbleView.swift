import SwiftUI

/// Scrobbles a track manually. Shown as a tab, or as a sheet prefilled from a track page.
struct ScrobbleView: View {
    var track: Track?

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var useCustomDate = false
    @State private var date = Date.now
    @State private var isScrobbling = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                TextField("Song", text: $name)
                TextField("Artist", text: $artist)
                TextField("Album (optional)", text: $album)
            }
            Section {
                Toggle("Custom timestamp", isOn: $useCustomDate)
                if useCustomDate {
                    // Last.fm rejects scrobbles more than two weeks old.
                    DatePicker("Timestamp", selection: $date, in: Date.now.addingTimeInterval(-14 * 24 * 60 * 60)...Date.now)
                }
            }
            Section {
                Button {
                    Task { await scrobble() }
                } label: {
                    if isScrobbling {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("Scrobble").frame(maxWidth: .infinity)
                    }
                }
                .disabled(name.isEmpty || artist.isEmpty || isScrobbling)
            }
        }
        .navigationTitle("Scrobble")
        .toolbar {
            if track != nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .alert(message ?? "", isPresented: .constant(message != nil)) {
            Button("OK") { message = nil }
        }
        .onAppear {
            guard let track, name.isEmpty else { return }
            name = track.name
            artist = track.artist
            album = track.album ?? ""
        }
    }

    private func scrobble() async {
        isScrobbling = true
        defer { isScrobbling = false }
        do {
            let accepted = try await Lastfm.scrobble(
                Track(name: name, artist: artist, album: album),
                at: useCustomDate ? date : .now
            )
            guard accepted else {
                message = "Last.fm ignored this scrobble."
                return
            }
            if track != nil {
                dismiss()
            } else {
                name = ""
                artist = ""
                album = ""
                message = "Scrobbled successfully!"
            }
        } catch {
            message = error.localizedDescription
        }
    }
}
