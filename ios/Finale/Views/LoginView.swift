import AuthenticationServices
import SwiftUI

struct LoginView: View {
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var error: Error?

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "music.note")
                .font(.system(size: 48, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 96, height: 96)
                .background(.red, in: RoundedRectangle(cornerRadius: 22))
            Text("Finale").font(.largeTitle.bold())
            Text("A fully-featured Last.fm client and scrobbler")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Log in with Last.fm") {
                Task { await logIn() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top)
        }
        .padding()
        .alert("Couldn't log in", isPresented: .constant(error != nil)) {
            Button("OK") { error = nil }
        } message: {
            Text(error?.localizedDescription ?? "")
        }
    }

    private func logIn() async {
        do {
            let callback = try await webAuthenticationSession.authenticate(
                using: Lastfm.authorizationURL,
                callbackURLScheme: Lastfm.callbackScheme
            )
            let token = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "token" }?.value
            guard let token else { return }
            let session = try await Lastfm.session(token: token)
            Session.shared.logIn(username: session.name, key: session.key)
        } catch ASWebAuthenticationSessionError.canceledLogin {
        } catch {
            self.error = error
        }
    }
}
