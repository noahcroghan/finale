import Foundation

// Each model decodes from every response format Last.fm uses for it, so one
// type covers e.g. recent scrobbles, top tracks, search results, and album
// track listings.

nonisolated struct Track: Hashable, Decodable {
    var name: String
    var artist: String
    var album: String?
    var url: URL?
    var imageID: String?
    var date: Date?
    var isNowPlaying = false
    var isLoved = false
    var playCount: Int?

    init(name: String, artist: String, album: String? = nil) {
        self.name = name
        self.artist = artist
        self.album = album
    }

    init(from decoder: Decoder) throws {
        let json = try decoder.container(keyedBy: Key.self)
        name = try json.decode(String.self, forKey: "name")
        artist = json.name("artist") ?? ""
        album = json.name("album")
        url = json.url("url")
        imageID = json.imageID()
        date = json.date("date")
        isNowPlaying = json.nested("@attr")?.string("nowplaying") == "true"
        isLoved = json.string("loved") == "1"
        playCount = json.int("playcount")
    }
}

nonisolated struct Album: Hashable, Decodable {
    var name: String
    var artist: String
    var url: URL?
    var imageID: String?
    var playCount: Int?

    init(name: String, artist: String) {
        self.name = name
        self.artist = artist
    }

    init(from decoder: Decoder) throws {
        let json = try decoder.container(keyedBy: Key.self)
        // track.getInfo calls it "title".
        name = try json.string("title") ?? json.decode(String.self, forKey: "name")
        artist = json.name("artist") ?? ""
        url = json.url("url")
        imageID = json.imageID()
        playCount = json.int("playcount")
    }
}

nonisolated struct Artist: Hashable, Decodable {
    var name: String
    var url: URL?
    var playCount: Int?

    init(name: String) {
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let json = try decoder.container(keyedBy: Key.self)
        name = try json.decode(String.self, forKey: "name")
        url = json.url("url")
        playCount = json.int("playcount")
    }
}

nonisolated struct User: Hashable, Decodable {
    var name: String
    var realName: String?
    var url: URL?
    var imageID: String?
    var playCount: Int
    var registered: Date?

    init(from decoder: Decoder) throws {
        let json = try decoder.container(keyedBy: Key.self)
        name = try json.decode(String.self, forKey: "name")
        realName = json.string("realname").flatMap { $0.isEmpty ? nil : $0 }
        url = json.url("url")
        imageID = json.imageID()
        playCount = json.int("playcount") ?? 0
        registered = json.date("registered")
    }
}

/// Global and per-user play counts shown at the top of detail pages.
nonisolated struct Stats: Hashable {
    var playCount: Int
    var listeners: Int
    var userPlayCount: Int

    init(_ json: JSON) {
        playCount = json.int("playcount") ?? 0
        listeners = json.int("listeners") ?? 0
        userPlayCount = json.int("userplaycount") ?? 0
    }
}

nonisolated struct TrackInfo: Decodable {
    var track: Track
    var album: Album?
    var stats: Stats
    var isLoved: Bool
    var tags: [String]
    var wiki: String?

    init(from decoder: Decoder) throws {
        let json = try decoder.container(keyedBy: Key.self)
        album = try json.decodeIfPresent(Album.self, forKey: "album")
        track = try Track(from: decoder)
        track.album = album?.name
        track.imageID = album?.imageID
        stats = Stats(json)
        isLoved = json.string("userloved") == "1"
        tags = try json.tags("toptags")
        wiki = json.wiki("wiki")
    }
}

nonisolated struct AlbumInfo: Decodable {
    var album: Album
    var stats: Stats
    var tracks: [Track]
    var tags: [String]
    var wiki: String?

    init(from decoder: Decoder) throws {
        let json = try decoder.container(keyedBy: Key.self)
        album = try Album(from: decoder)
        stats = Stats(json)
        tracks = try json.nested("tracks")?.list("track") ?? []
        for index in tracks.indices {
            tracks[index].album = album.name
            tracks[index].imageID = album.imageID
        }
        tags = try json.tags("tags")
        wiki = json.wiki("wiki")
    }
}

nonisolated struct ArtistInfo: Decodable {
    var artist: Artist
    var stats: Stats
    var tags: [String]
    var bio: String?

    init(from decoder: Decoder) throws {
        let json = try decoder.container(keyedBy: Key.self)
        artist = try Artist(from: decoder)
        stats = json.nested("stats").map(Stats.init) ?? Stats(json)
        tags = try json.tags("tags")
        bio = json.wiki("bio")
    }
}

/// One of an artist's tags, with a weight from 0 to 100.
nonisolated struct TagCount: Decodable {
    var name: String
    var count: Int

    init(from decoder: Decoder) throws {
        let json = try decoder.container(keyedBy: Key.self)
        name = try json.decode(String.self, forKey: "name")
        count = json.int("count") ?? 0
    }
}

enum Period: String, CaseIterable {
    case sevenDays = "7day"
    case oneMonth = "1month"
    case threeMonths = "3month"
    case sixMonths = "6month"
    case twelveMonths = "12month"
    case overall

    var title: String {
        switch self {
        case .sevenDays: "7 Days"
        case .oneMonth: "1 Month"
        case .threeMonths: "3 Months"
        case .sixMonths: "6 Months"
        case .twelveMonths: "12 Months"
        case .overall: "Overall"
        }
    }
}

nonisolated struct LastfmError: LocalizedError {
    let code: Int
    let message: String

    var errorDescription: String? { message }
}
