import Foundation

/// A string-backed coding key, so models can decode Last.fm's loosely typed
/// JSON without declaring a `CodingKeys` enum for every response format.
nonisolated struct Key: CodingKey, ExpressibleByStringLiteral {
    let stringValue: String
    var intValue: Int? { nil }

    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
    init(stringLiteral value: String) { stringValue = value }
}

typealias JSON = KeyedDecodingContainer<Key>

nonisolated extension JSON {
    func string(_ key: Key) -> String? {
        try? decodeIfPresent(String.self, forKey: key)
    }

    func nested(_ key: Key) -> JSON? {
        try? nestedContainer(keyedBy: Key.self, forKey: key)
    }

    /// Last.fm sends most numbers as strings, but not all of them.
    func int(_ key: Key) -> Int? {
        (try? decodeIfPresent(Int.self, forKey: key)) ?? string(key).flatMap { Int($0) }
    }

    /// A name that may be a plain string, `{"#text": ...}`, or `{"name": ...}`.
    func name(_ key: Key) -> String? {
        let value = string(key) ?? nested(key).flatMap { $0.string("#text") ?? $0.string("name") }
        return value?.isEmpty == false ? value : nil
    }

    func url(_ key: Key) -> URL? {
        string(key).flatMap { URL(string: $0) }
    }

    /// A date stored as `{"uts": ...}` (scrobbles) or `{"unixtime": ...}` (users).
    func date(_ key: Key) -> Date? {
        guard let object = nested(key), let seconds = object.int("uts") ?? object.int("unixtime") else {
            return nil
        }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    /// Last.fm returns a bare object instead of a one-element array, and an
    /// empty string instead of an empty array.
    func list<T: Decodable>(_ key: Key) throws -> [T] {
        guard contains(key), try !decodeNil(forKey: key), string(key) == nil else { return [] }
        if let single = try? decode(T.self, forKey: key) { return [single] }
        return try decode([T].self, forKey: key)
    }

    /// The image ID from an `image` array, e.g. `[{"#text": ".../174s/<id>.png", "size": "small"}]`.
    func imageID(_ key: Key = "image") -> String? {
        guard var images = try? nestedUnkeyedContainer(forKey: key),
              let first = try? images.nestedContainer(keyedBy: Key.self),
              let url = first.url("#text")
        else { return nil }
        let id = url.deletingPathExtension().lastPathComponent
        // Last.fm's grey star placeholder, which it returns for every artist and many tracks.
        return id.isEmpty || id == "2a96cbd8b46e442fc41c2b86b821562f" ? nil : id
    }

    /// The Last.fm wiki summary without its trailing "Read more on Last.fm" link.
    func wiki(_ key: Key) -> String? {
        guard var text = nested(key)?.string("summary") else { return nil }
        if let link = text.range(of: "<a") { text = String(text[..<link.lowerBound]) }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    func tags(_ key: Key) throws -> [String] {
        try nested(key)?.list("tag").map { (tag: Tag) in tag.name } ?? []
    }
}

private nonisolated struct Tag: Decodable {
    let name: String
}

/// Decodes to the root container of a JSON object.
nonisolated struct Root: Decodable {
    let json: JSON

    init(from decoder: Decoder) throws {
        json = try decoder.container(keyedBy: Key.self)
    }
}
