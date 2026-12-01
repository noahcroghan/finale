import CryptoKit
import Foundation

/// The Last.fm API. See https://www.last.fm/api.
enum Lastfm {
    static let pageSize = 50

    static let authorizationURL: URL = {
        var components = URLComponents(string: "https://www.last.fm/api/auth")!
        components.queryItems = [
            URLQueryItem(name: "api_key", value: Env.apiKey),
            URLQueryItem(name: "cb", value: "\(callbackScheme)://web.finale.app/auth"),
        ]
        return components.url!
    }()

    static let callbackScheme = "finale-auth"

    static func imageURL(_ id: String, large: Bool = false) -> URL {
        URL(string: "https://lastfm.freetls.fastly.net/i/u/\(large ? "470x470" : "174s")/\(id).jpg")!
    }

    // MARK: Auth

    static func session(token: String) async throws -> (name: String, key: String) {
        let session = try await call("auth.getSession", ["token": token], post: true).nested("session")
        guard let name = session?.string("name"), let key = session?.string("key") else {
            throw LastfmError(code: 0, message: "Invalid session response")
        }
        return (name, key)
    }

    // MARK: Users

    static func user(_ username: String) async throws -> User {
        try await call("user.getInfo", ["user": username]).decode(User.self, forKey: "user")
    }

    static func recentTracks(
        _ username: String,
        page: Int,
        from: Date? = nil,
        to: Date? = nil,
        limit: Int = pageSize
    ) async throws -> [Track] {
        var params = [
            "user": username,
            "page": "\(page)",
            "limit": "\(limit)",
            "extended": "1",
            "sk": Session.shared.key ?? "",
        ]
        params["from"] = from.map { "\(Int($0.timeIntervalSince1970))" }
        params["to"] = to.map { "\(Int($0.timeIntervalSince1970))" }
        do {
            var tracks: [Track] = try await list("user.getRecentTracks", params, path: ["recenttracks", "track"])
            // The currently playing track is included at the top of every page.
            if page > 1, tracks.first?.isNowPlaying == true {
                tracks.removeFirst()
            }
            return tracks
        } catch let error as LastfmError where error.code == 17 {
            throw LastfmError(
                code: 17,
                message: "\(username) has hidden their recent listening information."
            )
        }
    }

    static func topArtists(_ username: String, period: Period, page: Int) async throws -> [Artist] {
        try await list(
            "user.getTopArtists",
            ["user": username, "period": period.rawValue, "page": "\(page)"],
            path: ["topartists", "artist"]
        )
    }

    static func topAlbums(_ username: String, period: Period, page: Int) async throws -> [Album] {
        try await list(
            "user.getTopAlbums",
            ["user": username, "period": period.rawValue, "page": "\(page)"],
            path: ["topalbums", "album"]
        )
    }

    static func topTracks(_ username: String, period: Period, page: Int) async throws -> [Track] {
        try await list(
            "user.getTopTracks",
            ["user": username, "period": period.rawValue, "page": "\(page)"],
            path: ["toptracks", "track"]
        )
    }

    static func friends(_ username: String, page: Int) async throws -> [User] {
        try await list("user.getFriends", ["user": username, "page": "\(page)"], path: ["friends", "user"])
    }

    static func lovedTracks(_ username: String, page: Int) async throws -> [Track] {
        try await list("user.getLovedTracks", ["user": username, "page": "\(page)"], path: ["lovedtracks", "track"])
    }

    // MARK: Listening reports

    /// The number of scrobbles in a date range.
    static func scrobbleCount(_ username: String, in interval: DateInterval) async throws -> Int {
        let response = try await call("user.getRecentTracks", rangeParams(username, interval).merging(["limit": "1"]) { $1 })
        return response.nested("recenttracks")?.nested("@attr")?.int("total") ?? 0
    }

    /// When the user first scrobbled, which bounds their listening reports. Saved, since it
    /// takes two requests: one to count the pages, and one for the last page.
    static func firstScrobbleDate(_ username: String) async throws -> Date? {
        let key = "firstScrobble.\(username.lowercased())"
        if let saved = UserDefaults.standard.object(forKey: key) as? Date { return saved }
        var params = ["user": username, "limit": "1"]
        let first = try await call("user.getRecentTracks", params).nested("recenttracks")
        let pages = first?.nested("@attr")?.int("totalPages") ?? 0
        guard pages > 0 else { return nil }
        params["page"] = "\(pages)"
        let tracks: [Track] = try await call("user.getRecentTracks", params).nested("recenttracks")?.list("track") ?? []
        // The last page can also have the currently playing track, which has no date.
        guard let date = tracks.compactMap(\.date).min() else { return nil }
        UserDefaults.standard.set(date, forKey: key)
        return date
    }

    /// Every scrobble in a date range, loading several pages at once.
    static func scrobbles(
        _ username: String,
        in interval: DateInterval,
        progress: (_ loaded: Int, _ total: Int) -> Void
    ) async throws -> [Track] {
        let first = try await scrobblePage(username, interval, page: 1)
        let totalPages = max(1, first.totalPages)
        var pages = [1: first.tracks]
        progress(1, totalPages)
        try await withThrowingTaskGroup(of: (Int, [Track]).self) { group in
            var nextPage = 2
            while nextPage <= totalPages || !group.isEmpty {
                // Four requests at a time, since Last.fm allows about five a second.
                while nextPage <= totalPages, nextPage - 1 - pages.count < 4 {
                    let page = nextPage
                    group.addTask { (page, try await scrobblePage(username, interval, page: page).tracks) }
                    nextPage += 1
                }
                guard let (page, tracks) = try await group.next() else { break }
                pages[page] = tracks
                progress(pages.count, totalPages)
            }
        }
        // The currently playing track has no date, and is on every page.
        return pages.keys.sorted().flatMap { pages[$0]! }.filter { $0.date != nil }
    }

    private static func scrobblePage(
        _ username: String,
        _ interval: DateInterval,
        page: Int
    ) async throws -> (tracks: [Track], totalPages: Int) {
        var params = rangeParams(username, interval)
        params["page"] = "\(page)"
        params["limit"] = "200"
        var attempt = 0
        while true {
            do {
                let response = try await call("user.getRecentTracks", params).nested("recenttracks")
                let tracks: [Track] = try response?.list("track") ?? []
                return (tracks, response?.nested("@attr")?.int("totalPages") ?? 1)
            } catch let error as LastfmError where error.code == 17 {
                throw LastfmError(code: 17, message: "\(username) has hidden their recent listening information.")
            } catch {
                // Deep pages fail now and then, and long reports can hit the rate limit.
                attempt += 1
                guard attempt < 4, !(error is CancellationError) else { throw error }
                try await Task.sleep(for: .seconds(attempt))
            }
        }
    }

    private static func rangeParams(_ username: String, _ interval: DateInterval) -> [String: String] {
        [
            "user": username,
            "from": "\(Int(interval.start.timeIntervalSince1970))",
            // Both ends are inclusive.
            "to": "\(Int(interval.end.timeIntervalSince1970) - 1)",
        ]
    }

    static func topArtists(_ username: String, in interval: DateInterval) async throws -> [Artist] {
        try await list("user.getWeeklyArtistChart", rangeParams(username, interval), path: ["weeklyartistchart", "artist"])
    }

    static func topAlbums(_ username: String, in interval: DateInterval) async throws -> [Album] {
        try await list("user.getWeeklyAlbumChart", rangeParams(username, interval), path: ["weeklyalbumchart", "album"])
    }

    static func topTracks(_ username: String, in interval: DateInterval) async throws -> [Track] {
        try await list("user.getWeeklyTrackChart", rangeParams(username, interval), path: ["weeklytrackchart", "track"])
    }

    private static var artistTags: [String: [TagCount]] = [:]

    static func tags(for artist: String) async throws -> [TagCount] {
        if let tags = artistTags[artist] { return tags }
        let tags: [TagCount] = try await list("artist.getTopTags", ["artist": artist], path: ["toptags", "tag"])
        artistTags[artist] = tags
        return tags
    }

    // MARK: Search

    static func searchTracks(_ query: String, page: Int) async throws -> [Track] {
        try await list("track.search", ["track": query, "page": "\(page)"], path: ["results", "trackmatches", "track"])
    }

    static func searchArtists(_ query: String, page: Int) async throws -> [Artist] {
        try await list("artist.search", ["artist": query, "page": "\(page)"], path: ["results", "artistmatches", "artist"])
    }

    static func searchAlbums(_ query: String, page: Int) async throws -> [Album] {
        try await list("album.search", ["album": query, "page": "\(page)"], path: ["results", "albummatches", "album"])
    }

    // MARK: Details

    static func trackInfo(_ track: Track) async throws -> TrackInfo {
        try await call(
            "track.getInfo",
            ["track": track.name, "artist": track.artist, "username": Session.shared.username ?? ""]
        ).decode(TrackInfo.self, forKey: "track")
    }

    static func albumInfo(_ album: Album) async throws -> AlbumInfo {
        try await call(
            "album.getInfo",
            ["album": album.name, "artist": album.artist, "username": Session.shared.username ?? ""]
        ).decode(AlbumInfo.self, forKey: "album")
    }

    static func artistInfo(_ artist: Artist) async throws -> ArtistInfo {
        try await call(
            "artist.getInfo",
            ["artist": artist.name, "username": Session.shared.username ?? ""]
        ).decode(ArtistInfo.self, forKey: "artist")
    }

    static func artistTopAlbums(_ artist: Artist, limit: Int) async throws -> [Album] {
        try await list(
            "artist.getTopAlbums",
            ["artist": artist.name, "limit": "\(limit)"],
            path: ["topalbums", "album"]
        )
    }

    static func artistTopTracks(_ artist: Artist, limit: Int) async throws -> [Track] {
        try await list(
            "artist.getTopTracks",
            ["artist": artist.name, "limit": "\(limit)"],
            path: ["toptracks", "track"]
        )
    }

    // MARK: Images

    /// The track's album art, for lists that don't include it.
    static func imageID(for track: Track) async -> String? {
        await cachedImageID("track\u{0}\(track.artist)\u{0}\(track.name)") {
            try await trackInfo(track).track.imageID
        }
    }

    /// Album art, for lists like weekly charts that don't include it.
    static func imageID(for album: Album) async -> String? {
        await cachedImageID("album\u{0}\(album.artist)\u{0}\(album.name)") {
            try await albumInfo(album).album.imageID
        }
    }

    /// The API has no artist images, so this scrapes the main photo from the artist's Last.fm page.
    static func imageID(for artist: Artist) async -> String? {
        await cachedImageID("artist\u{0}\(artist.name)") {
            let url = artist.url ?? URL(string: "https://www.last.fm/music/\(encode(artist.name))")!
            let (data, _) = try await URLSession.shared.data(from: url)
            let html = String(decoding: data, as: UTF8.self)
            // e.g. <a class="header-new-gallery--link" href="/music/Artist/+images/<id>">
            let link = /<a[^>]*header-new-gallery--link[^>]*>/
            let href = /href="[^"]*\/([0-9a-f]+)"/
            guard let tag = html.firstMatch(of: link), let id = tag.output.firstMatch(of: href) else {
                return nil
            }
            return String(id.output.1)
        }
    }

    private static var imageIDs: [String: Task<String?, Error>] = [:]

    /// Fetches each image ID once, saving the ones it finds across launches and retrying after errors.
    private static func cachedImageID(_ key: String, fetch: @escaping () async throws -> String?) async -> String? {
        if let id = ImageIDCache[key] { return id }
        let task = imageIDs[key] ?? Task { try await fetch() }
        imageIDs[key] = task
        do {
            let id = try await task.value
            if let id { ImageIDCache[key] = id }
            return id
        } catch {
            imageIDs[key] = nil
            return nil
        }
    }

    // MARK: Writes

    /// Returns whether Last.fm accepted the scrobble.
    static func scrobble(_ track: Track, at date: Date) async throws -> Bool {
        var params = [
            "track[0]": track.name,
            "artist[0]": track.artist,
            "timestamp[0]": "\(Int(date.timeIntervalSince1970))",
            "sk": Session.shared.key ?? "",
        ]
        if let album = track.album, !album.isEmpty {
            params["album[0]"] = album
        }
        let response = try await call("track.scrobble", params, post: true)
        return response.nested("scrobbles")?.nested("@attr")?.int("ignored") == 0
    }

    static func setLoved(_ track: Track, _ loved: Bool) async throws {
        _ = try await call(
            loved ? "track.love" : "track.unlove",
            ["track": track.name, "artist": track.artist, "sk": Session.shared.key ?? ""],
            post: true
        )
    }

    // MARK: Requests

    private static func list<T: Decodable>(
        _ method: String,
        _ params: [String: String],
        path: [Key]
    ) async throws -> [T] {
        var params = params
        params["limit"] = params["limit"] ?? "\(pageSize)"
        let response: JSON
        do {
            response = try await call(method, params)
        } catch let error as LastfmError where error.message == "no such page" {
            return []
        }
        var json: JSON? = response
        for key in path.dropLast() {
            json = json?.nested(key)
        }
        return try json?.list(path.last!) ?? []
    }

    private static func call(_ method: String, _ params: [String: String], post: Bool = false) async throws -> JSON {
        var params = params
        params["method"] = method
        params["api_key"] = Env.apiKey
        let signature = params.keys.sorted().map { $0 + params[$0]! }.joined() + Env.apiSecret
        params["api_sig"] = Insecure.MD5.hash(data: Data(signature.utf8)).map { String(format: "%02x", $0) }.joined()
        params["format"] = "json"

        let query = params.map { "\(encode($0))=\(encode($1))" }.joined(separator: "&")
        let endpoint = "https://ws.audioscrobbler.com/2.0/"
        var request: URLRequest
        if post {
            request = URLRequest(url: URL(string: endpoint)!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(query.utf8)
        } else {
            request = URLRequest(url: URL(string: "\(endpoint)?\(query)")!)
        }

        let (data, _) = try await URLSession.shared.data(for: request)
        let json = try JSONDecoder().decode(Root.self, from: data).json
        if let code = json.int("error") {
            throw LastfmError(code: code, message: json.string("message") ?? "Unknown error")
        }
        return json
    }

    private nonisolated static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    /// Percent-encodes a form or URL path value.
    nonisolated static func encode(_ string: String) -> String {
        string.addingPercentEncoding(withAllowedCharacters: unreserved)!
    }
}
