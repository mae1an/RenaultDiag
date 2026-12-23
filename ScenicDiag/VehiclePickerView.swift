import DiagCore
import SwiftUI

/// First screen: the car decides which ECUs and commands the app uses.
struct VehiclePickerView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Choisis la voiture sur laquelle le vLinker est branché.")
                        .foregroundStyle(.secondary)
                    ForEach(Vehicle.all) { vehicle in
                        Button {
                            model.select(vehicle)
                        } label: {
                            VehicleCard(vehicle: vehicle, isLastUsed: vehicle.id == model.lastVehicleID)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Quelle voiture ?")
        }
    }
}

private struct VehicleCard: View {
    let vehicle: Vehicle
    let isLastUsed: Bool

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: vehicle.symbol)
                .font(.system(size: 30))
                .foregroundStyle(.white)
                .frame(width: 76, height: 76)
                .background(vehicle.color.gradient, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(vehicle.name).font(.headline)
                Text(vehicle.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if isLastUsed {
                    Label("Dernière utilisée", systemImage: "clock")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
