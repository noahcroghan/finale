import Charts
import SwiftUI

// The listening report's charts. Last.fm's show a tooltip on hover; here a tap selects a bar,
// wedge, or band, and shows the same tooltip.

// MARK: Tooltip

/// Last.fm's black chart tooltip: a title, and a bold value.
struct ChartTooltip: View {
    let title: String?
    let value: String?
    /// Shows a chevron, for tooltips that open a page.
    var opensPage = false

    var body: some View {
        HStack(spacing: 8) {
            VStack(spacing: 1) {
                if let title { Text(title).font(.system(size: 12)) }
                if let value { Text(value).font(.system(size: 14, weight: .bold)) }
            }
            if opensPage {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black, in: .rect(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(.white.opacity(0.15)))
        .fixedSize()
    }
}

/// Places a tooltip just above a point, keeping it from running off either side.
private struct TooltipAnchor<Content: View>: View {
    let point: CGPoint
    let width: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        let alignment: Alignment = point.x < 70 ? .bottomLeading : point.x > width - 70 ? .bottomTrailing : .bottom
        Color.clear
            .frame(width: 0, height: 0)
            .overlay(alignment: alignment) { content().padding(.bottom, 6) }
            .position(point)
    }
}

// MARK: Bars

/// The headline and weekday charts: this period's bars beside the previous period's.
struct ReportBarChart: View {
    struct Style {
        var color: Color
        var selected: Color
        var previous: Color
        var previousSelected: Color
        var label: Color
        var gridLines = false
    }

    let bars: [ReportContent.Bar]
    let style: Style
    /// Labels to show, for charts with too many bars to label each one.
    var axisLabels: [String]?
    /// Whether the tooltip opens the bar's library page.
    var opensLinks = false

    private struct Selection: Equatable {
        var index: Int
        var previous: Bool
    }

    @State private var selection: Selection?

    private func key(_ index: Int) -> String { bars[index].label ?? "\(index)" }

    var body: some View {
        Chart {
            ForEach(bars.indices, id: \.self) { index in
                let bar = bars[index]
                BarMark(x: .value("Period", key(index)), y: .value("Scrobbles", bar.value))
                    .foregroundStyle(selection == Selection(index: index, previous: false) ? style.selected : style.color)
                    .position(by: .value("Series", "current"))
                if let previous = bar.previous {
                    BarMark(x: .value("Period", key(index)), y: .value("Scrobbles", previous))
                        .foregroundStyle(selection == Selection(index: index, previous: true) ? style.previousSelected : style.previous)
                        .position(by: .value("Series", "previous"))
                }
            }
        }
        .chartLegend(.hidden)
        .chartYAxis {
            if style.gridLines {
                AxisMarks(values: .automatic(desiredCount: 3)) { AxisGridLine().foregroundStyle(.white.opacity(0.15)) }
            }
        }
        .chartXAxis {
            // A list of values alone doesn't thin out a category axis, so unlabeled bars get no label.
            AxisMarks(values: bars.indices.map(key)) { value in
                if axisLabels?.contains(value.as(String.self) ?? "") ?? true {
                    AxisValueLabel().foregroundStyle(style.label).font(.system(size: 12, weight: .medium))
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                let plot = proxy.plotFrame.map { geometry[$0] } ?? .zero
                Rectangle()
                    .fill(.clear)
                    .contentShape(.rect)
                    .onTapGesture { location in select(location, proxy, plot) }
                if let selection, let point = point(selection, proxy, plot) {
                    TooltipAnchor(point: point, width: geometry.size.width) { tooltip(selection) }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func tooltip(_ selection: Selection) -> some View {
        let bar = bars[selection.index]
        let link = selection.previous ? bar.previousLibraryURL : bar.libraryURL
        let title = selection.previous ? bar.previousTitle : bar.title
        let value = selection.previous ? bar.previousValueText : bar.valueText
        if opensLinks, link != nil {
            ReportLinkButton(url: link) { ChartTooltip(title: title, value: value, opensPage: true) }
                .buttonStyle(.plain)
        } else {
            ChartTooltip(title: title, value: value)
        }
    }

    private func select(_ location: CGPoint, _ proxy: ChartProxy, _ plot: CGRect) {
        let x = location.x - plot.minX
        guard let label: String = proxy.value(atX: x),
              let index = bars.indices.first(where: { key($0) == label }),
              let center = proxy.position(forX: label)
        else {
            selection = nil
            return
        }
        let new = Selection(index: index, previous: bars[index].previous != nil && x > center)
        selection = selection == new ? nil : new
    }

    /// The top center of the selected bar.
    private func point(_ selection: Selection, _ proxy: ChartProxy, _ plot: CGRect) -> CGPoint? {
        let bar = bars[selection.index]
        guard let center = proxy.position(forX: key(selection.index)),
              let top = proxy.position(forY: (selection.previous ? bar.previous : bar.value) ?? 0)
        else { return nil }
        let band = plot.width / CGFloat(max(bars.count, 1))
        let offset = bar.previous == nil ? 0 : band * (selection.previous ? 0.22 : -0.22)
        return CGPoint(x: plot.minX + center + offset, y: plot.minY + top)
    }
}

/// The small per-day (or per-month) chart on each top items card.
struct MiniBars: View {
    let values: [Int]

    var body: some View {
        let peak = CGFloat(max(values.max() ?? 0, 1))
        let dense = values.count > 12
        HStack(alignment: .bottom, spacing: dense ? 1.5 : 3) {
            ForEach(values.indices, id: \.self) { index in
                Rectangle().frame(width: dense ? 3 : 6, height: max(1, 44 * CGFloat(values[index]) / peak))
            }
        }
        .frame(height: 44, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

// MARK: Listening clock

/// Last.fm's 24-hour clock, where each wedge's length is that hour's share of the busiest hour.
struct ListeningClock: View {
    let hours: [Int]

    @State private var selection: Int?

    private let size: CGFloat = 240
    private let inner: CGFloat = 46

    var body: some View {
        Canvas { context, canvasSize in
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            for hour in 0..<24 {
                let start = angle(hour)
                let end = angle(hour + 1)
                context.fill(wedge(center, 120, start, end), with: .color(ReportColor.gluon))
                guard hours[hour] > 0 else { continue }
                let radius = self.radius(hour)
                let shading: GraphicsContext.Shading = hour == selection
                    ? .color(.white)
                    : .linearGradient(
                        Gradient(colors: [ReportColor.clockStart, ReportColor.clockEnd]),
                        startPoint: CGPoint(x: center.x, y: center.y - radius),
                        endPoint: CGPoint(x: center.x, y: center.y + radius)
                    )
                context.fill(wedge(center, radius, start, end), with: shading)
            }
            var spokes = Path()
            for hour in 0..<24 {
                let radians = angle(hour).radians
                spokes.move(to: center)
                spokes.addLine(to: CGPoint(x: center.x + 130 * cos(radians), y: center.y + 130 * sin(radians)))
            }
            context.stroke(spokes, with: .color(.black), lineWidth: 2)
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - inner, y: center.y - inner, width: inner * 2, height: inner * 2)),
                with: .color(.black)
            )
            for (index, label) in ["00", "06", "12", "18"].enumerated() {
                let radians = Angle.degrees(Double(index) * 90 - 90).radians
                context.draw(
                    Text(label).font(.system(size: 12)).foregroundStyle(ReportColor.jacaranda),
                    at: CGPoint(x: center.x + 28 * cos(radians), y: center.y + 28 * sin(radians))
                )
            }
        }
        .frame(width: size, height: size)
        .contentShape(.rect)
        .onTapGesture { location in select(location) }
        .overlay {
            if let selection {
                let middle = Angle.degrees(Double(selection) * 15 + 7.5 - 90).radians
                let distance = max(radius(selection), inner + 20)
                let point = CGPoint(x: size / 2 + distance * cos(middle), y: size / 2 + distance * sin(middle))
                TooltipAnchor(point: point, width: size) {
                    ChartTooltip(title: Self.hourName(selection), value: formatScrobbles(hours[selection]))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement()
        .accessibilityLabel("Scrobbles by hour of the day")
        .accessibilityValue(hours.indices.map { "\(Self.hourName($0)): \(hours[$0])" }.joined(separator: ", "))
    }

    static func hourName(_ hour: Int) -> String {
        let date = Calendar.autoupdatingCurrent.date(bySettingHour: hour, minute: 0, second: 0, of: .now)!
        return date.formatted(date: .omitted, time: .shortened)
    }

    private func angle(_ hour: Int) -> Angle { .degrees(Double(hour) * 15 - 90) }

    private func radius(_ hour: Int) -> Double {
        let peak = Double(max(hours.max() ?? 0, 1))
        return inner + 74 * Double(hours[hour]) / peak
    }

    private func select(_ location: CGPoint) {
        let dx = location.x - size / 2
        let dy = location.y - size / 2
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance > inner, distance < 130 else {
            selection = nil
            return
        }
        var degrees = atan2(dy, dx) * 180 / .pi + 90
        if degrees < 0 { degrees += 360 }
        let hour = min(23, Int(degrees / 15))
        selection = selection == hour ? nil : hour
    }

    private func wedge(_ center: CGPoint, _ radius: Double, _ start: Angle, _ end: Angle) -> Path {
        var path = Path()
        path.move(to: center)
        path.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
        path.closeSubpath()
        return path
    }
}

// MARK: Top tags

/// A streamgraph of tags over the period, centered like Last.fm's. Tapping a band highlights it.
struct TopTagsChart: View {
    let tags: ReportContent.Tags
    /// Shows every fifth label, for monthly reports.
    var sparseLabels = false

    private static let colors: [Color] = [
        ReportColor.lavender, ReportColor.sweetGarden, ReportColor.skyDancer, Color(hex: 0x5911AC),
        Color(hex: 0x165159), Color(hex: 0x223689), Color(hex: 0x8A4BD2), Color(hex: 0x3B8C78), Color(hex: 0x2F5FA0),
    ]

    private struct Band {
        var tag: Int
        var bucket: Int
        var low: Double
        var high: Double
    }

    @State private var selection: Int?
    @State private var tapLocation: CGPoint = .zero

    private var labels: [String] { tags.labels }

    var body: some View {
        let bands = stack()
        Chart {
            ForEach(bands.indices, id: \.self) { index in
                let band = bands[index]
                AreaMark(
                    x: .value("Date", labels[band.bucket]),
                    yStart: .value("Start", band.low),
                    yEnd: .value("End", band.high),
                    series: .value("Tag", tags.series[band.tag].name)
                )
                .foregroundStyle(Self.colors[band.tag % Self.colors.count])
                .opacity(selection == nil || selection == band.tag ? 1 : 0.25)
            }
        }
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: labels) { value in
                if !sparseLabels || (labels.firstIndex(of: value.as(String.self) ?? "") ?? 0) % 5 == 0 {
                    AxisValueLabel().foregroundStyle(ReportColor.jacaranda)
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                let plot = proxy.plotFrame.map { geometry[$0] } ?? .zero
                ForEach(placedLabels(proxy, bands), id: \.name) { label in
                    Text(label.name)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .fixedSize()
                        .opacity(selection == nil || selection == label.tag ? 1 : 0.3)
                        .position(x: plot.minX + label.point.x, y: plot.minY + label.point.y)
                        .allowsHitTesting(false)
                }
                Rectangle()
                    .fill(.clear)
                    .contentShape(.rect)
                    .onTapGesture { location in select(location, proxy, plot, bands) }
                if let selection {
                    TooltipAnchor(point: tapLocation, width: geometry.size.width) {
                        ChartTooltip(title: nil, value: tags.series[selection].name)
                    }
                }
            }
        }
        .frame(height: 240)
    }

    /// Stacks the tags around a center line, with the top tag on top.
    private func stack() -> [Band] {
        var bands: [Band] = []
        for bucket in labels.indices {
            var high = tags.series.reduce(0) { $0 + value($1, bucket) } / 2
            for (index, tag) in tags.series.enumerated() {
                bands.append(Band(tag: index, bucket: bucket, low: high - value(tag, bucket), high: high))
                high -= value(tag, bucket)
            }
        }
        return bands
    }

    private func value(_ tag: TagSeries, _ bucket: Int) -> Double {
        bucket < tag.values.count ? tag.values[bucket] : 0
    }

    private func select(_ location: CGPoint, _ proxy: ChartProxy, _ plot: CGRect, _ bands: [Band]) {
        let point = CGPoint(x: location.x - plot.minX, y: location.y - plot.minY)
        guard let label: String = proxy.value(atX: point.x),
              let bucket = labels.firstIndex(of: label),
              let y: Double = proxy.value(atY: point.y),
              let band = bands.first(where: { $0.bucket == bucket && $0.low <= y && y <= $0.high })
        else {
            selection = nil
            return
        }
        tapLocation = location
        selection = selection == band.tag ? nil : band.tag
    }

    /// Labels each tag inside its band where the band is thickest, skipping labels that would
    /// overlap a higher-ranked tag's label.
    private func placedLabels(_ proxy: ChartProxy, _ bands: [Band]) -> [(name: String, tag: Int, point: CGPoint)] {
        var placed: [(name: String, tag: Int, point: CGPoint, frame: CGRect)] = []
        for (index, tag) in tags.series.enumerated() {
            let own = bands.filter { $0.tag == index }
            let inner = own.count > 2 ? Array(own.dropFirst().dropLast()) : own
            guard let band = inner.max(by: { $0.high - $0.low < $1.high - $1.low }),
                  let x = proxy.position(forX: labels[band.bucket]),
                  let y = proxy.position(forY: (band.low + band.high) / 2)
            else { continue }
            let size = CGSize(width: CGFloat(tag.name.count) * 6.5 + 6, height: 15)
            let frame = CGRect(x: x - size.width / 2, y: y - size.height / 2, width: size.width, height: size.height)
            if !placed.contains(where: { $0.frame.intersects(frame) }) {
                placed.append((tag.name, index, CGPoint(x: x, y: y), frame))
            }
        }
        return placed.map { ($0.name, $0.tag, $0.point) }
    }
}

// MARK: Music ratio

/// Concentric rings for tracks, albums, and artists, scaled so tracks fill most of a circle.
struct MusicRatioRings: View {
    let ratio: ReportContent.Ratio

    var body: some View {
        let scale = Double(max(ratio.tracks, 1)) * 1.25
        ZStack {
            ring(Double(ratio.tracks) / scale, radius: 104, width: 24, color: ReportColor.skyDancer, symbol: "music.note")
            ring(Double(ratio.albums) / scale, radius: 78, width: 21, color: ReportColor.sweetGarden, symbol: "record.circle")
            ring(Double(ratio.artists) / scale, radius: 53, width: 24, color: ReportColor.lavender, symbol: "star")
        }
        .frame(width: 240, height: 240)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    private func ring(_ fraction: Double, radius: CGFloat, width: CGFloat, color: Color, symbol: String) -> some View {
        ZStack {
            Circle().stroke(ReportColor.gluon, lineWidth: width)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.black)
                .offset(y: -radius)
        }
        .frame(width: radius * 2, height: radius * 2)
    }
}

// MARK: Music by decade

/// Striped bars for each decade, scaled so the top decade fills most of its track.
struct DecadeChart: View {
    let decades: [ReportContent.Decade]
    let select: (ReportContent.Item) -> Void

    var body: some View {
        let peak = Double(max(decades.map(\.scrobbles).max() ?? 0, 1)) * 1.2
        VStack(spacing: 8) {
            ForEach(decades, id: \.self) { decade in
                Button {
                    if let item = decade.item, decade.scrobbles > 0 { select(item) }
                } label: {
                    HStack(spacing: 12) {
                        Text(decade.name ?? "")
                            .font(.system(size: 13))
                            .foregroundStyle(ReportColor.romanBath)
                            .frame(width: 60, alignment: .trailing)
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                ReportColor.gluon
                                Stripes(color: .clear, stripe: decade.isTop ? Color(hex: 0x8AF5CF) : Color(hex: 0x2F6E5E), angle: .vertical)
                                    .frame(width: geometry.size.width * Double(decade.scrobbles) / peak)
                            }
                        }
                        .frame(height: 24)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(decade.name ?? ""): \(formatScrobbles(decade.scrobbles))")
            }
        }
    }
}

// MARK: Listening fingerprint

/// A radar chart of the user's listening habits against the global average.
struct FingerprintChart: View {
    let categories: [ReportContent.Fingerprint]

    @State private var selection: Int?

    private let radius: CGFloat = 100

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                legend("You", ReportColor.lavender)
                legend("Global average", ReportColor.storm)
            }
            .font(.system(size: 13, weight: .medium))

            ZStack {
                Canvas { context, size in
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let dashed = StrokeStyle(lineWidth: 1, dash: [3, 3])
                    for scale in [0.5, 1.0] {
                        let r = radius * scale
                        context.stroke(
                            Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                            with: .color(ReportColor.storm.opacity(0.7)), style: dashed
                        )
                    }
                    var spokes = Path()
                    for index in categories.indices {
                        spokes.move(to: center)
                        spokes.addLine(to: point(index, 100, center))
                    }
                    context.stroke(spokes, with: .color(ReportColor.storm.opacity(0.7)), style: dashed)
                    draw(context, center, values: categories.map(\.global), color: ReportColor.storm)
                    draw(context, center, values: categories.map(\.user), color: ReportColor.lavender)
                }
                ForEach(categories.indices, id: \.self) { index in
                    let center = CGPoint(x: 150, y: 130)
                    Text(categories[index].category ?? "")
                        .font(.system(size: 11))
                        .foregroundStyle(selection == index ? .white : ReportColor.jacaranda)
                        .multilineTextAlignment(.center)
                        .frame(width: 80)
                        .position(point(index, 128, center))
                }
            }
            .frame(width: 300, height: 260)
            .contentShape(.rect)
            .onTapGesture { location in select(location) }
            .frame(maxWidth: .infinity)

            if let selection {
                VStack(alignment: .leading, spacing: 4) {
                    Text(categories[selection].valueText ?? "").font(.system(size: 15, weight: .bold))
                    Text(categories[selection].explanation ?? "")
                        .font(.system(size: 14))
                        .foregroundStyle(ReportColor.jacaranda)
                    Text("Global average: \(categories[selection].global)%")
                        .font(.system(size: 13))
                        .foregroundStyle(ReportColor.romanBath)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ReportColor.gluon)
            }
        }
    }

    private func legend(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 12, height: 12)
            Text(name)
        }
    }

    private func point(_ index: Int, _ value: Int, _ center: CGPoint) -> CGPoint {
        point(index, CGFloat(value) / 100 * radius, center)
    }

    private func point(_ index: Int, _ distance: CGFloat, _ center: CGPoint) -> CGPoint {
        let radians = (Double(index) / Double(max(categories.count, 1)) * 360 - 90) * .pi / 180
        return CGPoint(x: center.x + distance * cos(radians), y: center.y + distance * sin(radians))
    }

    private func draw(_ context: GraphicsContext, _ center: CGPoint, values: [Int], color: Color) {
        var shape = Path()
        for (index, value) in values.enumerated() {
            let p = point(index, value, center)
            index == 0 ? shape.move(to: p) : shape.addLine(to: p)
        }
        shape.closeSubpath()
        context.fill(shape, with: .color(color.opacity(0.2)))
        context.stroke(shape, with: .color(color), lineWidth: 1)
        for (index, value) in values.enumerated() {
            let p = point(index, value, center)
            let r: CGFloat = selection == index ? 5 : 3.5
            context.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(color))
        }
    }

    /// Selects the category whose spoke is nearest the tap.
    private func select(_ location: CGPoint) {
        let center = CGPoint(x: 150, y: 130)
        var degrees = atan2(location.y - center.y, location.x - center.x) * 180 / .pi + 90
        if degrees < 0 { degrees += 360 }
        let step = 360 / Double(max(categories.count, 1))
        let index = Int((degrees / step).rounded()) % max(categories.count, 1)
        selection = selection == index ? nil : index
    }
}
