# AGENTS.md

Notes for coding agents working in this repository.

## Repository layout

This is a fork of `nrubin29/finale`. The `upstream` remote points at the original repository and `origin` at the fork. It contains two apps.

The native iOS app is a SwiftUI rewrite in `ios/Finale.xcodeproj` and `ios/Finale/`, and it's where current work happens. It covers only part of the Flutter app's Last.fm features on purpose. Port a feature from the Flutter app only when asked.

The Flutter app (upstream) is in `lib/` and builds for Android, web, and macOS. Its old iOS project (`ios/Runner*`, `ios/FinaleWidget`, `ios/Flutter`) is still in `ios/`, but the native app doesn't use it. Use `lib/` as the reference when porting a feature.

## Native iOS app

### Setup and build

API keys go in the gitignored `ios/Finale/Env.swift`:

```swift
enum Env {
    static let apiKey = ""
    static let apiSecret = ""
}
```

`xcode-select` points at the Command Line Tools, so prefix Xcode tools with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` (AXe needs it too).

```sh
cd ios
# Build for a simulator (there is no test target)
xcodebuild -project Finale.xcodeproj -scheme Finale -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build
# Install and relaunch
xcrun simctl install booted <DerivedData>/Build/Products/Debug-iphonesimulator/Finale.app
xcrun simctl launch --terminate-running-process booted com.nrubintech.finale
```

### Controlling the simulator

Use AXe (`brew install cameroncooke/axe/axe`). Examples: `axe tap --label "Artists" --udid <UDID>`, `axe describe-ui --udid <UDID>`, and `axe screenshot --output x.png --udid <UDID>`. Coordinates are in points. Row swipe actions need a slower swipe than the default, for example `--duration 0.3`.

### Architecture

#### Project file

The target uses a file-system synchronized group, so any file added under `ios/Finale/` is compiled or bundled automatically. Don't edit `project.pbxproj` to add files. Keep non-source files out of that folder, because they become bundle resources.

#### Concurrency

The project uses Swift 6 with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, so code is main-actor by default. The JSON helpers and model types are marked `nonisolated`. Keep new model code that way, or decoding fails to compile with actor-isolation errors.

#### Decoding

`Lastfm/JSON.swift` adds helpers on `KeyedDecodingContainer<Key>` (typealiased as `JSON`, with string-literal keys) for Last.fm's inconsistencies. Numbers often arrive as strings. A list with one item arrives as a bare object, and an empty list as `""`. Names arrive as a string, `{"#text"}`, or `{"name"}`. A grey-star placeholder image is filtered out. Each entity (`Track`, `Album`, `Artist`, `User`) has one Swift type that decodes every response format Last.fm uses for it, and `*Info` types wrap the `getInfo` responses.

#### API client

`Lastfm/Lastfm.swift` signs every call (MD5 of the sorted `key+value` pairs plus the secret) and form-encodes values with a strict unreserved character set. Paged lists use `pageSize` (50), and `PagedList` stops loading once a page has fewer items than that. `user.getRecentTracks` repeats the now-playing track at the top of every page, and `recentTracks` removes it from pages after the first.

#### Images

Models store a Last.fm image ID, and `Lastfm.imageURL` builds the URL. When a list response has no image, `Artwork` calls its `resolve` closure. For tracks it uses the album art from `track.getInfo`. For artists it scrapes the `header-new-gallery--link` element from the artist's Last.fm page, because the API has no artist images. `ImageIDCache` saves found IDs as JSON in the Caches directory. `Artwork` loads images itself because `AsyncImage` doesn't retry after list-row reuse cancels a load. It draws the image in an overlay so a non-square photo filling a card can't spill past the frame and take taps meant for neighboring views.

#### Website features

The API can't edit or delete scrobbles, so `Lastfm/LastfmWeb.swift` posts to `www.last.fm/user/<name>/...` with cookies from a `WKWebView` login (`WebLoginView`). WebKit's default data store keeps those cookies. Last.fm sets `sessionid` and `csrftoken` for anonymous visitors too, so a session only counts after the login flow reaches the `finale-auth://` callback, which is recorded as a UserDefaults flag. A non-JSON response clears the flag. Call `await WebLogin.shared.ensureSession()` before any website action; its sheet is attached once, in `MainView`. An edit is a delete followed by a new scrobble at the original timestamp, so it only works within Last.fm's 14-day scrobble window.

#### Session

`Session.swift` stores the API session in UserDefaults (`name`, `key`). On first launch it copies `flutter.name` and `flutter.key` from the Flutter app, so users who update stay logged in.

#### Navigation

Each tab has its own `NavigationStack`. Track, album, artist, and user pages are pushed with the `Route` enum and `.routes()` from `Views/Components.swift`.

The profile is a hub, like Apple Music's Library tab: the user header, one row per `ProfileSection` (top lists, listening reports, friends), then recent scrobbles. Add a new profile feature as a `ProfileSection` case (in `Views/ProfileView.swift`) instead of adding to the tab bar or the profile toolbar. Upstream's equivalents are its profile tabs (`lib/util/profile_tab.dart`) and its Tools tab.

#### Listening reports

`Views/ReportView.swift` is a native copy of Last.fm's listening report pages (`/user/<name>/listening-report/...`). It reuses their layout, colors, chart formulas, and interactions; taps stand in for the website's hovers. The views render `ReportContent` (`Lastfm/ReportContent.swift`), which comes from one of two places.

**Website.** The report pages are behind a bot check that only a browser passes, and they keep their data in the HTML (tables and data attributes for the charts, plus hidden popups), with no separate data requests. Report pages are public; the website login's cookies only add the album grid on the user's own report (the API fills it in otherwise). `LastfmWeb.report` loads the page in a hidden `WKWebView`, blocking images and third-party resources. It then runs `Lastfm/ReportPage.js`, which reads the DOM into JSON that decodes straight into `ReportContent`. If Last.fm changes its markup, update that script. Free accounts get the latest week and year (anyone's), while months and older reports say "Report locked" without Last.fm Pro. Past report URLs look like `/year/2025`, `/year/2026/week/47`, and probably `/year/2026/month/10`. `ReportPeriod.matches` checks that a page is really for the requested period.

**API.** When the website doesn't have the report, `ReportModel` builds the same content from the API, leaving out what only the website has (listener brackets, global averages, new items, artist map, decades, fingerprint, leaderboards, listening time):
- Totals come from `user.getRecentTracks` with `limit=1`.
- Top lists come from `user.getWeekly*Chart`, which accepts any range but returns at most 1,000 items.
- The rest comes from fetching every scrobble in the period, four pages at a time. A year can take around 170 requests.

`ReportCache` keeps website reports (for six hours while recent) and API stats for periods that ended more than 14 days ago. Weeks run Friday to Thursday like Last.fm's; months and years follow the device calendar. Reports don't go back past the user's first scrobble (`Lastfm.firstScrobbleDate`, saved after the first lookup), and someone who started scrobbling after the latest finished period starts on the current one. Links in the content are website URLs, and `ReportLink` turns library pages (a day's scrobbles, full charts, loved tracks) into app pages.

The artist map draws Natural Earth's public-domain 1:110m country outlines from `Resources/countries.json`, stored as ISO codes mapped to rings of tenth-degree longitude and latitude.

## Flutter app

Setup, from the README:

```sh
cp lib/env_sample.dart lib/env.dart   # then fill in the keys
flutter pub get
dart run build_runner build           # generates the gitignored *.g.dart files (json_serializable)
flutter analyze
```

Screenshot tests are in `integration_test/screenshot_test.dart`, and `screenshot.sh` runs them on every device. The web dev server uses port 52486 (`web_dev_config.yaml`), which the web auth callback expects.

Code is split into `lib/services/` (the Last.fm API in `lastfm/`, plus Spotify, Apple Music, Strava, and ACRCloud), `lib/widgets/`, and `lib/util/` (`preferences.dart` has every persisted setting). `lib/services/lastfm/lastfm_cookie.dart` is the original website-cookie code that `LastfmWeb.swift` ports.
