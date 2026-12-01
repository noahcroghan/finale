import SwiftUI

/// Country outlines from Natural Earth (public domain, 1:110m), stored in `countries.json` as
/// ISO country codes mapped to rings of longitude and latitude in tenths of a degree.
nonisolated final class WorldMap: Sendable {
    static let shared = WorldMap()

    /// Each country's outer rings, as (longitude, latitude) pairs.
    let countries: [String: [[(Double, Double)]]]

    private init() {
        guard let url = Bundle.main.url(forResource: "countries", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: [[Int]]].self, from: data)
        else {
            countries = [:]
            return
        }
        countries = raw.mapValues { rings in
            rings.map { flat in
                stride(from: 0, to: flat.count - 1, by: 2).map { (Double(flat[$0]) / 10, Double(flat[$0 + 1]) / 10) }
            }
        }
    }

    // The Miller projection, cropped like Last.fm's map to leave out Antarctica.
    static let minLatitude = -56.0
    static let maxLatitude = 84.0

    static func projectedY(_ latitude: Double) -> Double {
        let radians = latitude * .pi / 180
        return 1.25 * log(tan(.pi / 4 + 0.4 * radians))
    }

    static var aspectRatio: Double {
        (2 * .pi) / (projectedY(maxLatitude) - projectedY(minLatitude))
    }

    static func point(_ longitude: Double, _ latitude: Double, in size: CGSize) -> CGPoint {
        let top = projectedY(maxLatitude)
        let height = top - projectedY(minLatitude)
        let clamped = min(max(latitude, minLatitude), maxLatitude)
        return CGPoint(
            x: (longitude + 180) / 360 * size.width,
            y: (top - projectedY(clamped)) / height * size.height
        )
    }

    func path(_ code: String, in size: CGSize) -> Path {
        var path = Path()
        for ring in countries[code] ?? [] {
            guard let first = ring.first else { continue }
            path.move(to: Self.point(first.0, first.1, in: size))
            for (longitude, latitude) in ring.dropFirst() {
                path.addLine(to: Self.point(longitude, latitude, in: size))
            }
            path.closeSubpath()
        }
        return path
    }
}

/// Last.fm's artist map: countries shaded by how much the user listened to their artists.
/// Tapping a country shows its top artist.
struct ArtistMap: View {
    let countries: [ReportContent.Country]
    let select: (ReportContent.Item) -> Void

    @State private var selected: String?

    private var selectedCountry: ReportContent.Country? {
        countries.first { $0.code == (selected ?? countries.first?.code) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Canvas { context, size in
                let map = WorldMap.shared
                let shading = Dictionary(countries.enumerated().map { ($1.code, opacity($0)) }, uniquingKeysWith: { first, _ in first })
                for code in map.countries.keys {
                    let path = map.path(code, in: size)
                    let fill: Color = if code == selectedCountry?.code {
                        .white
                    } else if let opacity = shading[code] {
                        ReportColor.skyDancer.opacity(opacity)
                    } else {
                        Color(hex: 0x1F2733)
                    }
                    context.fill(path, with: .color(fill))
                    context.stroke(path, with: .color(.black), lineWidth: 0.5)
                }
            }
            .aspectRatio(WorldMap.aspectRatio, contentMode: .fit)
            .contentShape(.rect)
            .gesture(SpatialTapGesture().onEnded { tap($0.location) })
            .overlay {
                GeometryReader { geometry in
                    Color.clear.onAppear { mapSize = geometry.size }
                        .onChange(of: geometry.size) { mapSize = geometry.size }
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Artist map")
            .accessibilityValue(countries.prefix(10).map { "\($0.name ?? $0.code): \($0.artist ?? "")" }.joined(separator: ", "))

            if let country = selectedCountry {
                Button {
                    select(item(country))
                } label: {
                    HStack(spacing: 12) {
                        Artwork(
                            imageID: imageID(fromURL: country.image), symbol: "music.mic",
                            resolve: { await Lastfm.imageID(for: Artist(name: country.artist ?? "")) }, size: 40
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Top Artist • \(country.name ?? country.code)").font(.system(size: 14, weight: .medium))
                            Text(country.artist ?? "").font(.system(size: 14, weight: .bold))
                        }
                        Spacer()
                        Text(formatScrobbles(country.scrobbles))
                            .font(.system(size: 13))
                            .foregroundStyle(ReportColor.romanBath)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @State private var mapSize: CGSize = .zero

    /// Last.fm fades from full to a fifth of the color down the ranking.
    private func opacity(_ index: Int) -> Double {
        guard countries.count > 1 else { return 1 }
        return 1 - 0.8 * Double(index) / Double(countries.count - 1)
    }

    private func tap(_ location: CGPoint) {
        guard mapSize != .zero else { return }
        let map = WorldMap.shared
        // Countries with data first, so small ones aren't hidden by neighbors' outlines.
        let codes = countries.map(\.code) + map.countries.keys.filter { code in !countries.contains { $0.code == code } }
        guard let code = codes.first(where: { map.path($0, in: mapSize).contains(location) }) else { return }
        if countries.contains(where: { $0.code == code }) {
            selected = code
        }
    }

    private func item(_ country: ReportContent.Country) -> ReportContent.Item {
        ReportContent.Item(
            kind: "artist",
            label: country.name,
            name: country.artist,
            image: country.image,
            stats: [ReportContent.Stat(title: "Scrobbles", value: country.scrobbles.formatted())],
            pageURL: country.artistURL
        )
    }
}
