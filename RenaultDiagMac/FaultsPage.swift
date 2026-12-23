import DiagCore
import SwiftUI

struct FaultsPage: View {
    @Environment(AppModel.self) private var model
    @State private var selection: String?
    @State private var pendingClear: [ECUReport] = []

    private var selected: ECUReport? { model.reports.first { $0.id == selection } }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                scanBar
                Divider()
                ecuList
            }
            .frame(minWidth: 290, idealWidth: 330, maxWidth: 420)
            detail.frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
        }
        .confirmationDialog(
            pendingClear.count == 1 ? "Effacer les défauts de « \(pendingClear[0].name) » ?" : "Effacer tous les défauts ?",
            isPresented: Binding(get: { !pendingClear.isEmpty }, set: { if !$0 { pendingClear = [] } }),
            titleVisibility: .visible
        ) {
            Button("Effacer \(pendingClear.reduce(0) { $0 + $1.dtcs.count }) défaut(s)", role: .destructive) {
                model.clear(pendingClear)
                pendingClear = []
            }
        } message: {
            Text(ClearWarning.engineCheck(model.adapterInfo) + ClearWarning.text(for: pendingClear.count == 1 ? pendingClear[0].role : nil))
        }
    }

    private var scanBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let progress = model.scanProgress {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))) {
                    Text("Interrogation : \(progress.name)").lineLimit(1)
                }
                Button("Arrêter") { model.cancelScan() }
            } else {
                HStack {
                    Button("Scanner tout", systemImage: "magnifyingglass") { model.scan(ecus: model.vehicle?.allECUs ?? []) }
                        .buttonStyle(.borderedProminent)
                    Button("Scan rapide", systemImage: "hare") { model.scan(ecus: model.vehicle?.mainECUs ?? []) }
                    if let kLine = model.vehicle?.kLineECUs, !kLine.isEmpty {
                        Menu("Autre") { Button("Scan K-Line (modèles anciens)") { model.scan(ecus: kLine) } }.fixedSize()
                    }
                }
                .disabled(model.isBusy)
                Text(model.vehicle?.scanNote ?? "").font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.isDemo {
                @Bindable var model = model
                Toggle("Moteur tournant (démo)", isOn: $model.demoEngineRunning)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var ecuList: some View {
        List(selection: $selection) {
            if !model.reports.isEmpty {
                Text("Tous les défauts").badge(model.totalFaults).tag(String?.none)
                Section("\(model.reports.count) calculateur(s) trouvé(s)") {
                    ForEach(model.reports) { report in
                        Label {
                            VStack(alignment: .leading) {
                                Text(report.name)
                                Text(status(of: report)).font(.callout).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: report.readError != nil ? "questionmark.circle" : report.dtcs.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(report.readError != nil ? Color.secondary : report.dtcs.isEmpty ? .green : .orange)
                        }
                        .tag(Optional(report.id))
                    }
                }
            } else if model.hasScanned {
                Label("Aucun calculateur n'a répondu. Vérifie que le contact est mis.", systemImage: "questionmark.circle")
            }
        }
    }

    private func status(of report: ECUReport) -> String {
        if let error = report.readError { return error }
        if report.dtcs.isEmpty { return model.outcomes[report.id]?.accepted == true ? "Effacé, aucun défaut" : "Aucun défaut" }
        return "\(report.dtcs.count) défaut(s)"
    }

    @ViewBuilder
    private var detail: some View {
        if model.reports.isEmpty {
            ContentUnavailableView("Pas encore de scan", systemImage: "magnifyingglass", description: Text("Mets le contact, moteur coupé, puis lance un scan."))
        } else {
            VStack(alignment: .leading, spacing: 0) {
                header.padding(16)
                Divider()
                FaultTable(rows: FaultRow.rows(from: selected.map { [$0] } ?? model.reports))
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(selected?.name ?? "Tous les défauts").font(.title2.weight(.semibold))
                Spacer()
                if model.isClearing { ProgressView().controlSize(.small) }
                Button("Exporter le rapport", systemImage: "square.and.arrow.down") { SavePanel.save(model.reportFile()) }
                Button(selected == nil ? "Tout effacer" : "Effacer ce calculateur", systemImage: "trash", role: .destructive) {
                    pendingClear = (selected.map { [$0] } ?? model.reports).filter { !$0.dtcs.isEmpty }
                }
                .disabled(model.isBusy || (selected?.dtcs.isEmpty ?? (model.totalFaults == 0)))
            }
            if let selected {
                Text([
                    "Adresse \(selected.address)",
                    selected.identification.map { "référence \($0)" },
                    selected.method.map { "lecture \($0.rawValue)" },
                ].compactMap { $0 }.joined(separator: ", "))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                if let outcome = model.outcomes[selected.id] { OutcomeLabel(outcome: outcome) }
            } else {
                ForEach(model.reports.filter { model.outcomes[$0.id] != nil }) { report in
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(report.name) :")
                        OutcomeLabel(outcome: model.outcomes[report.id]!)
                    }
                }
            }
        }
    }
}

private struct OutcomeLabel: View {
    let outcome: ClearOutcome

    var body: some View {
        let isClean = outcome.accepted && outcome.remaining.isEmpty
        Label(outcome.message, systemImage: isClean ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .foregroundStyle(isClean ? .green : .orange)
    }
}

struct FaultRow: Identifiable {
    let id: String
    let ecu: String
    let dtc: DTC

    /// The same code can appear on two ECUs, or twice on one.
    static func rows(from reports: [ECUReport]) -> [FaultRow] {
        reports.flatMap { report in
            report.dtcs.enumerated().map { FaultRow(id: "\(report.id)-\($0.offset)", ecu: report.name, dtc: $0.element) }
        }
    }
}

struct FaultTable: View {
    let rows: [FaultRow]

    var body: some View {
        if rows.isEmpty {
            ContentUnavailableView("Aucun défaut", systemImage: "checkmark.circle")
        } else {
            Table(rows) {
                TableColumn("Code") { Text($0.dtc.code).font(.body.monospaced().weight(.semibold)).textSelection(.enabled) }
                    .width(min: 70, ideal: 80, max: 100)
                TableColumn("Description") { row in
                    Text(row.dtc.description).help(row.dtc.description)
                }
                .width(min: 180, ideal: 300)
                TableColumn("Type de panne") { Text($0.dtc.failureDescription ?? "–").foregroundStyle(.secondary) }
                    .width(min: 100, ideal: 160)
                TableColumn("État") { row in
                    if let present = row.dtc.isPresent {
                        Label(present ? "Présent" : "Mémorisé", systemImage: present ? "exclamationmark.circle.fill" : "clock")
                            .foregroundStyle(present ? Color.red : .secondary)
                    } else {
                        Text("–")
                    }
                }
                .width(min: 85, ideal: 100)
                TableColumn("Calculateur") { Text($0.ecu) }.width(min: 100, ideal: 150)
                TableColumn("Code brut") { Text($0.dtc.raw).monospaced().foregroundStyle(.secondary) }.width(min: 60, ideal: 75)
            }
        }
    }
}

struct HistoryPage: View {
    @Environment(AppModel.self) private var model
    @State private var selection: UUID?

    var body: some View {
        if model.vehicleHistory.isEmpty {
            ContentUnavailableView("Pas encore d'historique", systemImage: "clock", description: Text("Les défauts sont sauvegardés ici juste avant chaque effacement fait sur ce Mac."))
        } else {
            HSplitView {
                List(model.vehicleHistory, selection: $selection) { entry in
                    VStack(alignment: .leading) {
                        Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                        Text(entry.title).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .frame(minWidth: 220, idealWidth: 260, maxWidth: 340)
                FaultTable(rows: FaultRow.rows(from: (model.vehicleHistory.first { $0.id == selection } ?? model.vehicleHistory[0]).reports))
                    .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}
