import SwiftUI

/// Loads your scrobbles in a date range so you can edit or delete many at once.
struct ScrobbleManagerView: View {
    let username: String

    @State private var start = Calendar.current.date(byAdding: .day, value: -7, to: .now)!
    @State private var end = Date.now
    @State private var scrobbles: [Track]?
    @State private var loadedCount: Int?
    @State private var query = ""
    @State private var selection = Set<Int>()
    @State private var isEditing = false
    @State private var pendingEdit: ScrobbleEdit?
    @State private var isConfirmingDelete = false
    @State private var progress: (done: Int, total: Int, verb: String)?
    @State private var message: String?

    var body: some View {
        Group {
            if let scrobbles {
                list(scrobbles)
            } else {
                rangeForm
            }
        }
        .navigationTitle("Manage Scrobbles")
        .navigationBarTitleDisplayMode(.inline)
        // Makes room for the Edit and Delete bar.
        .toolbar(.hidden, for: .tabBar)
        .alert(message ?? "", isPresented: .constant(message != nil)) {
            Button("OK") { message = nil }
        }
    }

    // MARK: Choosing scrobbles

    private var rangeForm: some View {
        Form {
            Section {
                DatePicker("From", selection: $start, in: ...end, displayedComponents: .date)
                DatePicker("To", selection: $end, in: start...Date.now, displayedComponents: .date)
            } footer: {
                Text("Only scrobbles from the last two weeks can be edited. Any scrobble can be deleted.")
            }
            Section {
                Button {
                    Task { await load() }
                } label: {
                    if let loadedCount {
                        Text("Loaded \(loadedCount) scrobbles…").frame(maxWidth: .infinity)
                    } else {
                        Text("Load Scrobbles").frame(maxWidth: .infinity)
                    }
                }
                .disabled(loadedCount != nil)
            }
        }
    }

    private func load() async {
        let calendar = Calendar.current
        let from = calendar.startOfDay(for: start)
        let to = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end))!
        loadedCount = 0
        defer { loadedCount = nil }
        do {
            var all: [Track] = []
            for page in 1... {
                let batch = try await Lastfm.recentTracks(username, page: page, from: from, to: to, limit: 200)
                all += batch.filter { !$0.isNowPlaying }
                loadedCount = all.count
                if batch.filter({ !$0.isNowPlaying }).count < 200 { break }
            }
            scrobbles = all
            selection = []
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: Selecting scrobbles

    private func visibleIndices(_ scrobbles: [Track]) -> [Int] {
        guard !query.isEmpty else { return Array(scrobbles.indices) }
        return scrobbles.indices.filter { index in
            let track = scrobbles[index]
            return [track.name, track.artist, track.album ?? ""].contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    private func list(_ scrobbles: [Track]) -> some View {
        let visible = visibleIndices(scrobbles)
        let selected = selection.sorted().map { scrobbles[$0] }
        return List(selection: $selection) {
            ForEach(visible, id: \.self) { index in
                let track = scrobbles[index]
                EntityRow(
                    title: track.name,
                    subtitle: [track.artist, track.album].compactMap { $0 }.joined(separator: " · "),
                    trailing: track.date.map(formatDate),
                    imageID: track.imageID,
                    symbol: "music.note"
                )
            }
        }
        .listStyle(.plain)
        .environment(\.editMode, .constant(.active))
        .searchable(text: $query, prompt: "Filter by title, artist, or album")
        .disabled(progress != nil)
        .overlay {
            if scrobbles.isEmpty {
                ContentUnavailableView("No scrobbles in this range", systemImage: "music.note.list")
            }
        }
        .overlay {
            if let progress {
                ProgressView("\(progress.verb) \(progress.done + 1) of \(progress.total)…",
                             value: Double(progress.done), total: Double(progress.total))
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding()
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Dates") { self.scrobbles = nil }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if Set(visible).isSubset(of: selection) && !visible.isEmpty {
                    Button("Deselect All") { selection.subtract(visible) }
                } else {
                    Button("Select All") { selection.formUnion(visible) }
                }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Button("Edit") {
                    if selected.allSatisfy(LastfmWeb.canEdit) {
                        Task { if await WebLogin.shared.ensureSession() { isEditing = true } }
                    } else {
                        message = "Only scrobbles from the last two weeks can be edited. Deselect older ones to continue."
                    }
                }
                Spacer()
                Text("\(selection.count) selected").font(.footnote)
                Spacer()
                Button("Delete", role: .destructive) {
                    Task { if await WebLogin.shared.ensureSession() { isConfirmingDelete = true } }
                }
            }
        }
        .toolbar(selection.isEmpty ? .hidden : .visible, for: .bottomBar)
        .sheet(isPresented: $isEditing) {
            ScrobbleEditView(tracks: selected) { pendingEdit = $0 }
        }
        .confirmationDialog(
            "Edit \(formatCount(selection.count))?",
            isPresented: .constant(pendingEdit != nil),
            titleVisibility: .visible
        ) {
            Button("Edit") {
                let edit = pendingEdit
                pendingEdit = nil
                Task { await apply(edit) }
            }
            Button("Cancel", role: .cancel) { pendingEdit = nil }
        } message: {
            Text(pendingEdit.map(describe) ?? "")
        }
        .confirmationDialog("Delete \(formatCount(selection.count))?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await apply(nil) } }
        } message: {
            Text("This can't be undone.")
        }
    }

    // MARK: Changing scrobbles

    /// Edits the selected scrobbles, or deletes them when `edit` is nil, one at a time.
    private func apply(_ edit: ScrobbleEdit?) async {
        guard var scrobbles else { return }
        let indices = selection.sorted()
        var removed = IndexSet()
        var failures: [String] = []
        for (done, index) in indices.enumerated() {
            progress = (done, indices.count, edit == nil ? "Deleting" : "Editing")
            let track = scrobbles[index]
            do {
                if let edit {
                    scrobbles[index] = try await LastfmWeb.edit(track, edit)
                } else {
                    try await LastfmWeb.delete(track)
                    removed.insert(index)
                }
            } catch {
                failures.append("\(track.name): \(error.localizedDescription)")
            }
        }
        scrobbles.remove(atOffsets: removed)
        self.scrobbles = scrobbles
        selection = []
        progress = nil
        let verb = edit == nil ? "Deleted" : "Edited"
        let succeeded = indices.count - failures.count
        message = failures.isEmpty
            ? "\(verb) \(formatCount(succeeded))."
            : "\(verb) \(formatCount(succeeded)). \(failures.count) failed:\n\n" + failures.joined(separator: "\n")
    }

    private func describe(_ edit: ScrobbleEdit) -> String {
        [
            edit.name.map { "New title: \($0)" },
            edit.artist.map { "New artist: \($0)" },
            edit.album.map { "New album: \($0)" },
        ].compactMap { $0 }.joined(separator: "\n")
    }

    private func formatCount(_ count: Int) -> String {
        "\(count) \(count == 1 ? "scrobble" : "scrobbles")"
    }
}
