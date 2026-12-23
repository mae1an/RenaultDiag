import Charts
import DiagCore
import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @State private var window: TimeInterval = 60
    @State private var hover: Date?
    @State private var frozenAt: Date?
    @State private var isTableShown = true

    @AppStorage("gauges") private var gaugeIDs = "12,13,208,4,5,66"
    @AppStorage("chartSize") private var chartSize = ChartSize.medium

    var body: some View {
        HSplitView {
            charts.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            if isTableShown {
                MeasureTable().frame(minWidth: 400, idealWidth: 480, maxWidth: 640)
            }
        }
        .toolbar {
            ToolbarItem {
                Button("Tableau des mesures", systemImage: "sidebar.trailing") { isTableShown.toggle() }
            }
        }
    }

    private var charts: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if model.isBusy {
                    Label("Diagnostic en cours, mesures en pause.", systemImage: "pause.circle").foregroundStyle(.secondary)
                }
                AlertStrip()
                HStack(spacing: 12) {
                    ForEach(Array(gauges.enumerated()), id: \.offset) { index, pid in
                        GaugeTile(pid: pid)
                            .contextMenu { gaugeMenu(index) }
                            .help("Clic droit pour changer de mesure")
                    }
                }
                controls
                if charted.isEmpty {
                    ContentUnavailableView("Aucune courbe choisie", systemImage: "chart.xyaxis.line", description: Text("Coche des mesures dans le tableau de droite."))
                        .frame(height: 260)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: chartSize.width), spacing: 12, alignment: .top)], spacing: 12) {
                    ForEach(charted) { pid in
                        MeasureChart(pid: pid, height: chartSize.height, window: window, end: frozenAt ?? latest, hover: $hover)
                    }
                }
            }
            .padding(20)
        }
    }

    /// One time axis for all charts, although measures are read one after the other.
    private var latest: Date? { charted.compactMap { model.history[$0.id]?.last?.time }.max() }

    private var charted: [PID] {
        model.selectedPIDs.compactMap(PIDCatalog.pid).filter { model.supportedPIDs.contains($0.request) }
    }

    private var gauges: [PID] {
        gaugeIDs.split(separator: ",").compactMap { UInt8($0) }.compactMap(PIDCatalog.pid).filter { model.supportedPIDs.contains($0.request) }
    }

    @ViewBuilder
    private func gaugeMenu(_ index: Int) -> some View {
        ForEach(model.supportedMeasures.filter { !gauges.contains($0) }) { pid in
            Button(pid.name) {
                var ids = gauges.map(\.id)
                ids[index] = pid.id
                gaugeIDs = ids.map(String.init).joined(separator: ",")
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Picker("Période", selection: $window) {
                Text("30 s").tag(TimeInterval(30))
                Text("1 min").tag(TimeInterval(60))
                Text("3 min").tag(TimeInterval(180))
                Text("10 min").tag(TimeInterval(600))
            }
            .pickerStyle(.segmented)
            .fixedSize()
            Button(frozenAt == nil ? "Figer" : "Reprendre", systemImage: frozenAt == nil ? "pause.fill" : "play.fill") {
                frozenAt = frozenAt == nil ? Date() : nil
            }
            Picker("Courbes", selection: $chartSize) {
                ForEach(ChartSize.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .fixedSize()
            Spacer()
            Text(String(format: "%.0f lectures par seconde", model.requestsPerSecond))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }
}

enum ChartSize: String, CaseIterable {
    case small = "Petites", medium = "Moyennes", large = "Grandes"

    var width: CGFloat { [.small: 235, .medium: 330, .large: 560][self]! }
    var height: CGFloat { [.small: 90, .medium: 150, .large: 250][self]! }
}

/// Values worth a look right now. The limits are general ones, not the maker's.
private struct AlertStrip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let alerts = alerts
        if !model.values.isEmpty {
            HStack(spacing: 18) {
                if alerts.isEmpty {
                    Label("Rien d'anormal sur les températures et la tension", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                ForEach(alerts, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            }
            .font(.callout.weight(.medium))
        }
    }

    private var alerts: [String] {
        var result: [String] = []
        func value(_ id: UInt8) -> Double? { model.values[id] }
        let isRunning = (value(0x0C) ?? 0) > 500
        if let coolant = value(0x05), coolant >= 108 { result.append("Liquide très chaud : \(formatted(coolant)) °C") }
        if let oil = value(0x5C), oil >= 135 { result.append("Huile très chaude : \(formatted(oil)) °C") }
        if let voltage = value(0x42) {
            if isRunning && voltage < 12.4 { result.append("Alternateur à surveiller : \(formatted(voltage)) V") }
            if !isRunning && voltage < 11.8 { result.append("Batterie faible : \(formatted(voltage)) V") }
            if voltage > 15.2 { result.append("Tension trop haute : \(formatted(voltage)) V") }
        }
        if isRunning {
            for pid in model.supportedMeasures {
                if let label = model.stuckLabel(for: pid) { result.append("\(pid.name) : \(label.lowercased())") }
            }
        }
        return result
    }
}

private struct GaugeTile: View {
    @Environment(AppModel.self) private var model
    let pid: PID

    var body: some View {
        let value = model.values[pid.id]
        let range = pid.range
        let fraction = value.map { min(max(($0 - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1) } ?? 0
        Card {
            VStack(spacing: 4) {
                ZStack {
                    arc(1).stroke(Color.primary.opacity(0.1), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    arc(fraction).stroke(Color.accentColor, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    VStack(spacing: 0) {
                        Text(value.map(formatted) ?? "–")
                            .font(.system(size: 26, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                        Text(pid.unit).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                }
                .frame(height: 96)
                Text(pid.name).font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .combine)
    }

    /// Three quarters of a circle, opening at the bottom.
    private func arc(_ fraction: Double) -> some Shape {
        Circle().trim(from: 0, to: max(0.75 * fraction, 0.0001)).rotation(.degrees(135))
    }
}

/// One measure over time. All charts share the pointer, so the same instant can be
/// read on each of them.
struct MeasureChart: View {
    @Environment(AppModel.self) private var model
    let pid: PID
    let height: CGFloat
    let window: TimeInterval
    let end: Date?
    @Binding var hover: Date?

    var body: some View {
        let samples = model.history[pid.id] ?? []
        let last = end ?? samples.last?.time ?? Date()
        let start = last.addingTimeInterval(-window)
        let visible = samples.filter { $0.time >= start && $0.time <= last }
        let pointed = hover.flatMap { nearest(to: $0, in: visible) }

        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(pid.name).font(.headline).lineLimit(1)
                    if let label = model.stuckLabel(for: pid) {
                        Label(label, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                    }
                    Spacer()
                    if let pointed {
                        Text(pointed.time.formatted(date: .omitted, time: .standard)).font(.callout).foregroundStyle(.secondary)
                    }
                    Text((pointed ?? visible.last).map { "\(formatted($0.value)) \(pid.unit)" } ?? "–")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                }
                Chart {
                    ForEach(thinned(visible)) { sample in
                        LineMark(x: .value("Temps", sample.time), y: .value(pid.name, sample.value))
                            .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                    }
                    if let pointed {
                        RuleMark(x: .value("Temps", pointed.time))
                            .foregroundStyle(Color.secondary.opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                        PointMark(x: .value("Temps", pointed.time), y: .value(pid.name, pointed.value))
                            .symbolSize(60)
                    }
                }
                .foregroundStyle(Color.accentColor)
                .chartXScale(domain: start...last)
                .chartYScale(domain: scale(of: visible))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) {
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.hour().minute().second())
                    }
                }
                .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                .chartPlotStyle { $0.clipped() }
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .onContinuousHover { phase in
                                guard case .active(let point) = phase, let frame = proxy.plotFrame else { hover = nil; return }
                                hover = proxy.value(atX: point.x - geometry[frame].minX)
                            }
                    }
                }
                .frame(height: height)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func nearest(to date: Date, in samples: [Sample]) -> Sample? {
        samples.min { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }
    }

    /// More points than pixels would only slow the drawing down. Each group keeps its
    /// lowest and highest value, so short peaks stay visible.
    private func thinned(_ samples: [Sample]) -> [Sample] {
        let limit = 300
        guard samples.count > limit else { return samples }
        let size = Int((Double(samples.count) / Double(limit / 2)).rounded(.up))
        return stride(from: 0, to: samples.count, by: size).flatMap { index -> [Sample] in
            let group = samples[index..<min(index + size, samples.count)]
            guard let low = group.min(by: { $0.value < $1.value }), let high = group.max(by: { $0.value < $1.value }) else { return [] }
            if low.id == high.id { return [low] }
            return low.time < high.time ? [low, high] : [high, low]
        }
    }

    private func scale(of samples: [Sample]) -> ClosedRange<Double> {
        guard let low = samples.map(\.value).min(), let high = samples.map(\.value).max() else { return pid.range }
        let margin = max((high - low) * 0.12, max(abs(high) * 0.02, 0.5))
        let floor = pid.range.lowerBound >= 0 && low >= 0 ? 0 : -Double.infinity
        return max(low - margin, floor)...(high + margin)
    }
}

private struct MeasureTable: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""

    var body: some View {
        VStack(spacing: 0) {
            TextField("Chercher une mesure", text: $search)
                .textFieldStyle(.roundedBorder)
                .padding(10)
            Divider()
            Table(of: PID.self) {
                TableColumn("") { pid in
                    Toggle("Afficher la courbe \(pid.name)", isOn: Binding(
                        get: { model.selectedPIDs.contains(pid.id) },
                        set: { _ in model.togglePID(pid.id) }
                    ))
                    .labelsHidden()
                }
                .width(20)
                TableColumn("Mesure") { Text($0.name).help($0.name) }.width(min: 110, ideal: 150)
                TableColumn("Valeur") { pid in
                    Text(model.values[pid.id].map { "\(formatted($0)) \(pid.unit)" } ?? "–").monospacedDigit()
                }
                .width(min: 65, ideal: 80)
                TableColumn("1 min") { Sparkline(samples: model.history[$0.id] ?? []) }.width(min: 45, ideal: 60)
                TableColumn("Min") { cell(model.extremes[$0.id]?.lowerBound) }.width(min: 34, ideal: 42)
                TableColumn("Moy.") { cell(model.average(of: $0.id)) }.width(min: 34, ideal: 42)
                TableColumn("Max") { cell(model.extremes[$0.id]?.upperBound) }.width(min: 34, ideal: 42)
            } rows: {
                ForEach(groups, id: \.group) { entry in
                    Section(entry.group.rawValue) { ForEach(entry.pids) { TableRow($0) } }
                }
            }
            Divider()
            HStack {
                Text("Min, moyenne et max depuis la connexion").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Remettre à zéro") { model.resetExtremes() }
            }
            .padding(10)
        }
    }

    private var groups: [(group: PID.Group, pids: [PID])] {
        PID.Group.allCases.compactMap { group in
            let pids = model.supportedMeasures.filter { $0.group == group && (search.isEmpty || $0.name.localizedStandardContains(search)) }
            return pids.isEmpty ? nil : (group, pids)
        }
    }

    private func cell(_ value: Double?) -> some View {
        Text(value.map(formatted) ?? "–").monospacedDigit().foregroundStyle(.secondary)
    }
}

/// Shape of the last minute, without scale: the numbers are in the columns beside it.
private struct Sparkline: View {
    let samples: [Sample]

    var body: some View {
        Canvas { context, size in
            guard let last = samples.last?.time else { return }
            let recent = samples.filter { last.timeIntervalSince($0.time) <= 60 }
            guard recent.count > 1, let low = recent.map(\.value).min(), let high = recent.map(\.value).max() else { return }
            var path = Path()
            for sample in recent {
                let x = size.width * (1 - last.timeIntervalSince(sample.time) / 60)
                let y = high > low ? size.height * (0.9 - 0.8 * (sample.value - low) / (high - low)) : size.height / 2
                if path.isEmpty { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            context.stroke(path, with: .color(.accentColor), lineWidth: 1.5)
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }
}
