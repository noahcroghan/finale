import SwiftUI

enum ScrobbleChange {
    case deleted
    case edited(Track)
}

/// Edits the title, artist, and album of one or more scrobbles.
struct ScrobbleEditView: View {
    let tracks: [Track]
    let onSave: (ScrobbleEdit) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var artist: String
    @State private var album: String

    init(tracks: [Track], onSave: @escaping (ScrobbleEdit) -> Void) {
        self.tracks = tracks
        self.onSave = onSave
        _name = State(initialValue: Self.shared(tracks, \.name))
        _artist = State(initialValue: Self.shared(tracks, \.artist))
        _album = State(initialValue: Self.shared(tracks) { $0.album ?? "" })
    }

    /// The value every track has in common, or "" if they differ.
    private static func shared(_ tracks: [Track], _ value: (Track) -> String) -> String {
        Set(tracks.map(value)).count == 1 ? value(tracks[0]) : ""
    }

    private var edit: ScrobbleEdit {
        func changed(_ value: String, _ original: String) -> String? {
            value.isEmpty || value == original ? nil : value
        }
        return ScrobbleEdit(
            name: changed(name, Self.shared(tracks, \.name)),
            artist: changed(artist, Self.shared(tracks, \.artist)),
            album: changed(album, Self.shared(tracks) { $0.album ?? "" })
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $name, prompt: Text(name.isEmpty ? "Multiple titles" : ""))
                    TextField("Artist", text: $artist, prompt: Text(artist.isEmpty ? "Multiple artists" : ""))
                    TextField("Album", text: $album, prompt: Text(album.isEmpty ? "Multiple albums" : ""))
                } footer: {
                    Text("Empty fields keep their current values.")
                }
            }
            .navigationTitle(tracks.count == 1 ? "Edit Scrobble" : "Edit \(tracks.count) Scrobbles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(edit)
                        dismiss()
                    }
                    .disabled(edit.isEmpty)
                }
            }
        }
    }
}

/// A row in your own recent scrobbles, with swipe actions to edit or delete it.
struct RecentScrobbleRow: View {
    let track: Track
    @Binding var change: ScrobbleChange?

    @State private var isConfirmingDelete = false
    @State private var isEditing = false
    @State private var error: Error?

    var body: some View {
        switch change {
        case .deleted:
            TrackRow(track: track, note: "Deleted").opacity(0.4)
        case .edited(let edited):
            TrackRow(track: edited, note: "Edited")
        case nil:
            TrackRow(track: track)
                .swipeActions(allowsFullSwipe: false) {
                    if track.date != nil {
                        Button("Delete", systemImage: "trash") {
                            Task { if await WebLogin.shared.ensureSession() { isConfirmingDelete = true } }
                        }
                        .tint(.red)
                        if LastfmWeb.canEdit(track) {
                            Button("Edit", systemImage: "pencil") {
                                Task { if await WebLogin.shared.ensureSession() { isEditing = true } }
                            }
                        }
                    }
                }
                .confirmationDialog("Delete this scrobble?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) {
                        Task { await run { try await LastfmWeb.delete(track); return .deleted } }
                    }
                } message: {
                    Text("\(track.name) by \(track.artist)")
                }
                .sheet(isPresented: $isEditing) {
                    ScrobbleEditView(tracks: [track]) { edit in
                        Task { await run { .edited(try await LastfmWeb.edit(track, edit)) } }
                    }
                }
                .alert("Couldn't change scrobble", isPresented: .constant(error != nil)) {
                    Button("OK") { error = nil }
                } message: {
                    Text(error?.localizedDescription ?? "")
                }
        }
    }

    private func run(_ operation: () async throws -> ScrobbleChange) async {
        do {
            change = try await operation()
        } catch {
            self.error = error
        }
    }
}
