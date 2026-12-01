import Foundation
import WebKit

/// New values for one or more scrobbles. A nil field keeps its current value.
struct ScrobbleEdit {
    var name: String?
    var artist: String?
    var album: String?

    var isEmpty: Bool { name == nil && artist == nil && album == nil }

    func applied(to track: Track) -> Track {
        Track(name: name ?? track.name, artist: artist ?? track.artist, album: album ?? track.album)
    }
}

/// Editing and deleting scrobbles, which the API doesn't support. These use the Last.fm
/// website with the cookies from logging in through `WebLoginView`, which WebKit persists.
enum LastfmWeb {
    /// Last.fm only accepts scrobbles from the last two weeks, and editing re-scrobbles.
    static func canEdit(_ track: Track) -> Bool {
        guard let date = track.date else { return false }
        return date > .now.addingTimeInterval(-14 * 24 * 60 * 60)
    }

    /// Last.fm sets session cookies for anonymous visitors too, so a session only counts once
    /// the user has finished logging in (see `WebLoginView`).
    static func hasSession() async -> Bool {
        guard UserDefaults.standard.bool(forKey: loggedInKey) else { return false }
        let cookies = await cookies()
        return cookies.contains { $0.name == "sessionid" } && cookies.contains { $0.name == "csrftoken" }
    }

    static func markLoggedIn() {
        UserDefaults.standard.set(true, forKey: loggedInKey)
    }

    static func clearSession() async {
        UserDefaults.standard.removeObject(forKey: loggedInKey)
        await WKWebsiteDataStore.default().removeData(
            ofTypes: [WKWebsiteDataTypeCookies],
            modifiedSince: .distantPast
        )
    }

    static func delete(_ track: Track) async throws {
        guard let date = track.date else { return }
        let data = try await post("library/delete", [
            "artist_name": track.artist,
            "track_name": track.name,
            "timestamp": "\(Int(date.timeIntervalSince1970))",
        ])
        // Without a valid session, Last.fm responds with an HTML page instead of JSON.
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            await clearSession()
            throw sessionExpired
        }
        guard json["result"] as? Bool == true else {
            throw LastfmError(code: 0, message: "Last.fm couldn't delete \(track.name).")
        }
    }

    /// Last.fm ignores a re-scrobble of an existing scrobble, so this deletes the original first.
    static func edit(_ track: Track, _ edit: ScrobbleEdit) async throws -> Track {
        guard let date = track.date, canEdit(track) else {
            throw LastfmError(code: 0, message: "Only scrobbles from the last two weeks can be edited.")
        }
        try await delete(track)
        var edited = edit.applied(to: track)
        guard try await Lastfm.scrobble(edited, at: date) else {
            throw LastfmError(
                code: 0,
                message: "Deleted the original scrobble, but Last.fm ignored the edited one (\(edited.name) by \(edited.artist))."
            )
        }
        edited.date = date
        edited.imageID = track.imageID
        return edited
    }

    private static let loggedInKey = "lastfmWebLoggedIn"

    private static func cookies() async -> [HTTPCookie] {
        await WKWebsiteDataStore.default().httpCookieStore.allCookies().filter {
            $0.domain.hasSuffix("last.fm") && ($0.expiresDate ?? .distantFuture) > .now
        }
    }

    private static func post(_ path: String, _ params: [String: String]) async throws -> Data {
        let cookies = await cookies()
        guard let username = Session.shared.username,
              let csrfToken = cookies.first(where: { $0.name == "csrftoken" })?.value
        else { throw sessionExpired }

        let userURL = URL(string: "https://www.last.fm/user/\(Lastfm.encode(username))")!
        var request = URLRequest(url: userURL.appending(path: path))
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.allHTTPHeaderFields = HTTPCookie.requestHeaderFields(with: cookies)
        request.setValue(userURL.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = params.merging(["csrfmiddlewaretoken": csrfToken, "ajax": "1"]) { $1 }
        request.httpBody = Data(body.map { "\(Lastfm.encode($0))=\(Lastfm.encode($1))" }.joined(separator: "&").utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 403 {
            await clearSession()  // So the next attempt asks the user to log in again.
            throw sessionExpired
        }
        return data
    }

    private static let sessionExpired = LastfmError(
        code: 0,
        message: "Your Last.fm website login has expired. Try again to log in."
    )
}
