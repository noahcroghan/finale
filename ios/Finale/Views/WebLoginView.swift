import SwiftUI
import WebKit

/// Asks the user to log in to the Last.fm website when a feature needs it.
/// The sheet is attached once, in `MainView`.
@Observable
final class WebLogin {
    static let shared = WebLogin()

    var isPresented = false
    private var continuation: CheckedContinuation<Bool, Never>?

    /// Returns whether a website session exists, showing the login sheet first if needed.
    func ensureSession() async -> Bool {
        if await LastfmWeb.hasSession() { return true }
        guard continuation == nil else { return false }
        isPresented = true
        return await withCheckedContinuation { continuation = $0 }
    }

    func finish(_ success: Bool) {
        isPresented = false
        continuation?.resume(returning: success)
        continuation = nil
    }
}

struct WebLoginView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("Some features, like editing scrobbles and full listening reports, use the Last.fm website, so you need to log in there once.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding()
                WebView(url: Lastfm.authorizationURL)
            }
            .navigationTitle("Log in to Last.fm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { WebLogin.shared.finish(false) }
                }
            }
        }
    }
}

/// Loads Last.fm's app authorization page. Reaching the callback means the user logged in,
/// so WebKit's cookie store now has the website session.
private struct WebView: UIViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard navigationAction.request.url?.scheme == Lastfm.callbackScheme else { return .allow }
            LastfmWeb.markLoggedIn()
            WebLogin.shared.finish(await LastfmWeb.hasSession())
            return .cancel
        }
    }
}
