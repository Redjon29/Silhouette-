import SwiftUI
import CoreBluetooth
import AppKit

final class BluetoothModel: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var status = "Initialisation du Bluetooth…"
    @Published var devices: [CBPeripheral] = []
    @Published var names: [UUID: String] = [:]
    @Published var report = ""
    @Published var selected: UUID?
    @Published var scanning = false
    @Published var connected = false
    private var central: CBCentralManager!
    private var active: CBPeripheral?
    private var pending = Set<CBUUID>()
    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }
    func log(_ message: String) { report += message + "\n" }
    func name(_ p: CBPeripheral) -> String { names[p.identifier] ?? p.name ?? "Périphérique sans nom" }
    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn: status = "Bluetooth prêt"
        case .poweredOff: status = "Bluetooth désactivé"
        case .unauthorized: status = "Autoriser Atelier dans Réglages > Confidentialité > Bluetooth"
        case .unsupported: status = "Bluetooth LE non pris en charge"
        case .resetting: status = "Bluetooth en cours de réinitialisation"
        default: status = "État Bluetooth inconnu"
        }
        if c.state != .poweredOn { scanning = false; connected = false; active = nil }
        log(status)
    }
    func scan() {
        guard central.state == .poweredOn, active == nil else { return }
        devices.removeAll(); names.removeAll(); selected = nil
        scanning = true; status = "Recherche en cours…"
        log("Recherche BLE (tous services)")
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }
    func stopScan() {
        central.stopScan(); scanning = false
        if active == nil { status = "Recherche terminée" }
    }
    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData a: [String: Any], rssi RSSI: NSNumber) {
        let n = (a[CBAdvertisementDataLocalNameKey] as? String) ?? p.name ?? "Sans nom"
        names[p.identifier] = n
        if !devices.contains(where: { $0.identifier == p.identifier }) {
            devices.append(p)
            log("Détecté : \(n) — \(p.identifier) — RSSI \(RSSI) dBm")
        }
    }
    func connect() {
        guard central.state == .poweredOn, active == nil, let id = selected,
              let p = devices.first(where: { $0.identifier == id }) else { return }
        stopScan()
        active = p; p.delegate = self
        status = "Connexion à \(name(p))…"
        log(status); central.connect(p)
    }
    func disconnect() { if let p = active { central.cancelPeripheralConnection(p) } }
    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        connected = true; status = "Connecté : \(name(p))"
        log(status); pending.removeAll(); p.discoverServices(nil)
    }
    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        status = "Échec de la connexion"; log(status + " : " + (error?.localizedDescription ?? "inconnu"))
        active = nil; connected = false
    }
    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        status = "Déconnecté"; log(status + (error.map { " : " + $0.localizedDescription } ?? ""))
        active = nil; connected = false
    }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        if let e = error { log("Erreur services : \(e.localizedDescription)"); return }
        let services = p.services ?? []
        pending = Set(services.map { $0.uuid })
        log("\(services.count) service(s)")
        for s in services {
            log("Service \(s.uuid.uuidString)")
            p.discoverCharacteristics(nil, for: s)
        }
        if services.isEmpty { log("Aucun service GATT trouvé.") }
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        if let e = error { log("Erreur caractéristiques : \(e.localizedDescription)") }
        for ch in s.characteristics ?? [] {
            let flags: [(CBCharacteristicProperties, String)] = [
                (.read,"lecture"), (.write,"écriture"), (.writeWithoutResponse,"écriture sans réponse"),
                (.notify,"notification"), (.indicate,"indication"), (.broadcast,"diffusion")
            ]
            let props = flags.filter { ch.properties.contains($0.0) }.map { $0.1 }.joined(separator: ", ")
            log("  \(s.uuid.uuidString) / \(ch.uuid.uuidString) : \(props)")
        }
        pending.remove(s.uuid)
        if pending.isEmpty { log("Découverte terminée. Aucune commande envoyée.") }
    }
    func copyReport() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
    }
}

struct ContentView: View {
    @StateObject private var model = BluetoothModel()
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Atelier").font(.largeTitle.bold())
                    Text("Portrait 2 · Diagnostic Bluetooth").foregroundStyle(.secondary)
                }
                Spacer()
                Label(model.status, systemImage: model.connected ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right")
            }
            Text("Allumez la machine, activez son Bluetooth et fermez Silhouette Studio. Cette version ne déclenche aucune découpe.").font(.callout)
            HStack {
                Button(model.scanning ? "Arrêter la recherche" : "Rechercher") {
                    if model.scanning { model.stopScan() } else { model.scan() }
                }
                Button("Connecter") { model.connect() }.disabled(model.selected == nil || model.connected)
                Button("Déconnecter / annuler") { model.disconnect() }
                Spacer()
                Button("Copier le rapport") { model.copyReport() }
            }
            HSplitView {
                VStack(alignment: .leading) {
                    Text("Périphériques BLE").font(.headline)
                    List(selection: $model.selected) {
                        ForEach(model.devices, id: \.identifier) { device in
                            VStack(alignment: .leading) {
                                Text(model.name(device))
                                Text(device.identifier.uuidString).font(.caption2).foregroundStyle(.secondary)
                            }.tag(device.identifier)
                        }
                    }
                }.frame(minWidth: 240)
                VStack(alignment: .leading) {
                    Text("Rapport technique").font(.headline)
                    ScrollView {
                        Text(model.report.isEmpty ? "Aucun événement." : model.report)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }.frame(minWidth: 360)
            }
            Text("V0 expérimentale · Aucun envoi GATT · Connexion BLE à valider sur la machine réelle").font(.caption).foregroundStyle(.secondary)
        }.padding(22).frame(minWidth: 780, minHeight: 480)
    }
}
@main struct AtelierApp: App {
    var body: some Scene { WindowGroup("Atelier") { ContentView() } }
}
