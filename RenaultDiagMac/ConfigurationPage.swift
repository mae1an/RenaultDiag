import DiagCore
import SwiftUI

/// Backs up the settings of an ECU, and shows what a change made elsewhere (menu of the
/// car, BimmerCode, garage) did to them. Reads only.
struct ConfigurationPage: View {
    @Environment(AppModel.self) private var model
    @State private var ecuID = ""
    @State private var title = ""
    @State private var selection: Set<UUID> = []
    @State private var toDelete: ConfigSnapshot?

    /// The OBD memory is not an ECU of its own.
    private var ecus: [DiagECU] {
        let found = Set(model.reports.map(\.address))
        let all = (model.vehicle?.allECUs ?? []).filter { !$0.isOBDEngine }
        let answered = all.filter { found.contains($0.address) }
        return answered.isEmpty ? (model.vehicle?.mainECUs ?? []).filter { !$0.isOBDEngine } : answered
    }

    private var selectedECU: DiagECU? { ecus.first { $0.id == ecuID } }
    private var chosen: [ConfigSnapshot] { model.vehicleSnapshots.filter { selection.contains($0.id) }.sorted { $0.date < $1.date } }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                form.padding(14)
                Divider()
                list
            }
            .frame(minWidth: 320, idealWidth: 360, maxWidth: 460)
            detail.frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { if selectedECU == nil { ecuID = defaultECU } }
        .onChange(of: ecus.map(\.id)) { _, _ in if selectedECU == nil { ecuID = defaultECU } }
        .confirmationDialog("Supprimer la sauvegarde « \(toDelete.map(name) ?? "") » ?", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } })) {
            Button("Supprimer", role: .destructive) {
                if let toDelete { model.deleteSnapshot(toDelete.id) }
                toDelete = nil
            }
        }
    }

    /// Comfort settings live in the body ECU.
    private var defaultECU: String {
        ecus.first { ["26", "752", "40"].contains($0.address) }?.id ?? ecus.first?.id ?? ""
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let progress = model.configProgress {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))) {
                    Text("\(progress.done) sur \(progress.total), \(progress.found) valeur(s)")
                }
                Button("Arrêter") { model.cancelSnapshot() }
            } else {
                Picker("Calculateur", selection: $ecuID) {
                    ForEach(ecus) { Text($0.name).tag($0.id) }
                }
                TextField("Nom (par exemple : avant)", text: $title)
                HStack {
                    Button("Sauvegarder", systemImage: "square.and.arrow.down") { take(fullSearch: false) }
                        .buttonStyle(.borderedProminent)
                    if hasSnapshot { Button("Recherche complète") { take(fullSearch: true) } }
                }
                .disabled(!model.isConnected || model.isBusy || selectedECU == nil)
                Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if model.isDemo { Button("Changer un réglage (démo)") { model.changeDemoSetting() } }
            }
        }
    }

    private var hasSnapshot: Bool { model.vehicleSnapshots.contains { $0.ecuAddress == selectedECU?.address } }

    private var note: String {
        if !model.isConnected { return "Connecte la voiture pour faire une sauvegarde." }
        return hasSnapshot
            ? "Relit les valeurs déjà trouvées : quelques secondes."
            : "La première sauvegarde cherche toutes les valeurs : compte plusieurs minutes, contact mis, moteur coupé. Les suivantes sont rapides."
    }

    private func take(fullSearch: Bool) {
        guard let selectedECU else { return }
        model.takeSnapshot(of: selectedECU, title: title.isEmpty ? "Sauvegarde" : title, fullSearch: fullSearch)
        title = ""
    }

    private var list: some View {
        List(selection: $selection) {
            ForEach(model.vehicleSnapshots) { snapshot in
                VStack(alignment: .leading, spacing: 2) {
                    Text(name(snapshot))
                    Text("\(snapshot.ecuName), \(snapshot.values.count) valeurs").font(.callout).foregroundStyle(.secondary)
                }
                .tag(snapshot.id)
                .contextMenu { Button("Supprimer…", role: .destructive) { toDelete = snapshot } }
            }
        }
        .overlay {
            if model.vehicleSnapshots.isEmpty { Text("Aucune sauvegarde").foregroundStyle(.secondary) }
        }
    }

    private func name(_ snapshot: ConfigSnapshot) -> String {
        "\(snapshot.title), \(snapshot.date.formatted(date: .abbreviated, time: .shortened))"
    }

    @ViewBuilder
    private var detail: some View {
        if chosen.count == 2, chosen[0].ecuAddress == chosen[1].ecuAddress {
            comparison(chosen[0], chosen[1])
        } else if chosen.count == 2 {
            ContentUnavailableView("Deux calculateurs différents", systemImage: "arrow.left.arrow.right", description: Text("Choisis deux sauvegardes du même calculateur."))
        } else if chosen.count == 1 {
            SnapshotTable(snapshot: chosen[0])
        } else {
            guide.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Trouver un réglage").font(.title2.weight(.semibold))
            Label("Sauvegarde la configuration du calculateur habitacle.", systemImage: "1.circle")
            Label("Change un seul réglage : menu de la voiture, BimmerCode ou garage.", systemImage: "2.circle")
            Label("Refais une sauvegarde, puis sélectionne les deux avec ⌘.", systemImage: "3.circle")
            Label("L'app montre la valeur qui a changé, octet par octet.", systemImage: "4.circle")
            Text("Cette page ne fait que lire : elle ne modifie rien dans la voiture.").foregroundStyle(.secondary)
        }
        .frame(maxWidth: 560, alignment: .leading)
    }

    private func comparison(_ old: ConfigSnapshot, _ new: ConfigSnapshot) -> some View {
        let changes = ConfigComparison.changes(from: old, to: new)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(changes.count) réglage(s) différent(s)").font(.title2.weight(.semibold))
                    Text("\(name(old)) → \(name(new))").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Exporter", systemImage: "square.and.arrow.down") { SavePanel.save(model.comparisonFile(from: old, to: new)) }
                    .disabled(changes.isEmpty)
            }
            .padding(16)
            Divider()
            if changes.isEmpty {
                ContentUnavailableView("Aucune différence", systemImage: "equal.circle", description: Text("Le réglage est peut-être dans un autre calculateur, ou dans une valeur que l'app n'a pas cherchée."))
            } else {
                Table(changes) {
                    TableColumn("Valeur") { Text($0.id).monospaced().fontWeight(.semibold).textSelection(.enabled) }.width(min: 70, ideal: 90, max: 110)
                    TableColumn("Avant") { Text(marked($0.before, $0.changedBytes)).textSelection(.enabled) }
                    TableColumn("Après") { Text(marked($0.after, $0.changedBytes)).textSelection(.enabled) }
                    TableColumn("Bits changés") { Text(bits($0)).monospaced().foregroundStyle(.secondary) }.width(min: 150, ideal: 200)
                    TableColumn("Nom possible") { Text(hint($0.id, new)).foregroundStyle(.secondary) }.width(min: 100, ideal: 160)
                }
            }
        }
    }

    /// Changed bytes are bold and underlined, not only coloured.
    private func marked(_ bytes: [UInt8], _ changed: [Int]) -> AttributedString {
        var result = AttributedString()
        for (index, byte) in bytes.enumerated() {
            var part = AttributedString(String(format: "%02X", byte))
            part.font = .body.monospaced()
            if changed.contains(index) {
                part.font = .body.monospaced().bold()
                part.underlineStyle = .single
                part.foregroundColor = .orange
            }
            result += part + AttributedString(" ")
        }
        return result
    }

    private func bits(_ change: ConfigChange) -> String {
        guard change.before.count == change.after.count else { return "longueur différente" }
        return change.changedBytes.prefix(3).map { index in
            "\(index): \(binary(change.before[index])) → \(binary(change.after[index]))"
        }.joined(separator: "  ")
    }

    private func binary(_ byte: UInt8) -> String {
        let text = String(byte, radix: 2)
        return String(repeating: "0", count: 8 - text.count) + text
    }

    private func hint(_ id: String, _ snapshot: ConfigSnapshot) -> String {
        snapshot.ecuAddress == "752" ? PeugeotNetwork.zoneHints[id] ?? "–" : "–"
    }
}

private struct SnapshotTable: View {
    let snapshot: ConfigSnapshot
    @State private var search = ""

    private struct Row: Identifiable {
        let id: String
        let value: String
        let isVolatile: Bool
    }

    var body: some View {
        let rows = snapshot.values.keys.sorted()
            .map { Row(id: $0, value: snapshot.values[$0]!, isVolatile: snapshot.volatile.contains($0)) }
            .filter { search.isEmpty || $0.id.contains(search.uppercased()) || $0.value.contains(search.uppercased()) }
        VStack(spacing: 0) {
            HStack {
                Text("\(snapshot.values.count) valeurs, \(snapshot.volatile.count) qui changent seules").foregroundStyle(.secondary)
                Spacer()
                TextField("Filtrer", text: $search).frame(width: 180)
            }
            .padding(12)
            Divider()
            Table(rows) {
                TableColumn("Valeur") { Text($0.id).monospaced().fontWeight(.semibold) }.width(min: 70, ideal: 90, max: 110)
                TableColumn("Contenu") { Text($0.value).monospaced().textSelection(.enabled) }
                TableColumn("Type") { Text($0.isVolatile ? "Change seule" : "Fixe").foregroundStyle(.secondary) }.width(min: 80, ideal: 100, max: 120)
            }
        }
    }
}
