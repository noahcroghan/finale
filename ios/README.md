# Finale for iOS

A Last.fm client and scrobbler for iOS, written in SwiftUI.

## Running the app

You'll need:
* Xcode 26 or later
* A [Last.fm API key and secret](https://www.last.fm/api/account/create)

1. `$ git clone https://github.com/nrubin29/finale.git && cd finale/ios`
2. Create `Finale/Env.swift` with your Last.fm keys (it's gitignored):

   ```swift
   enum Env {
       static let apiKey = ""
       static let apiSecret = ""
   }
   ```

3. `$ open Finale.xcodeproj`
4. Under Signing & Capabilities, choose your team and, if needed, a unique bundle identifier.
5. Choose a device or simulator and click Run.
