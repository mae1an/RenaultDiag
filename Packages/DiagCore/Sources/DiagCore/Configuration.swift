import Foundation

/// Everything one ECU agreed to give at one moment, kept as a backup of its settings.
public struct ConfigSnapshot: Identifiable, Codable, Sendable, Equatable {
    public var id = UUID()
    public var date: Date
    public var title: String
    public var vehicleID: String
    public var ecuAddress: String
    public var ecuName: String
    /// Request to reply, both in hex.
    public var values: [String: String]
    /// Requests whose reply changed by itself while reading: measures, not settings.
    public var volatile: Set<String>

    public init(date: Date, title: String, vehicleID: String, ecuAddress: String, ecuName: String, values: [String: String], volatile: Set<String>) {
        self.date = date
        self.title = title
        self.vehicleID = vehicleID
        self.ecuAddress = ecuAddress
        self.ecuName = ecuName
        self.values = values
        self.volatile = volatile
    }
}

public struct ConfigChange: Identifiable, Sendable, Equatable {
    public let id: String
    public let before: [UInt8]
    public let after: [UInt8]
    /// Positions, in the reply, of the bytes that differ.
    public let changedBytes: [Int]
}

public enum ConfigComparison {
    /// Settings that differ. Requests missing on one side were not read: that is not a change.
    public static func changes(from old: ConfigSnapshot, to new: ConfigSnapshot) -> [ConfigChange] {
        let ignored = old.volatile.union(new.volatile)
        return old.values.keys.sorted().compactMap { key in
            guard !ignored.contains(key), let newValue = new.values[key], newValue != old.values[key],
                  let before = ELMParser.hexBytes(old.values[key]!), let after = ELMParser.hexBytes(newValue) else { return nil }
            let positions = (0..<max(before.count, after.count)).filter { index in
                index >= before.count || index >= after.count || before[index] != after[index]
            }
            return ConfigChange(id: key, before: before, after: after, changedBytes: positions)
        }
    }
}

extension ECUExplorer {
    /// Where each brand is most likely to keep its settings.
    public static func configurationRequests(for brand: Brand) -> [[UInt8]] {
        func identifiers(_ range: ClosedRange<Int>) -> [[UInt8]] {
            range.map { [UInt8(0x22), UInt8($0 >> 8), UInt8($0 & 0xFF)] }
        }
        let kwp = (0x01...0xFF).map { [UInt8(0x21), UInt8($0)] }
        switch brand {
        case .renault: return kwp + identifiers(0x0100...0x02FF) + identifiers(0x2000...0x2FFF)
        case .peugeot: return kwp + identifiers(0x0100...0x01FF) + identifiers(0x2100...0x24FF)
        case .bmw: return identifiers(0x3000...0x3FFF)
        }
    }

    /// Reads the requests, then reads what answered a second time to tell settings
    /// from values that move by themselves.
    public func readConfiguration(
        _ requests: [[UInt8]],
        progress: @Sendable (_ done: Int, _ total: Int, _ found: Int) -> Void
    ) async throws -> (values: [String: String], volatile: Set<String>) {
        // One lost Bluetooth reply must not throw away several minutes of reading.
        var timeouts = 0
        func tolerant(_ request: [UInt8]) async throws -> [UInt8]? {
            do {
                let reply = try await read(request)
                timeouts = 0
                return reply
            } catch LinkError.timeout {
                timeouts += 1
                if timeouts >= 3 { throw LinkError.timeout }
                return nil
            }
        }

        let safe = requests.filter(Self.isReadOnly)
        var values: [String: String] = [:]
        for (index, request) in safe.enumerated() {
            try Task.checkCancellation()
            if index % 40 == 0 {
                progress(index, safe.count, values.count)
                try await keepAlive()
            }
            if let reply = try await tolerant(request) { values[hexString(request)] = hexString(reply) }
        }
        var volatile: Set<String> = []
        for (index, request) in safe.filter({ values[hexString($0)] != nil }).enumerated() {
            try Task.checkCancellation()
            if index % 40 == 0 { try await keepAlive() }
            let key = hexString(request)
            if let reply = try await tolerant(request), hexString(reply) != values[key] { volatile.insert(key) }
        }
        progress(safe.count, safe.count, values.count)
        return (values, volatile)
    }
}

extension PeugeotNetwork {
    /// Names published by the arduino-psa-diag project for a more recent BSI. They are
    /// hints: a 2009 car may use these numbers for something else.
    public static let zoneHints: [String: String] = [
        "222300": "Type d'aide au stationnement", "222301": "Attelage", "222306": "Alarme volumétrique",
        "222309": "Type d'alarme", "222314": "Écran multifonction", "222318": "Type de climatisation",
        "222323": "Antibrouillards avant", "222327": "Éclairage d'accueil et d'ambiance", "22232A": "Feux de jour",
        "222330": "Fermeture des vitres à la télécommande", "222333": "Type de batterie", "222349": "Alerte de survitesse",
        "22234D": "Rétroviseurs électriques", "222352": "Verrouillage des portes", "222353": "Verrouillage sélectif",
        "222354": "Troisième bouton de la clé", "222367": "Antibrouillards arrière", "22236D": "Capteur de pluie",
        "222394": "Type d'autoradio", "2223A6": "Ouverture sélective du coffre", "2223AE": "Éclairage d'intersection",
        "2223EA": "Feux automatiques", "2223F6": "Alerte sonore de survitesse",
    ]
}
