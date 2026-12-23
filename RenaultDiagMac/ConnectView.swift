import DiagCore
import SwiftUI

struct CarPickerView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 8) {
                Text("Quelle voiture ?").font(.largeTitle.bold())
                Text("Choisis la voiture sur laquelle le vLinker est branché.").foregroundStyle(.secondary)
            }
            HStack(spacing: 20) {
                ForEach(Vehicle.all) { vehicle in
                    Button {
                        model.select(vehicle)
                    } label: {
                        VStack(spacing: 14) {
                            Image(systemName: vehicle.symbol)
                                .font(.system(size: 52))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 130)
                                .background(vehicle.color.gradient, in: RoundedRectangle(cornerRadius: 14))
                            VStack(spacing: 3) {
                                Text(vehicle.name).font(.title3.weight(.semibold))
                                Text(vehicle.detail).foregroundStyle(.secondary)
                                Text(vehicle.id == model.lastVehicleID ? "Dernière utilisée" : " ")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(14)
                        .frame(width: 250)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 20))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ConnectView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            if let vehicle = model.vehicle {
                Section {
                    HStack {
                        Label {
                            VStack(alignment: .leading) {
                                Text(vehicle.name).font(.headline)
                                Text(vehicle.detail).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: vehicle.symbol).foregroundStyle(vehicle.color)
                        }
                        Spacer()
                        Button("Changer de voiture") { model.changeVehicle() }
                            .disabled(model.isClearing || model.isConnecting)
                    }
                }
            }
            switch model.connection {
            case .connected(let info): connected(info)
            case .connecting(let name):
                Section {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Connexion à \(name)…")
                    }
                } footer: {
                    Text("La recherche du protocole de la voiture peut prendre une dizaine de secondes.")
                }
            case .disconnected: disconnected
            }
        }
        .formStyle(.grouped)
        .onAppear { model.startBluetooth() }
    }

    private func connected(_ info: AdapterInfo) -> some View {
        Section {
            Label(model.isDemo ? "Voiture de démo" : "Voiture connectée", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            LabeledContent("Tension batterie", value: info.voltage)
            LabeledContent("Protocole", value: info.protocolName)
            LabeledContent("Adaptateur", value: info.firmware)
            LabeledContent("Mesures disponibles", value: "\(model.supportedMeasures.count)")
            if !info.hasOBD {
                Label("Pas de mesures en direct sur ces broches : seuls les défauts sont lisibles.", systemImage: "info.circle")
            }
            Button("Déconnecter", role: .destructive) { model.disconnect() }
        }
    }

    @ViewBuilder
    private var disconnected: some View {
        Section("Appareils à proximité") {
            if let message = model.bluetoothMessage {
                Label(message, systemImage: "exclamationmark.triangle")
            } else if model.devices.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Recherche du vLinker…")
                }
            }
            ForEach(model.devices) { device in
                HStack {
                    Label(device.name, systemImage: device.isLikelyAdapter ? "car.fill" : "dot.radiowaves.left.and.right")
                    if device.isLikelyAdapter { Text("Adaptateur OBD").foregroundStyle(.secondary) }
                    Spacer()
                    Text("\(device.rssi) dBm").foregroundStyle(.secondary).monospacedDigit()
                    Button("Connecter") { model.connect(to: device) }
                }
            }
        }
        Section {
            Button("Essayer le mode démo") { model.connectDemo() }
        } footer: {
            Text("Une voiture simulée avec de faux défauts, pour découvrir l'app sans le vLinker.")
        }
        Section("Avant de commencer") {
            Label("Branche le vLinker sur la prise OBD et mets le contact.", systemImage: "1.circle")
            Label("Ferme l'app sur l'iPhone : le vLinker ne parle qu'à un appareil à la fois.", systemImage: "2.circle")
            Label("Ne l'appaire pas dans les Réglages du Mac : choisis « vLinker MC-IOS » ici.", systemImage: "3.circle")
        }
    }
}
