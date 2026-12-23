import Foundation

enum PowerMethod: String, Codable {
    case torque
    case acceleration

    var title: String {
        switch self {
        case .torque: return "Couple moteur"
        case .acceleration: return "Accélération, à la roue"
        }
    }
}

struct PowerPoint: Identifiable {
    let id = UUID()
    let rpm: Double
    let horsepower: Double
}

struct PowerRun: Identifiable, Codable {
    var id = UUID()
    var date: Date
    var method: PowerMethod
    var maxHP: Double
    var rpmAtMax: Double
    var massKg: Double?
}
