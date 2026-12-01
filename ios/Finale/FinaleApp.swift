import SwiftUI

@main
struct FinaleApp: App {
    init() {
        // Artwork downloads through URLSession.shared, which caches in URLCache. The default size is too small for lists of artwork.
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 256 << 20)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let username = Session.shared.username {
                    MainView(username: username)
                } else {
                    LoginView()
                }
            }
            .tint(.red)
        }
    }
}

struct MainView: View {
    let username: String

    var body: some View {
        TabView {
            NavigationStack {
                ProfileView(username: username, isMe: true).routes()
            }
            .tabItem { Label("Profile", systemImage: "person") }

            NavigationStack {
                SearchView().routes()
            }
            .tabItem { Label("Search", systemImage: "magnifyingglass") }

            NavigationStack {
                ScrobbleView()
            }
            .tabItem { Label("Scrobble", systemImage: "plus.circle") }
        }
        .sheet(isPresented: Bindable(WebLogin.shared).isPresented, onDismiss: { WebLogin.shared.finish(false) }) {
            WebLoginView()
        }
    }
}
