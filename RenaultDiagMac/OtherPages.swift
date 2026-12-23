import Charts
import DiagCore
import SwiftUI

struct VehiclePage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                if let vin = model.vin { LabeledContent("VIN") { Text(vin).monospaced().textSelection(.enabled) } }
                if let voltage = model.voltage { LabeledContent("Tension batterie", value: voltage) }
                if let status = model.status {
                    LabeledContent("Voyant moteur", value: status.milOn ? "Allumé" : "Éteint")
                    LabeledContent("Défauts moteur OBD", value: "\(status.storedCount)")
                    if let fuel = status.fuelName { LabeledContent("Carburant", value: fuel) }
                }
                Button(model.isLoadingVehicle ? "Lecture en cours…" : model.status == nil ? "Lire les informations" : "Actualiser") { model.loadVehicle() }
                    .disabled(model.isBusy)
            }
            if let status = model.status, !status.monitors.isEmpty {
                Section {
                    ForEach(status.monitors) { monitor in
                        LabeledContent(monitor.name) {
                            Label(monitor.complete ? "Prêt" : "Pas prêt", systemImage: monitor.complete ? "checkmark.circle.fill" : "clock")
                                .foregroundStyle(monitor.complete ? .green : .orange)
                        }
                    }
                } header: {
                    Text("Tests antipollution")
                } footer: {
                    Text("Un effacement remet ces tests à zéro : il faut ensuite rouler pour qu'ils se refassent.")
                }
            }
            if let frame = model.freezeFrame {
                Section("Conditions au moment de la panne") {
                    if let cause = frame.cause { LabeledContent("Défaut à l'origine", value: cause) }
                    ForEach(frame.values, id: \.name) { LabeledContent($0.name, value: $0.value) }
                }
            }
            if !model.pendingDTCs.isEmpty {
                Section("Défauts en attente de confirmation") { ForEach(model.pendingDTCs) { DTCRow(dtc: $0) } }
            }
            if !model.permanentDTCs.isEmpty {
                Section("Défauts permanents, effacés par la voiture elle-même après réparation") {
                    ForEach(model.permanentDTCs) { DTCRow(dtc: $0) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct PowerPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let best = model.powerPoints.max { $0.horsepower < $1.horsepower }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(model.isPowerRunning ? "En direct" : "Puissance max").foregroundStyle(.secondary)
                            HStack(alignment: .firstTextBaseline) {
                                Text((model.isPowerRunning ? model.currentHP : best?.horsepower).map { String(format: "%.0f", $0) } ?? "–")
                                    .font(.system(size: 64, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                Text("ch").font(.title2).foregroundStyle(.secondary)
                            }
                            Text(best.map { String(format: "Max %.0f ch à %.0f tr/min", $0.horsepower, $0.rpm) } ?? " ").foregroundStyle(.secondary)
                            if model.isPowerRunning {
                                Button("Arrêter", systemImage: "stop.fill") { model.stopPowerRun() }.buttonStyle(.borderedProminent)
                            } else {
                                Button("Démarrer l'enregistrement", systemImage: "record.circle") { model.startPowerRun() }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(model.isBusy)
                            }
                        }
                    }
                    .frame(width: 300)
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            LabeledContent("Méthode", value: model.availablePowerMethod.title)
                            if model.availablePowerMethod == .acceleration {
                                Stepper("Poids avec passagers : \(Int(model.vehicleMassKg)) kg", value: $model.vehicleMassKg, in: 1000...3000, step: 25)
                                    .disabled(model.isPowerRunning)
                            }
                            Text(model.availablePowerMethod == .torque
                                 ? "Calculé avec le couple annoncé par le calculateur moteur. Ce n'est pas un passage au banc."
                                 : "Estimé à la roue à partir de l'accélération : plus bas que la puissance moteur, à cause des pertes de transmission.")
                            Text("Uniquement là où c'est autorisé et sans danger, avec un passager qui s'occupe de l'ordinateur. Le conducteur ne regarde pas l'écran.")
                        }
                        .foregroundStyle(.secondary)
                    }
                }
                Card {
                    if model.powerPoints.isEmpty {
                        ContentUnavailableView("Pas encore d'essai", systemImage: "bolt").frame(maxWidth: .infinity).frame(height: 300)
                    } else {
                        Chart(model.powerPoints) {
                            PointMark(x: .value("Régime", $0.rpm), y: .value("Puissance", $0.horsepower)).symbolSize(36)
                        }
                        .foregroundStyle(Color.accentColor)
                        .chartXScale(domain: .automatic(includesZero: false))
                        .chartXAxisLabel("Régime (tr/min)", alignment: .center)
                        .chartYAxisLabel("Puissance (ch)")
                        .frame(height: 320)
                    }
                }
                if !model.powerRuns.isEmpty {
                    Text("Essais précédents").font(.headline)
                    Card {
                        Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 8) {
                            ForEach(model.powerRuns) { run in
                                GridRow {
                                    Text(run.date.formatted(date: .abbreviated, time: .shortened))
                                    Text(String(format: "%.0f ch", run.maxHP)).fontWeight(.semibold).monospacedDigit()
                                    Text(String(format: "%.0f tr/min", run.rpmAtMax)).monospacedDigit()
                                    Text(run.method.title).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .onDisappear { model.stopPowerRun() }
    }
}

struct DiscoveryPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                if let progress = model.explorerProgress {
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))) {
                        Text("\(progress.done) sur \(progress.total), \(model.explorerValues.count) trouvée(s)")
                    }
                    Button("Arrêter") { model.stopExplorer() }
                } else if model.isWatching {
                    Label("\(model.explorerRounds) relevés enregistrés", systemImage: "waveform.path.ecg")
                    Button("Arrêter") { model.stopExplorer() }
                } else {
                    HStack {
                        Button("1. Lancer la recherche") { model.startExplorerSearch() }
                        Button("2. Surveiller les valeurs") { model.startExplorerWatch() }.disabled(model.explorerValues.isEmpty)
                        Button("3. Exporter") { SavePanel.save(model.explorerFile()) }.disabled(model.explorerValues.isEmpty)
                    }
                    .disabled(model.isBusy)
                }
                Text("Cherche des mesures que l'OBD standard ne donne pas, comme la pression du FAP. Lecture seule. Voiture à l'arrêt : lance la recherche moteur coupé, puis démarre, touche Surveiller et accélère un peu.")
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            Divider()
            Table(model.explorerValues.sorted { $0.changingBytes > $1.changingBytes }) {
                TableColumn("Demande") { Text($0.id).monospaced() }.width(min: 70, ideal: 90, max: 120)
                TableColumn("Bouge") { value in
                    if value.changingBytes > 0 { Label("\(value.changingBytes) octet(s)", systemImage: "waveform.path").foregroundStyle(.green) }
                }
                .width(min: 80, ideal: 100, max: 130)
                TableColumn("Dernière réponse") { Text(hexString($0.latest)).monospaced().textSelection(.enabled) }
                TableColumn("Minimum") { Text(hexString($0.low)).monospaced().foregroundStyle(.secondary) }
                TableColumn("Maximum") { Text(hexString($0.high)).monospaced().foregroundStyle(.secondary) }
            }
        }
    }
}

struct ConsolePage: View {
    @Environment(AppModel.self) private var model
    @State private var input = ""

    var body: some View {
        VStack(spacing: 0) {
            Table(model.console.reversed()) {
                TableColumn("Envoyé") { Text($0.sent).monospaced() }.width(min: 100, ideal: 150, max: 220)
                TableColumn("Reçu") { Text($0.received).monospaced().textSelection(.enabled).help($0.received) }
            }
            Divider()
            HStack {
                TextField("Commande (ATI, 0100…)", text: $input)
                    .font(.body.monospaced())
                    .onSubmit(send)
                Button("Envoyer", action: send)
                    .disabled(!model.isConnected || model.isBusy || input.isEmpty)
                Button("Exporter le journal") { SavePanel.save(model.consoleFile()) }
                    .disabled(model.console.isEmpty)
            }
            .padding(12)
        }
    }

    private func send() {
        guard model.isConnected, !model.isBusy else { return }
        model.sendRaw(input)
        input = ""
    }
}
