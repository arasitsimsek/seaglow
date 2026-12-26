import AppKit
import CoreBluetooth
import IOKit

/// Collects battery levels of connected devices from several sources.
enum PilKaynaklari {
    struct Olcum: Equatable { var ad: String; var yuzde: Int; var sarjda = false }

    /// Accessory batteries known to macOS: headphones made for Android and other brands show up here too.
    static func aksesuarlar(_ cikti: String) -> [Olcum] {
        let kalip = try! NSRegularExpression(pattern: #"^\s*-(.+?)\s+\(id=\d+\)\s+(\d{1,3})%;[ \t]*([^;\n]*)"#, options: .anchorsMatchLines)
        return kalip.matches(in: cikti, range: NSRange(cikti.startIndex..., in: cikti)).compactMap { m in
            guard let a = Range(m.range(at: 1), in: cikti), let y = Range(m.range(at: 2), in: cikti),
                  let h = Range(m.range(at: 3), in: cikti), let v = Int(cikti[y]), v <= 100 else { return nil }
            let ad = String(cikti[a])
            if ad.hasPrefix("InternalBattery") { return nil }
            return Olcum(ad: ad, yuzde: v, sarjda: cikti[h].hasPrefix("charging") || cikti[h].hasPrefix("charged"))
        }
    }

    /// Magic Mouse, Magic Keyboard and some other keyboards and mice.
    static func hid() -> [Olcum] {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        var l: [Olcum] = []
        while case let s = IOIteratorNext(it), s != 0 {
            func oku(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            if let ad = oku("Product") as? String, let y = (oku("BatteryPercent") as? NSNumber)?.intValue, (0...100).contains(y) {
                l.append(Olcum(ad: ad, yuzde: y))
            }
            IOObjectRelease(s)
        }
        return l
    }

    static func ayni(_ a: String, _ b: String) -> Bool {
        func t(_ s: String) -> String {
            s.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return t(a) == t(b)
    }

    /// Merges readings into the connected device list. Readings without a match are added as devices.
    static func birlestir(_ cihazlar: [Cihaz], _ olcumler: [Olcum]) -> [Cihaz] {
        var l = cihazlar
        for o in olcumler {
            if let i = l.firstIndex(where: { ayni($0.ad, o.ad) }) {
                if l[i].yuzde == nil { l[i].yuzde = o.yuzde }
                if o.sarjda { l[i].sarjda = true }
            } else {
                l.append(Cihaz(ad: o.ad, yuzde: o.yuzde, ikon: "dot.radiowaves.left.and.right", sarjda: o.sarjda))
            }
        }
        return l.sorted { ($0.yuzde ?? 101, $0.ad) < ($1.yuzde ?? 101, $1.ad) }
    }

    static func topla(_ ble: [Olcum]) -> [Cihaz] {
        let c = Cihazlar.coz(komutCiktisi("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"]) ?? Data())
        let a = aksesuarlar(String(decoding: komutCiktisi("/usr/bin/pmset", ["-g", "accps"]) ?? Data(), as: UTF8.self))
        return birlestir(c, a + hid() + ble)
    }
}

/// The standard Bluetooth LE battery service. Needs Bluetooth access and never starts without it.
@MainActor
final class BlePil: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    private static let servis = CBUUID(string: "180F"), ozellik = CBUUID(string: "2A19")
    private var merkez: CBCentralManager?
    private var tutulan: [UUID: CBPeripheral] = [:]
    private(set) var olcumler: [UUID: PilKaynaklari.Olcum] = [:]
    var degisti: (() -> Void)?

    static var izin: CBManagerAuthorization { CBCentralManager.authorization }

    func oku() {
        guard let m = merkez else {
            merkez = CBCentralManager(delegate: self, queue: .main)     // the permission prompt appears here
            return
        }
        guard m.state == .poweredOn else { return }
        let bagli = m.retrieveConnectedPeripherals(withServices: [Self.servis])
        let kimlikler = Set(bagli.map(\.identifier))
        olcumler = olcumler.filter { kimlikler.contains($0.key) }
        for p in bagli {
            tutulan[p.identifier] = p
            p.delegate = self
            if p.state == .connected { p.discoverServices([Self.servis]) } else { m.connect(p) }
        }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        degisti?()
        if c.state == .poweredOn { oku() }
    }
    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) { p.discoverServices([Self.servis]) }
    func peripheral(_ p: CBPeripheral, didDiscoverServices e: Error?) {
        p.services?.filter { $0.uuid == Self.servis }.forEach { p.discoverCharacteristics([Self.ozellik], for: $0) }
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error e: Error?) {
        s.characteristics?.filter { $0.uuid == Self.ozellik }.forEach { p.readValue(for: $0) }
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error e: Error?) {
        guard e == nil, let v = c.value, v.count == 1, v[0] <= 100 else { return }
        olcumler[p.identifier] = .init(ad: p.name ?? L("Bluetooth cihazı", "Bluetooth device"), yuzde: Int(v[0]))
        degisti?()
    }
}
