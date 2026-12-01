import Foundation

/// Image IDs found by extra lookups (artist page scraping, track info), saved in the
/// Caches directory so they survive relaunches but can be purged by the system.
enum ImageIDCache {
    private static let fileURL = URL.cachesDirectory.appending(path: "image-ids.json")
    private static var ids = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: fileURL))) ?? [:]
    private static var saveTask: Task<Void, Never>?

    static subscript(key: String) -> String? {
        get { ids[key] }
        set {
            ids[key] = newValue
            scheduleSave()
        }
    }

    /// Batches writes, since a screenful of rows can add dozens of IDs at once.
    private static func scheduleSave() {
        guard saveTask == nil else { return }
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            try? JSONEncoder().encode(ids).write(to: fileURL, options: .atomic)
            saveTask = nil
        }
    }
}
