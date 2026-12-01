import Foundation
import UIKit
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

/// Features the API doesn't support: editing and deleting scrobbles, and listening reports. These
/// use the Last.fm website with the cookies from logging in through `WebLoginView`, which WebKit persists.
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

// MARK: Listening reports

extension LastfmWeb {
    enum ReportPage {
        /// `ReportPage.js`'s JSON, for `ReportContent`.
        case report(Data)
        /// Monthly and past reports need Last.fm Pro.
        case locked
    }

    private static let reportsNeedProKey = "reportsNeedProCheckedAt"

    /// Whether the website refused a report that needs Pro in the last day, so the app doesn't
    /// spend a page load asking again for every past report.
    static var reportsNeedPro: Bool {
        get {
            let checked = UserDefaults.standard.double(forKey: reportsNeedProKey)
            return checked > 0 && Date.now.timeIntervalSince1970 - checked < 86_400
        }
        set {
            if newValue {
                UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: reportsNeedProKey)
            } else {
                UserDefaults.standard.removeObject(forKey: reportsNeedProKey)
            }
        }
    }

    /// Loads a listening report page in a hidden web view and reads it with `ReportPage.js`.
    /// Report pages are public, but they're behind a bot check that only a browser passes, and
    /// they render their charts from tables and data attributes, which a web view reads reliably.
    /// The website login's cookies only add the album grid, on the user's own report.
    static func report(path: String) async throws -> ReportPage {
        try await ReportPageLoader().load(URL(string: "https://www.last.fm/\(path)")!)
    }
}

private final class ReportPageLoader {
    private static let script = Bundle.main.url(forResource: "ReportPage", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    private static var rules: WKContentRuleList?

    private struct Status: Decodable {
        let status: String
    }

    func load(_ url: URL) async throws -> LastfmWeb.ReportPage {
        let configuration = WKWebViewConfiguration()
        if let rules = await Self.contentRules() {
            configuration.userContentController.add(rules)
        }
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        webView.isUserInteractionEnabled = false
        webView.alpha = 0
        // WebKit throttles pages that aren't in a window.
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        window?.insertSubview(webView, at: 0)
        defer {
            webView.stopLoading()
            webView.removeFromSuperview()
        }
        webView.load(URLRequest(url: url))

        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(500))
            guard let json = await evaluate(webView),
                  let data = json.data(using: .utf8),
                  let status = try? JSONDecoder().decode(Status.self, from: data)
            else { continue }
            switch status.status {
            case "ok": return .report(data)
            case "locked": return .locked
            default: continue
            }
        }
        throw LastfmError(code: 0, message: "Last.fm's website took too long to load the report.")
    }

    private func evaluate(_ webView: WKWebView) async -> String? {
        await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(Self.script) { result, _ in
                continuation.resume(returning: result as? String)
            }
        }
    }

    /// The report's data is in the HTML, so images, fonts, ads, and other sites' scripts can be skipped.
    private static func contentRules() async -> WKContentRuleList? {
        if let rules { return rules }
        let json = """
            [
                {"trigger": {"url-filter": ".*", "resource-type": ["image", "font", "media", "popup"]}, "action": {"type": "block"}},
                {"trigger": {"url-filter": ".*", "load-type": ["third-party"]}, "action": {"type": "block"}}
            ]
            """
        rules = try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "listening-report",
            encodedContentRuleList: json
        )
        return rules
    }
}
