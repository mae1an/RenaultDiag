import Charts
import DiagCore
import SwiftUI

/// One measure against another: boost against engine speed shows a turbo that does
/// not build up, where two separate curves would not.
struct CompareView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("compareX") private var xID = 0x0C
    @AppStorage("compareY") private var yID = 0x0B
    @State private var hover: CGPoint?

    private struct Pair: Identifiable {
        let id: UUID
        let time: Date
        let x: Double
        let y: Double
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                picker("Horizontal", selection: $xID)
                picker("Vertical", selection: $yID)
                Spacer()
            }
            if let x = measure(xID), let y = measure(yID) {
                chart(x, y)
                Text("Les 10 dernières minutes. Le gros point est la valeur actuelle.").font(.callout).foregroundStyle(.secondary)
            } else {
                ContentUnavailableView("Mesure non fournie", systemImage: "chart.dots.scatter", description: Text("Choisis deux mesures que cette voiture donne."))
            }
        }
        .padding(20)
    }

    private func measure(_ id: Int) -> PID? {
        model.supportedMeasures.first { Int($0.id) == id }
    }

    private func picker(_ title: String, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            ForEach(model.supportedMeasures) { Text($0.name).tag(Int($0.id)) }
        }
        .frame(maxWidth: 320)
    }

    private func chart(_ x: PID, _ y: PID) -> some View {
        let pairs = pairs(x, y)
        return Card {
            Chart {
                ForEach(pairs) { pair in
                    PointMark(x: .value(x.name, pair.x), y: .value(y.name, pair.y))
                        .symbolSize(30)
                        .opacity(0.35)
                }
                if let current = pairs.last {
                    PointMark(x: .value(x.name, current.x), y: .value(y.name, current.y)).symbolSize(190)
                }
            }
            .foregroundStyle(Color.accentColor)
            .chartXScale(domain: .automatic(includesZero: false))
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxisLabel(axisTitle(x), alignment: .center)
            .chartYAxisLabel(axisTitle(y))
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            if case .active(let point) = phase { hover = point } else { hover = nil }
                        }
                    if let hover, let frame = proxy.plotFrame, let pair = closest(to: hover, pairs, proxy, geometry[frame].origin) {
                        VStack(alignment: .leading) {
                            Text("\(x.name) : \(formatted(pair.x)) \(x.unit)")
                            Text("\(y.name) : \(formatted(pair.y)) \(y.unit)")
                            Text(pair.time.formatted(date: .omitted, time: .standard)).foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        .padding(8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                        .fixedSize()
                        .position(x: min(max(hover.x + 110, 110), geometry.size.width - 110), y: max(hover.y - 45, 40))
                        .allowsHitTesting(false)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func axisTitle(_ pid: PID) -> String {
        pid.unit.isEmpty ? pid.name : "\(pid.name) (\(pid.unit))"
    }

    /// Measures are read one after the other: each Y goes with the X read just before it.
    private func pairs(_ x: PID, _ y: PID) -> [Pair] {
        let xs = model.history[x.id] ?? []
        var result: [Pair] = []
        var index = 0
        for sample in model.history[y.id] ?? [] {
            while index + 1 < xs.count, xs[index + 1].time <= sample.time { index += 1 }
            guard index < xs.count, abs(sample.time.timeIntervalSince(xs[index].time)) < 2 else { continue }
            result.append(Pair(id: sample.id, time: sample.time, x: xs[index].value, y: sample.value))
        }
        let step = max(result.count / 600, 1)
        return result.enumerated().filter { $0.offset % step == 0 || $0.offset == result.count - 1 }.map(\.element)
    }

    private func closest(to point: CGPoint, _ pairs: [Pair], _ proxy: ChartProxy, _ origin: CGPoint) -> Pair? {
        var best: (pair: Pair, distance: CGFloat)?
        for pair in pairs {
            guard let px = proxy.position(forX: pair.x), let py = proxy.position(forY: pair.y) else { continue }
            let distance = hypot(px + origin.x - point.x, py + origin.y - point.y)
            if distance < (best?.distance ?? 24) { best = (pair, distance) }
        }
        return best?.pair
    }
}
