import Foundation

public enum ECURole: String, Codable, Sendable {
    case engine, brakes, airbag, other
}

/// One ECU on the diagnostic CAN bus.
public struct DiagECU: Identifiable, Hashable, Sendable {
    public let address: String
    public let tx: String
    public let rx: String
    public let name: String
    public var role: ECURole = .other
    /// True for older ECUs reached on K-Line (pin 7) instead of CAN.
    public var isKLine = false
    /// BMW: every request goes out on 6F1, with the target ECU as first data byte.
    public var extendedAddress: String?
    public var id: String { isKLine ? "K" + address : address }

    /// The legislated engine memory (modes 03 and 04), available on every car.
    public static let obdEngine = DiagECU(address: "OBD", tx: "7DF", rx: "7E8", name: "Moteur (OBD standard)")
    public var isOBDEngine: Bool { address == Self.obdEngine.address }
}

public enum Brand: String, Codable, Sendable {
    case renault, peugeot, bmw
}

/// A car the app knows how to talk to.
public struct Vehicle: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let detail: String
    public let brand: Brand
    /// Starting point for the power estimate, driver included.
    public let defaultMassKg: Double

    public static let scenic = Vehicle(id: "scenic", name: "Renault Grand Scénic", detail: "2.0 dCi, 2013", brand: .renault, defaultMassKg: 1700)
    public static let peugeot308 = Vehicle(id: "peugeot308", name: "Peugeot 308 SW", detail: "2009", brand: .peugeot, defaultMassKg: 1575)
    public static let bmwX3 = Vehicle(id: "bmwX3", name: "BMW X3 M40i", detail: "2021", brand: .bmw, defaultMassKg: 2000)
    public static let all = [scenic, peugeot308, bmwX3]

    public var mainECUs: [DiagECU] {
        switch brand {
        case .renault: return RenaultNetwork.mainECUs
        case .peugeot: return PeugeotNetwork.mainECUs
        case .bmw: return BMWNetwork.mainECUs
        }
    }

    public var allECUs: [DiagECU] {
        switch brand {
        case .renault: return RenaultNetwork.allECUs
        case .peugeot: return PeugeotNetwork.allECUs
        case .bmw: return BMWNetwork.allECUs
        }
    }

    public var kLineECUs: [DiagECU] { brand == .renault ? RenaultNetwork.kLineECUs : [] }
    public var engineECU: DiagECU? { allECUs.first { $0.role == .engine } }
}

/// PSA cars of the AEE2004/AEE2010 generations. IDs from the arduino-psa-diag project.
public enum PeugeotNetwork {
    private static func ecu(_ tx: String, _ rx: String, _ name: String, _ role: ECURole = .other) -> DiagECU {
        DiagECU(address: tx, tx: tx, rx: rx, name: name, role: role)
    }

    public static let mainECUs: [DiagECU] = [
        .obdEngine,
        ecu("6A8", "688", "Moteur (injection)", .engine),
        ecu("6AD", "68D", "ABS / ESP", .brakes),
        ecu("744", "644", "Airbag", .airbag),
        ecu("752", "652", "BSI (habitacle)"),
        ecu("75F", "65F", "Combiné (tableau de bord)"),
        ecu("6B5", "695", "Direction assistée"),
        ecu("6A9", "689", "Boîte de vitesses"),
        ecu("76D", "66D", "Climatisation"),
    ]

    public static let allECUs: [DiagECU] = mainECUs + [
        ecu("760", "660", "Autoradio"),
        ecu("764", "664", "Télématique / navigation"),
        ecu("765", "665", "Afficheur"),
        ecu("742", "642", "Commodos (haut de colonne)"),
        ecu("75D", "65D", "Aide au stationnement"),
        ecu("75C", "65C", "Alarme"),
        ecu("74A", "64A", "Capteur pluie et luminosité"),
        ecu("6AF", "68F", "Pression des pneus"),
        ecu("77D", "67D", "Ampli audio"),
        ecu("731", "711", "Chauffage additionnel"),
        ecu("6B0", "690", "Calculateur 6B0"),
        ecu("75B", "65B", "Calculateur 75B"),
        ecu("772", "672", "Calculateur 772"),
    ]
}

/// BMW F and G series. The 6F1/6xx scheme comes from the EdiabasLib project. The
/// addresses are the usual ones for these cars but have not been checked on this X3.
public enum BMWNetwork {
    private static func ecu(_ address: String, _ name: String, _ role: ECURole = .other) -> DiagECU {
        DiagECU(address: address, tx: "6F1", rx: "6" + address, name: name, role: role, extendedAddress: address)
    }

    public static let mainECUs: [DiagECU] = [
        .obdEngine,
        ecu("12", "Moteur (DME)", .engine),
        ecu("18", "Boîte automatique (EGS)"),
        ecu("29", "Freinage / DSC", .brakes),
        ecu("01", "Airbag (ACSM)", .airbag),
        ecu("40", "Habitacle (BDC)"),
        ecu("60", "Tableau de bord"),
        ecu("30", "Direction assistée (EPS)"),
        ecu("19", "Transmission xDrive"),
        ecu("63", "Multimédia (Head Unit)"),
        ecu("78", "Climatisation"),
        ecu("10", "Passerelle (ZGW)"),
    ]

    public static let allECUs: [DiagECU] = {
        let known = Set(mainECUs.map(\.address))
        let others = (0x01...0x7F).map { String(format: "%02X", $0) }.filter { !known.contains($0) }
        return mainECUs + others.map { ecu($0, "Calculateur \($0)") }
    }()
}
