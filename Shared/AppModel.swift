import DiagCore
import Foundation
import Observation
#if os(iOS)
import UIKit
#endif

struct Sample: Identifiable {
    let id = UUID()
    let time: Date
    let value: Double
}

struct ConsoleLine: Identifiable {
    let id = UUID()
    let sent: String
    let received: String
}

/// Snapshot saved before every clear, so a fault list is never lost.
struct HistoryEntry: Identifiable, Codable {
    var id = UUID()
    var date: Date
    var title: String
    var reports: [ECUReport]
    /// Missing from entries saved when the app only knew the Scénic.
    var vehicleID: String?
}

@MainActor
@Observable
final class AppModel {
    enum Connection: Equatable {
        case disconnected
        case connecting(String)
        case connected(AdapterInfo)
    }

    private enum JobKind { case live, diagnostic, power }

    // Car
    private(set) var vehicle: Vehicle?
    private(set) var lastVehicleID = UserDefaults.standard.string(forKey: "lastVehicleID")

    // Connection
    private(set) var connection: Connection = .disconnected
    private(set) var devices: [DiscoveredDevice] = []
    private(set) var bluetoothMessage: String?
    private(set) var isDemo = false
    var errorMessage: String?

    // Live data
    private(set) var supportedPIDs: Set<UInt8> = []
    private(set) var values: [UInt8: Double] = [:]
    private(set) var history: [UInt8: [Sample]] = [:]
    /// Lowest and highest value of each measure since the connection or the last reset.
    private(set) var extremes: [UInt8: ClosedRange<Double>] = [:]
    private var sums: [UInt8: (total: Double, count: Int)] = [:]
    /// Live reading gave up after an error, and waits for the user to resume it.
    private(set) var liveFailed = false
    private(set) var requestsPerSecond = 0.0
    private(set) var isRecording = false
    private(set) var recordedCSV: URL?
    var selectedPIDs: [UInt8] = AppModel.loadSelection() {
        didSet { UserDefaults.standard.set(selectedPIDs.map(Int.init), forKey: "selectedPIDs") }
    }

    // Faults
    private(set) var reports: [ECUReport] = []
    private(set) var hasScanned = false
    private(set) var scanProgress: (done: Int, total: Int, name: String)?
    private(set) var isClearing = false
    private(set) var outcomes: [String: ClearOutcome] = [:]
    private(set) var savedHistory: [HistoryEntry] = []
    var demoEngineRunning = true

    // Vehicle
    private(set) var vin: String?
    private(set) var status: VehicleStatus?
    private(set) var freezeFrame: FreezeFrame?
    private(set) var pendingDTCs: [DTC] = []
    private(set) var permanentDTCs: [DTC] = []
    private(set) var voltage: String?
    private(set) var isLoadingVehicle = false

    // Power
    private(set) var isPowerRunning = false
    private(set) var powerMethod: PowerMethod?
    private(set) var currentHP: Double?
    private(set) var powerPoints: [PowerPoint] = []
    private(set) var powerRuns: [PowerRun] = []
    var vehicleMassKg: Double = 1700 {
        didSet { UserDefaults.standard.set(vehicleMassKg, forKey: storageKey("vehicleMassKg")) }
    }

    // Discovery
    private(set) var explorerValues: [ECUValue] = []
    private(set) var explorerProgress: (done: Int, total: Int)?
    private(set) var isWatching = false
    private(set) var explorerRounds = 0
    private var explorerLog: [String] = []

    // Configuration
    private(set) var snapshots: [ConfigSnapshot] = AppModel.loadSnapshots()
    private(set) var configProgress: (done: Int, total: Int, found: Int)?

    // Console
    private(set) var console: [ConsoleLine] = []
    private(set) var isConsoleBusy = false

    private var adapter: ELMAdapter?
    private var demoCar: SimulatedCar?
    private var ble: BLELink?
    private var job: Task<Void, Never>?
    private var jobKind: JobKind?
    private var recording: [(Date, UInt8, Double)] = []
    @ObservationIgnored private var pendingSamples: [(UInt8, Sample)] = []
    @ObservationIgnored private var speedReadings: [(time: TimeInterval, kmh: Double)] = []
    @ObservationIgnored private var lastFlush = Date.distantPast
    @ObservationIgnored private var loggedLiveRequests: Set<String> = []
    #if os(macOS)
    @ObservationIgnored private var activity: NSObjectProtocol?
    /// The Mac reads every measure the car has; the selection only picks the charts.
    private let readsEverything = true
    private let keptSeconds: TimeInterval = 600
    #else
    private let readsEverything = false
    private let keptSeconds: TimeInterval = 60
    #endif

    /// Values that change slowly are read one per round, which leaves the time to the others.
    private static let slowPIDs: Set<UInt8> = [0x05, 0x5C, 0x0F, 0x46, 0x33, 0x2F, 0x1F, 0x21, 0x30, 0x31, 0x42, 0x07, 0x2E, 0x3C, 0x63]

    var isConnected: Bool {
        if case .connected = connection { return true }
        return false
    }

    var isConnecting: Bool {
        if case .connecting = connection { return true }
        return false
    }

    var adapterInfo: AdapterInfo? {
        if case .connected(let info) = connection { return info }
        return nil
    }

    /// Connected with nothing running: live reading can start.
    var isIdle: Bool { isConnected && jobKind == nil && !isBusy }

    var supportedMeasures: [PID] { PIDCatalog.all.filter { supportedPIDs.contains($0.request) } }

    var isBusy: Bool { scanProgress != nil || isClearing || isLoadingVehicle || explorerProgress != nil || isWatching || configProgress != nil }

    init() {
        savedHistory = Self.loadHistory()
    }

    // MARK: Car

    private var brand: Brand { vehicle?.brand ?? .renault }

    /// The Scénic keeps the keys used before the app knew several cars.
    private func storageKey(_ name: String) -> String {
        guard let vehicle, vehicle != .scenic else { return name }
        return "\(name).\(vehicle.id)"
    }

    func select(_ newVehicle: Vehicle) {
        vehicle = newVehicle
        lastVehicleID = newVehicle.id
        UserDefaults.standard.set(newVehicle.id, forKey: "lastVehicleID")
        vehicleMassKg = UserDefaults.standard.object(forKey: storageKey("vehicleMassKg")) as? Double ?? newVehicle.defaultMassKg
        powerRuns = loadPowerRuns()
    }

    /// Back to the car list. Nothing read on one car may show up under another.
    func changeVehicle() {
        disconnect()
        reports = []
        outcomes = [:]
        hasScanned = false
        vin = nil
        status = nil
        freezeFrame = nil
        pendingDTCs = []
        permanentDTCs = []
        voltage = nil
        powerPoints = []
        explorerValues = []
        explorerLog = []
        explorerRounds = 0
        supportedPIDs = []
        recordedCSV = nil
        isRecording = false
        console = []
        vehicle = nil
    }

    var vehicleHistory: [HistoryEntry] {
        savedHistory.filter { ($0.vehicleID ?? Vehicle.scenic.id) == vehicle?.id }
    }

    // MARK: Connection

    func startBluetooth() {
        guard ble == nil else { ble?.startScan(); return }
        let link = BLELink()
        link.onStateChange = { [weak self] message in self?.bluetoothMessage = message }
        link.onDevice = { [weak self] device in self?.add(device) }
        link.onDisconnect = { [weak self] in self?.handleDisconnect() }
        ble = link
    }

    private func add(_ device: DiscoveredDevice) {
        devices.removeAll { $0.id == device.id }
        devices.append(device)
        devices.sort { ($0.isLikelyAdapter ? 0 : 1, -$0.rssi) < ($1.isLikelyAdapter ? 0 : 1, -$1.rssi) }
    }

    func connect(to device: DiscoveredDevice) {
        guard let ble else { return }
        connection = .connecting(device.name)
        isDemo = false
        Task {
            do {
                let description = try await ble.connect(to: device.id)
                log(sent: "BLE", received: description)
                try await finishConnection(link: ble)
            } catch {
                ble.disconnect()
                connection = .disconnected
                errorMessage = error.localizedDescription
                ble.startScan()
            }
        }
    }

    func connectDemo() {
        connection = .connecting("voiture de démo")
        isDemo = true
        demoEngineRunning = true
        let car = SimulatedCar(brand: brand, latencyMs: 25, running: true)
        demoCar = car
        Task {
            do {
                try await finishConnection(link: car)
            } catch {
                connection = .disconnected
                errorMessage = error.localizedDescription
            }
        }
    }

    private func finishConnection(link: ELMLink) async throws {
        let adapter = ELMAdapter(link: link)
        await adapter.setLogger { [weak self] sent, received in
            Task { @MainActor in self?.log(sent: sent, received: received) }
        }
        self.adapter = adapter
        let info = try await adapter.initialize(brand: brand)
        supportedPIDs = info.hasOBD ? try await OBDService(adapter: adapter).supportedPIDs() : []
        resetExtremes()
        speedReadings = []
        liveFailed = false
        loggedLiveRequests = []
        connection = .connected(info)
        keepAwake(true)
    }

    func disconnect() {
        job?.cancel()
        ble?.disconnect()
        handleDisconnect()
        if !isDemo { ble?.startScan() }
    }

    private func handleDisconnect() {
        job?.cancel()
        adapter = nil
        demoCar = nil
        connection = .disconnected
        isDemo = false
        values = [:]
        history = [:]
        pendingSamples = []
        scanProgress = nil
        isClearing = false
        isLoadingVehicle = false
        keepAwake(false)
    }

    /// The screen must not go dark while readings are coming in.
    private func keepAwake(_ awake: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = awake
        #else
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = awake ? ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Lecture OBD en cours") : nil
        #endif
    }

    // MARK: Jobs

    /// Only one job can use the adapter, because the CAN headers are shared state.
    private func run(_ kind: JobKind, _ work: @escaping @MainActor () async throws -> Void) {
        let previous = job
        previous?.cancel()
        jobKind = kind
        job = Task {
            await previous?.value
            do {
                try await work()
            } catch is CancellationError {
            } catch LinkError.disconnected {
                handleDisconnect()
                errorMessage = LinkError.disconnected.errorDescription
            } catch {
                if kind == .live { liveFailed = true }
                errorMessage = error.localizedDescription
            }
            if jobKind == kind { jobKind = nil }
        }
    }

    // MARK: Live

    func startLive() {
        guard let adapter, !isBusy, jobKind != .live else { return }
        liveFailed = false
        run(.live) { [weak self] in
            try await adapter.useOBDAddressing()
            let obd = OBDService(adapter: adapter)
            var count = 0
            var windowStart = Date()
            var round = 0
            var timeouts = 0
            // Measures the car announces but never gives are dropped after three tries.
            var misses: [UInt8: Int] = [:]
            while !Task.isCancelled {
                guard let self else { return }
                let wanted = self.polledPIDs
                let pids = wanted.filter { misses[$0.id, default: 0] < 3 }
                if pids.isEmpty {
                    misses = [:]
                    try await Task.sleep(nanoseconds: wanted.isEmpty ? 300_000_000 : 1_000_000_000)
                    continue
                }
                for pid in Self.batch(of: pids, round: round) {
                    try Task.checkCancellation()
                    do {
                        if let value = try await obd.read(pid) {
                            self.store(value, for: pid.id)
                            misses[pid.id] = 0
                        } else {
                            misses[pid.id, default: 0] += 1
                        }
                        timeouts = 0
                    } catch LinkError.timeout {
                        // One lost Bluetooth reply is no reason to stop.
                        timeouts += 1
                        if timeouts >= 3 { throw LinkError.timeout }
                    }
                    count += 1
                }
                round += 1
                let elapsed = Date().timeIntervalSince(windowStart)
                if elapsed >= 1 {
                    self.requestsPerSecond = Double(count) / elapsed
                    count = 0
                    windowStart = Date()
                }
            }
        }
    }

    private var polledPIDs: [PID] {
        let wanted = readsEverything ? supportedMeasures : selectedPIDs.compactMap(PIDCatalog.pid).filter { supportedPIDs.contains($0.request) }
        // A computed measure is fed by the one it comes from.
        var seen = Set<UInt8>()
        return wanted.compactMap { $0.isComputed ? PIDCatalog.pid($0.request) : $0 }.filter { seen.insert($0.id).inserted }
    }

    /// Everything on the first round, then all fast measures plus one slow one.
    private static func batch(of pids: [PID], round: Int) -> [PID] {
        let slow = pids.filter { slowPIDs.contains($0.id) }
        guard round > 0, !slow.isEmpty else { return pids }
        return pids.filter { !slowPIDs.contains($0.id) } + [slow[round % slow.count]]
    }

    func average(of id: UInt8) -> Double? {
        sums[id].map { $0.total / Double($0.count) }
    }

    func resetExtremes() {
        extremes = [:]
        sums = [:]
    }

    func stopLive() {
        if jobKind == .live { job?.cancel() }
    }

    private func store(_ value: Double, for id: UInt8) {
        let now = Date()
        if id == 0x0B {
            // Outside pressure at sea level when the car does not measure it.
            store((value - (values[0x33] ?? 101.3)) / 100, for: PIDCatalog.boost)
        }
        if id == 0x0D {
            let time = now.timeIntervalSinceReferenceDate
            speedReadings.append((time, value))
            speedReadings.removeAll { time - $0.time > 1.5 }
            if let acceleration = MotionMath.acceleration(speedReadings) { store(acceleration, for: PIDCatalog.acceleration) }
        }
        pendingSamples.append((id, Sample(time: now, value: value)))
        if isRecording { recording.append((now, id, value)) }
        // The screen is refreshed a few times a second, not on every reply.
        guard now.timeIntervalSince(lastFlush) > 0.15 else { return }
        lastFlush = now
        for (id, sample) in pendingSamples {
            values[id] = sample.value
            history[id, default: []].append(sample)
            let range = extremes[id] ?? sample.value...sample.value
            sums[id] = ((sums[id]?.total ?? 0) + sample.value, (sums[id]?.count ?? 0) + 1)
            extremes[id] = min(range.lowerBound, sample.value)...max(range.upperBound, sample.value)
        }
        for id in Set(pendingSamples.map(\.0)) {
            guard let samples = history[id], let first = samples.first, now.timeIntervalSince(first.time) > keptSeconds + 10 else { continue }
            history[id] = Array(samples.drop { now.timeIntervalSince($0.time) > keptSeconds })
        }
        pendingSamples = []
    }

    /// For exhaust sensors: says so when the value has not moved over the last 20 readings.
    func stuckLabel(for pid: PID) -> String? {
        guard pid.group == .exhaust, let samples = history[pid.id]?.suffix(20), samples.count == 20,
              let low = samples.map(\.value).min(), let high = samples.map(\.value).max(),
              high - low < 0.01 else { return nil }
        return abs(high) < 0.01 ? "Reste à 0" : "Valeur figée"
    }

    func toggleRecording() {
        if isRecording {
            isRecording = false
            recordedCSV = writeCSV()
        } else {
            recording = []
            recordedCSV = nil
            isRecording = true
        }
    }

    private func writeCSV() -> URL? {
        var text = "heure;mesure;valeur;unité\n"
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for (date, id, value) in recording {
            guard let pid = PIDCatalog.pid(id) else { continue }
            text += "\(formatter.string(from: date));\(pid.name);\(String(format: "%.3f", value));\(pid.unit)\n"
        }
        return write(text, name: "RenaultDiag-enregistrement.csv")
    }

    func togglePID(_ id: UInt8) {
        if let index = selectedPIDs.firstIndex(of: id) {
            selectedPIDs.remove(at: index)
        } else {
            selectedPIDs.append(id)
        }
    }

    // MARK: Faults

    func scan(ecus: [DiagECU]) {
        guard let adapter else { return }
        reports = []
        outcomes = [:]
        hasScanned = false
        let brand = brand
        scanProgress = (0, ecus.count, ecus.first?.name ?? "")
        run(.diagnostic) { [weak self] in
            defer { self?.scanProgress = nil }
            try await ECUDiagnostics(adapter: adapter, brand: brand).scan(ecus) { done, total, ecu in
                Task { @MainActor in self?.scanProgress = (done, total, ecu.name) }
            } found: { report in
                Task { @MainActor in self?.reports.append(report) }
            }
            self?.hasScanned = true
        }
    }

    func cancelScan() {
        job?.cancel()
    }

    func ecu(for report: ECUReport) -> DiagECU? {
        guard let vehicle else { return nil }
        return (report.isKLine ? vehicle.kLineECUs : vehicle.allECUs).first { $0.address == report.address }
    }

    /// Reasons the car should not have its fault memory cleared right now.
    private func clearBlocker(using obd: OBDService) async throws -> String? {
        let adapterInUse = adapter
        try await adapterInUse?.useOBDAddressing()
        if let speed = try await obd.read(PIDCatalog.pid(0x0D)!), speed > 0 {
            return "La voiture roule. Arrête-toi pour effacer les défauts."
        }
        if let rpm = try await obd.read(PIDCatalog.pid(0x0C)!), rpm > 50 {
            return "Le moteur tourne. Coupe le moteur et laisse le contact mis, puis recommence."
        }
        return nil
    }

    func clear(_ targets: [ECUReport]) {
        guard let adapter, !targets.isEmpty else { return }
        isClearing = true
        run(.diagnostic) { [weak self] in
            defer { self?.isClearing = false }
            guard let self else { return }
            let obd = OBDService(adapter: adapter)
            if let demoCar = self.demoCar { await demoCar.setRunning(self.demoEngineRunning) }
            if let blocker = try await self.clearBlocker(using: obd) {
                self.errorMessage = blocker
                return
            }
            self.saveHistory(title: targets.count == 1 ? targets[0].name : "Tous les calculateurs")
            let diag = ECUDiagnostics(adapter: adapter, brand: self.brand)
            for report in targets {
                try Task.checkCancellation()
                guard let ecu = self.ecu(for: report) else { continue }
                let outcome = try await diag.clear(ecu, method: report.method)
                if ecu.role == .engine, !ecu.isOBDEngine {
                    // The legislated OBD memory is separate from the manufacturer one.
                    _ = try await obd.clearEngine()
                }
                self.outcomes[report.id] = outcome
                if let index = self.reports.firstIndex(where: { $0.id == report.id }), outcome.accepted {
                    self.reports[index].dtcs = outcome.remaining
                }
            }
        }
    }

    var totalFaults: Int { reports.reduce(0) { $0 + $1.dtcs.count } }

    func reportText() -> String {
        var lines = ["Rapport RenaultDiag, \(Date().formatted(date: .abbreviated, time: .shortened))"]
        if let vehicle { lines.append("Voiture : \(vehicle.name), \(vehicle.detail)") }
        if let vin { lines.append("VIN : \(vin)") }
        if let info = adapterInfo { lines.append("Protocole : \(info.protocolName)") }
        for report in reports {
            lines.append("")
            lines.append("\(report.name) [\(report.address)]" + (report.identification.map { " : \($0)" } ?? ""))
            if let error = report.readError { lines.append("  Lecture impossible : \(error)") }
            if report.dtcs.isEmpty && report.readError == nil { lines.append("  Aucun défaut") }
            for dtc in report.dtcs {
                let failure = dtc.failureDescription.map { ", \($0)" } ?? ""
                lines.append("  \(dtc.code) (\(dtc.raw)) : \(dtc.description)\(failure)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private func saveHistory(title: String) {
        guard !reports.isEmpty else { return }
        savedHistory.insert(HistoryEntry(date: Date(), title: title, reports: reports, vehicleID: vehicle?.id), at: 0)
        if let data = try? JSONEncoder().encode(savedHistory) {
            try? data.write(to: Self.historyURL)
        }
    }

    private static var historyURL: URL {
        #if os(iOS)
        return URL.documentsDirectory.appending(path: "historique.json")
        #else
        let folder = URL.applicationSupportDirectory.appending(path: "RenaultDiag")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "historique.json")
        #endif
    }

    private static func loadHistory() -> [HistoryEntry] {
        guard let data = try? Data(contentsOf: historyURL) else { return [] }
        return (try? JSONDecoder().decode([HistoryEntry].self, from: data)) ?? []
    }

    // MARK: Vehicle

    func loadVehicle() {
        guard let adapter else { return }
        isLoadingVehicle = true
        run(.diagnostic) { [weak self] in
            defer { self?.isLoadingVehicle = false }
            try await adapter.useOBDAddressing()
            let obd = OBDService(adapter: adapter)
            let voltage = try await adapter.batteryVoltage()
            let vin = try await obd.vin()
            let status = try await obd.status()
            let frame = try await obd.freezeFrame()
            let pending = try await obd.dtcs(mode: 0x07)
            let permanent = try await obd.dtcs(mode: 0x0A)
            self?.voltage = voltage
            self?.vin = vin
            self?.status = status
            self?.freezeFrame = frame
            self?.pendingDTCs = pending
            self?.permanentDTCs = permanent
        }
    }

    // MARK: Power

    /// Engine torque gives a real engine figure; acceleration only an estimate at the wheels.
    var availablePowerMethod: PowerMethod {
        supportedPIDs.contains(0x62) && supportedPIDs.contains(0x63) ? .torque : .acceleration
    }

    var bestHP: Double? { powerPoints.map(\.horsepower).max() }

    func startPowerRun() {
        guard let adapter else { return }
        let method = availablePowerMethod
        let massKg = vehicleMassKg
        powerMethod = method
        powerPoints = []
        currentHP = nil
        isPowerRunning = true
        run(.power) { [weak self] in
            defer { self?.finishPowerRun(method: method, massKg: massKg) }
            try await adapter.useOBDAddressing()
            let obd = OBDService(adapter: adapter)
            let start = Date()
            var estimator = AccelerationPowerEstimator(massKg: massKg)
            let referenceTorque = method == .torque ? try await obd.read(PIDCatalog.pid(0x63)!) : nil

            while !Task.isCancelled {
                guard let self else { return }
                guard let rpm = try await obd.read(PIDCatalog.pid(0x0C)!) else { continue }
                var kilowatts: Double?
                switch method {
                case .torque:
                    if let reference = referenceTorque, let percent = try await obd.read(PIDCatalog.pid(0x62)!), percent > 0 {
                        kilowatts = PowerMath.kilowatts(torque: reference * percent / 100, rpm: rpm)
                    }
                case .acceleration:
                    if let speed = try await obd.read(PIDCatalog.pid(0x0D)!) {
                        kilowatts = estimator.add(speedKmh: speed, at: Date().timeIntervalSince(start))
                    }
                }
                let horsepower = kilowatts.map { PowerMath.horsepower(kilowatts: $0) }
                self.currentHP = horsepower
                if let horsepower {
                    self.powerPoints.append(PowerPoint(rpm: rpm, horsepower: horsepower))
                    if self.powerPoints.count > 600 { self.powerPoints.removeFirst() }
                }
            }
        }
    }

    func stopPowerRun() {
        if jobKind == .power { job?.cancel() }
    }

    private func finishPowerRun(method: PowerMethod, massKg: Double) {
        isPowerRunning = false
        currentHP = nil
        guard let best = powerPoints.max(by: { $0.horsepower < $1.horsepower }) else { return }
        powerRuns.insert(PowerRun(date: Date(), method: method, maxHP: best.horsepower, rpmAtMax: best.rpm, massKg: method == .acceleration ? massKg : nil), at: 0)
        if let data = try? JSONEncoder().encode(powerRuns) {
            UserDefaults.standard.set(data, forKey: storageKey("powerRuns"))
        }
    }

    private func loadPowerRuns() -> [PowerRun] {
        guard let data = UserDefaults.standard.data(forKey: storageKey("powerRuns")) else { return [] }
        return (try? JSONDecoder().decode([PowerRun].self, from: data)) ?? []
    }

    // MARK: Discovery

    private var engineECU: DiagECU? { vehicle?.engineECU }

    /// Refuses to run while the car moves: nobody should be watching this while driving.
    private func refuseIfMoving(_ adapter: ELMAdapter) async throws -> Bool {
        try await adapter.useOBDAddressing()
        if let speed = try await OBDService(adapter: adapter).read(PIDCatalog.pid(0x0D)!), speed > 0 {
            errorMessage = "Arrête-toi avant de lancer cette recherche."
            return true
        }
        return false
    }

    func startExplorerSearch() {
        guard let adapter, let engineECU else { return }
        explorerValues = []
        explorerLog = []
        explorerRounds = 0
        let requests = ECUExplorer.requests(for: brand)
        explorerProgress = (0, requests.count)
        run(.diagnostic) { [weak self] in
            defer { self?.explorerProgress = nil }
            guard let self, try await !self.refuseIfMoving(adapter) else { return }
            let explorer = ECUExplorer(adapter: adapter, brand: self.brand)
            guard try await explorer.open(engineECU) else {
                self.errorMessage = "Le calculateur moteur ne répond pas. Le contact est-il mis ?"
                return
            }
            do {
                try await explorer.search(requests) { done, total in
                    Task { @MainActor in self.explorerProgress = (done, total) }
                } found: { value in
                    Task { @MainActor in self.explorerValues.append(value) }
                }
            } catch is CancellationError {}
            try await explorer.close()
        }
    }

    /// Re-reads everything found, in a loop, to see which values follow the engine.
    func startExplorerWatch() {
        guard let adapter, let engineECU, !explorerValues.isEmpty else { return }
        isWatching = true
        run(.diagnostic) { [weak self] in
            defer { self?.isWatching = false }
            guard let self, try await !self.refuseIfMoving(adapter) else { return }
            let explorer = ECUExplorer(adapter: adapter, brand: self.brand)
            guard try await explorer.open(engineECU) else { return }
            do {
                while !Task.isCancelled {
                    try await explorer.keepAlive()
                    let time = Date().timeIntervalSince1970
                    if let rpm = try await explorer.engineSpeed() {
                        self.explorerLog.append(String(format: "%.2f;010C;%.0f", time, rpm))
                    }
                    for index in self.explorerValues.indices {
                        try Task.checkCancellation()
                        guard let reply = try await explorer.read(self.explorerValues[index].request) else { continue }
                        self.explorerValues[index].update(reply)
                        self.explorerLog.append(String(format: "%.2f;%@;%@", time, self.explorerValues[index].id, hexString(reply)))
                    }
                    if self.explorerLog.count > 50_000 { self.explorerLog.removeFirst(10_000) }
                    self.explorerRounds += 1
                }
            } catch is CancellationError {}
            try await explorer.close()
        }
    }

    func stopExplorer() {
        job?.cancel()
    }

    func explorerFile() -> URL? {
        var text = "demande;dernière réponse;minimum;maximum;octets qui bougent\n"
        for value in explorerValues {
            text += "\(value.id);\(hexString(value.latest));\(hexString(value.low));\(hexString(value.high));\(value.changingBytes)\n"
        }
        text += "\nheure;demande;réponse\n" + explorerLog.joined(separator: "\n")
        return write(text, name: "RenaultDiag-decouverte.txt")
    }

    // MARK: Configuration

    var vehicleSnapshots: [ConfigSnapshot] { snapshots.filter { $0.vehicleID == snapshotOwner } }

    /// The simulated car keeps its own backups, away from those of the real one.
    private var snapshotOwner: String? { vehicle.map { isDemo ? "\($0.id).demo" : $0.id } }

    /// Reads and keeps the settings of one ECU. Once a first full search has been done,
    /// only what answered then is read again, which takes seconds instead of minutes.
    func takeSnapshot(of ecu: DiagECU, title: String, fullSearch: Bool) {
        guard let adapter, let vehicle, let owner = snapshotOwner else { return }
        let known = vehicleSnapshots.filter { $0.ecuAddress == ecu.address }
        let keys = Set(known.flatMap(\.values.keys)).sorted()
        let requests = fullSearch || keys.isEmpty ? ECUExplorer.configurationRequests(for: brand) : keys.compactMap(ELMParser.hexBytes)
        configProgress = (0, requests.count, 0)
        run(.diagnostic) { [weak self] in
            defer { self?.configProgress = nil }
            guard let self, try await !self.refuseIfMoving(adapter) else { return }
            let explorer = ECUExplorer(adapter: adapter, brand: vehicle.brand)
            guard try await explorer.open(ecu) else {
                try await adapter.useOBDAddressing()
                self.errorMessage = "« \(ecu.name) » ne répond pas. Le contact est-il mis ?"
                return
            }
            var result: (values: [String: String], volatile: Set<String>)?
            do {
                result = try await explorer.readConfiguration(requests) { done, total, found in
                    Task { @MainActor in if self.configProgress != nil { self.configProgress = (done, total, found) } }
                }
            } catch is CancellationError {}
            try await explorer.close()
            guard let result else { return }
            guard !result.values.isEmpty else {
                self.errorMessage = "« \(ecu.name) » n'a donné aucune valeur de configuration."
                return
            }
            self.snapshots.insert(ConfigSnapshot(date: Date(), title: title, vehicleID: owner, ecuAddress: ecu.address, ecuName: ecu.name, values: result.values, volatile: result.volatile), at: 0)
            self.saveSnapshots()
        }
    }

    func cancelSnapshot() {
        job?.cancel()
    }

    func deleteSnapshot(_ id: UUID) {
        snapshots.removeAll { $0.id == id }
        saveSnapshots()
    }

    /// Demo only: flips a setting of the simulated car, to have something to compare.
    func changeDemoSetting() {
        guard let demoCar else { return }
        Task { await demoCar.changeSetting() }
    }

    func comparisonFile(from old: ConfigSnapshot, to new: ConfigSnapshot) -> URL? {
        var text = "\(vehicle?.name ?? ""), \(new.ecuName) [\(new.ecuAddress)]\n"
        text += "Avant : \(old.title), \(old.date.formatted())\nAprès : \(new.title), \(new.date.formatted())\n\n"
        for change in ConfigComparison.changes(from: old, to: new) {
            text += "\(change.id) : \(hexString(change.before)) -> \(hexString(change.after)), octets \(change.changedBytes.map(String.init).joined(separator: " "))\n"
        }
        return write(text, name: "RenaultDiag-comparaison.txt")
    }

    private func saveSnapshots() {
        do {
            try JSONEncoder().encode(snapshots).write(to: Self.snapshotsURL, options: .atomic)
        } catch {
            errorMessage = "La sauvegarde n'a pas pu être enregistrée : \(error.localizedDescription)"
        }
    }

    private static var snapshotsURL: URL { historyURL.deletingLastPathComponent().appending(path: "configurations.json") }

    private static func loadSnapshots() -> [ConfigSnapshot] {
        guard let data = try? Data(contentsOf: snapshotsURL) else { return [] }
        return (try? JSONDecoder().decode([ConfigSnapshot].self, from: data)) ?? []
    }

    // MARK: Console

    func sendRaw(_ text: String) {
        guard let adapter else { return }
        let command = text.trimmingCharacters(in: .whitespaces).uppercased()
        guard !command.isEmpty else { return }
        isConsoleBusy = true
        run(.diagnostic) { [weak self] in
            defer { self?.isConsoleBusy = false }
            try await adapter.at(command, timeout: 5)
        }
    }

    private func log(sent: String, received: String) {
        // Live reading would push everything else out of the log: keep one example of each.
        if jobKind == .live || jobKind == .power, sent.count == 4, sent.hasPrefix("01"), received.contains("41"),
           !loggedLiveRequests.insert(sent).inserted { return }
        let text = received
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: ">", with: "")
            .trimmingCharacters(in: .whitespaces)
        console.append(ConsoleLine(sent: sent, received: text))
        if console.count > 2000 { console.removeFirst(console.count - 2000) }
    }

    func consoleFile() -> URL? {
        let text = console.map { "> \($0.sent)\n\($0.received)" }.joined(separator: "\n")
        return write(text, name: "RenaultDiag-journal.txt")
    }

    func reportFile() -> URL? {
        write(reportText(), name: "RenaultDiag-rapport.txt")
    }

    private func write(_ text: String, name: String) -> URL? {
        let url = URL.temporaryDirectory.appending(path: name)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private static func loadSelection() -> [UInt8] {
        if let saved = UserDefaults.standard.array(forKey: "selectedPIDs") as? [Int], !saved.isEmpty {
            return saved.map { UInt8($0) }
        }
        return [0x0C, 0x0D, 0x05, 0x04, 0x0B, 0x42]
    }
}
