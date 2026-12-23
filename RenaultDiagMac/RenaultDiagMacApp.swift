import AppKit
import DiagCore
import SwiftUI

@main
struct RenaultDiagMacApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("RenaultDiag", id: "main") {
            MainView()
                .environment(model)
                .frame(minWidth: 1100, minHeight: 680)
        }
        .defaultSize(width: 1500, height: 920)
    }
}

enum Page: String, CaseIterable, Identifiable {
    case connection = "Connexion"
    case dashboard = "Tableau de bord"
    case compare = "Comparer"
    case power = "Puissance"
    case faults = "Défauts"
    case history = "Historique"
    case vehicle = "Véhicule"
    case configuration = "Configuration"
    case discovery = "Recherche"
    case console = "Console"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .connection: return "antenna.radiowaves.left.and.right"
        case .dashboard: return "gauge.with.dots.needle.67percent"
        case .compare: return "chart.dots.scatter"
        case .power: return "bolt.fill"
        case .faults: return "exclamationmark.triangle"
        case .history: return "clock.arrow.circlepath"
        case .vehicle: return "car"
        case .configuration: return "slider.horizontal.3"
        case .discovery: return "binoculars"
        case .console: return "terminal"
        }
    }

    var needsCar: Bool { ![.connection, .history, .configuration, .console].contains(self) }
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var page: Page? = .connection

    var body: some View {
        Group {
            if model.vehicle == nil {
                CarPickerView()
            } else {
                split
            }
        }
        .alert("Attention", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .onChange(of: model.isConnected) { _, connected in
            page = connected ? .dashboard : .connection
        }
        // Live reading runs whenever nothing else needs the adapter, on every page.
        .onChange(of: model.isIdle) { _, idle in
            if idle && !model.liveFailed { model.startLive() }
        }
        .onChange(of: model.vehicle) { _, _ in page = .connection }
        #if DEBUG
        .onAppear(perform: openDemo)
        #endif
    }

    private var split: some View {
        NavigationSplitView {
            List(selection: $page) {
                Section(model.vehicle?.name ?? "") {
                    row(.connection)
                }
                Section("En direct") {
                    row(.dashboard); row(.compare); row(.power)
                }
                Section("Diagnostic") {
                    row(.faults).badge(model.totalFaults)
                    row(.history); row(.vehicle)
                }
                Section("Avancé") {
                    row(.configuration); row(.discovery); row(.console)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            detail
                .navigationTitle(page?.rawValue ?? "")
                .navigationSubtitle(subtitle)
                .toolbar { toolbar }
        }
    }

    private func row(_ page: Page) -> some View {
        Label(page.rawValue, systemImage: page.symbol).tag(page)
    }

    @ViewBuilder
    private var detail: some View {
        if let page, page.needsCar, !model.isConnected {
            ContentUnavailableView {
                Label("Pas de voiture connectée", systemImage: "car.side")
            } description: {
                Text("Connecte le vLinker ou essaie le mode démo.")
            } actions: {
                Button("Aller à Connexion") { self.page = .connection }
            }
        } else {
            switch page ?? .connection {
            case .connection: ConnectView()
            case .dashboard: DashboardView()
            case .compare: CompareView()
            case .power: PowerPage()
            case .faults: FaultsPage()
            case .history: HistoryPage()
            case .vehicle: VehiclePage()
            case .configuration: ConfigurationPage()
            case .discovery: DiscoveryPage()
            case .console: ConsolePage()
            }
        }
    }

    private var subtitle: String {
        guard let info = model.adapterInfo else { return "Non connecté" }
        let name = (model.vehicle?.name ?? "") + (model.isDemo ? " (démo)" : "")
        return "\(name), \(info.protocolName)"
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if model.isConnected {
            ToolbarItem {
                if model.liveFailed {
                    Button("Reprendre la lecture", systemImage: "arrow.clockwise") { model.startLive() }
                        .labelStyle(.titleAndIcon)
                }
            }
            ToolbarItem {
                Button(model.isRecording ? "Arrêter et enregistrer" : "Enregistrer", systemImage: model.isRecording ? "stop.circle.fill" : "record.circle") {
                    model.toggleRecording()
                    if !model.isRecording, let url = model.recordedCSV { SavePanel.save(url) }
                }
                .labelStyle(.titleAndIcon)
                .help("Enregistre toutes les mesures dans un fichier CSV")
            }
        }
    }

    #if DEBUG
    /// `-demo bmwX3 -page Défauts` opens a page on the simulated car, for checking the layout.
    private func openDemo() {
        let defaults = UserDefaults.standard
        guard let id = defaults.string(forKey: "demo"), let vehicle = Vehicle.all.first(where: { $0.id == id }) else { return }
        model.select(vehicle)
        model.connectDemo()
        Task {
            while !model.isConnected { try await Task.sleep(nanoseconds: 100_000_000) }
            try await Task.sleep(nanoseconds: 300_000_000)
            page = Page(rawValue: defaults.string(forKey: "page") ?? "") ?? .dashboard
            if defaults.bool(forKey: "scan") { model.scan(ecus: vehicle.mainECUs) }
        }
    }
    #endif
}

enum SavePanel {
    /// Lets the user choose where to keep a file the model wrote to a temporary place.
    @MainActor
    static func save(_ url: URL?) {
        guard let url else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do {
            // The panel has already asked before replacing an existing file.
            try Data(contentsOf: url).write(to: destination, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(.separatorColor)))
    }
}
