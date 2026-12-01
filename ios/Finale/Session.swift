import Foundation
import Observation

/// The logged-in Last.fm account.
@Observable
final class Session {
    static let shared = Session()

    private(set) var username: String?
    private(set) var key: String?

    private init() {
        let defaults = UserDefaults.standard
        // Copy the login saved by the Flutter version of the app so updating doesn't log users out.
        if defaults.string(forKey: "name") == nil,
           let name = defaults.string(forKey: "flutter.name"),
           let key = defaults.string(forKey: "flutter.key") {
            defaults.set(name, forKey: "name")
            defaults.set(key, forKey: "key")
        }
        username = defaults.string(forKey: "name")
        key = defaults.string(forKey: "key")
    }

    func logIn(username: String, key: String) {
        UserDefaults.standard.set(username, forKey: "name")
        UserDefaults.standard.set(key, forKey: "key")
        self.username = username
        self.key = key
    }

    func logOut() {
        Task { await LastfmWeb.clearSession() }
        UserDefaults.standard.removeObject(forKey: "name")
        UserDefaults.standard.removeObject(forKey: "key")
        username = nil
        key = nil
    }
}
