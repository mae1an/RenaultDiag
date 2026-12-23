import DiagCore
import SwiftUI

extension Vehicle {
    var symbol: String {
        switch brand {
        case .renault, .peugeot: return "car.side.fill"
        case .bmw: return "suv.side.fill"
        }
    }

    var color: Color {
        switch brand {
        case .renault: return .orange
        case .peugeot: return .indigo
        case .bmw: return .blue
        }
    }

    var brandName: String {
        switch brand {
        case .renault: return "Renault"
        case .peugeot: return "Peugeot"
        case .bmw: return "BMW"
        }
    }

    /// What to expect from a scan on this car.
    var scanNote: String {
        switch brand {
        case .renault:
            return "Contact mis. Moteur, ABS, airbag, habitacle, tableau de bord : chaque calculateur est interrogé directement."
        case .peugeot:
            return "Contact mis. Sur cette génération, le diagnostic complet passe par les broches 3 et 8 de la prise. Le vLinker branché seul peut ne trouver que le moteur : il faut alors un câble adaptateur (3 vers 6, 8 vers 14)."
        case .bmw:
            return "Contact mis sans démarrer. Le scan complet prend une à deux minutes. Les défauts s'affichent en codes BMW à 6 caractères."
        }
    }
}
