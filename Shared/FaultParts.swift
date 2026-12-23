import DiagCore
import SwiftUI

enum ClearWarning {
    static let general = "L'effacement retire les défauts de la mémoire, il ne répare rien. Si la panne est toujours là, le voyant reviendra. L'historique est sauvegardé avant d'effacer."
    static let airbag = "Attention : un défaut airbag peut signifier que les airbags ne se déclencheront pas en cas de choc. Si le voyant revient, fais contrôler le système par un professionnel avant de rouler."
    static let brakes = "Attention : un défaut ABS ou ESP touche le freinage. Si le voyant revient, fais contrôler le système avant de rouler."

    static func text(for role: ECURole?) -> String {
        switch role {
        case .airbag: return airbag + "\n\n" + general
        case .brakes: return brakes + "\n\n" + general
        default: return general
        }
    }

    /// Without OBD data the app cannot see engine speed, so the driver has to check.
    static func engineCheck(_ info: AdapterInfo?) -> String {
        info?.hasOBD == false ? "Vérifie toi-même que le moteur est coupé : l'app ne peut pas le voir sur ces broches.\n\n" : ""
    }
}

struct DTCRow: View {
    let dtc: DTC

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(dtc.code)
                    .font(.headline)
                    .monospaced()
                Spacer()
                if let present = dtc.isPresent {
                    Text(present ? "Présent" : "Mémorisé")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(present ? .red : .secondary)
                }
            }
            Text(dtc.description)
                .font(.subheadline)
            if let failure = dtc.failureDescription {
                Text(failure)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text("Code brut \(dtc.raw)" + (dtc.status.map { String(format: ", statut %02X", $0) } ?? ""))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
