import Foundation
import IOBluetooth

/// Reads the status messages of Galaxy Buds. Never sends a command to them.
/// Frame: FD, 2-byte header (first 10 bits are the length), message ID, payload, 2-byte CRC, DD.
enum SamsungMesaj {
    struct Pil: Equatable { var sol: Int?; var sag: Int?; var kutu: Int? }

    static func crc(_ v: ArraySlice<UInt8>) -> UInt16 {
        v.reduce(UInt16(0)) { c, b in
            (0..<8).reduce(c ^ (UInt16(b) << 8)) { x, _ in x & 0x8000 != 0 ? (x << 1) ^ 0x1021 : x << 1 }
        }
    }

    /// Splits off the complete messages and leaves a partial one in the buffer.
    static func ayir(_ t: inout [UInt8]) -> [(no: UInt8, icerik: [UInt8])] {
        var l: [(UInt8, [UInt8])] = []
        while let i = t.firstIndex(of: 0xFD) {
            t.removeFirst(i)
            guard t.count >= 4 else { return l }
            let boy = Int(UInt16(t[1]) | UInt16(t[2]) << 8) & 0x3FF
            guard boy >= 3 else { t.removeFirst(); continue }
            guard t.count >= boy + 4 else { return l }
            let govde = t[3..<(1 + boy)]
            let c = UInt16(t[1 + boy]) | UInt16(t[2 + boy]) << 8
            guard t[3 + boy] == 0xDD, crc(govde) == c else { t.removeFirst(); continue }
            l.append((govde.first!, Array(govde.dropFirst())))
            t.removeFirst(boy + 4)
        }
        t.removeAll()
        return l
    }

    /// 0x60 is the short status, 0x61 the extended one. 0 and values above 100 mean unknown.
    static func pil(_ no: UInt8, _ i: [UInt8]) -> Pil? {
        let k: Int
        switch no {
        case 0x60: k = 1
        case 0x61: k = 2
        default: return nil
        }
        guard i.count > k + 5 else { return nil }
        func y(_ b: UInt8) -> Int? { (1...100).contains(b) ? Int(b) : nil }
        return Pil(sol: y(i[k]), sag: y(i[k + 1]), kutu: y(i[k + 5]))
    }
}

final class SamsungBuds: NSObject, IOBluetoothRFCOMMChannelDelegate {
    private static let kimlik: [UInt8] = [0x2e, 0x73, 0xa4, 0xad, 0x33, 0x2d, 0x41, 0xfc, 0x90, 0xe2, 0x16, 0xbe, 0xf0, 0x65, 0x23, 0xf2]
    let adres: String
    private(set) var pil: SamsungMesaj.Pil?
    var degisti: (() -> Void)?
    var gunluk: (String) -> Void = { _ in }
    private var cihaz: IOBluetoothDevice?
    private var kanal: IOBluetoothRFCOMMChannel?
    private var tampon: [UInt8] = []
    private var deneme = 0
    private(set) var bitti = false

    init(adres: String) { self.adres = adres }

    func basla() {
        cihaz = IOBluetoothDevice(addressString: adres)
        guard let c = cihaz, c.performSDPQuery(self) == kIOReturnSuccess else { return ac() }
        // If the query never answers, try the cached record.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            if self?.kanal == nil, self?.deneme == 0 { self?.ac() }
        }
    }

    @objc func sdpQueryComplete(_ d: IOBluetoothDevice!, status: IOReturn) {
        if deneme == 0 { ac() }
    }

    private func ac() {
        guard kanal == nil, !bitti else { return }
        deneme += 1
        guard deneme <= 5 else { bitti = true; return gunluk("buds: kanal açılamadı") }
        let u = Self.kimlik.withUnsafeBytes { IOBluetoothSDPUUID(bytes: $0.baseAddress!, length: 16) }
        guard let kayit = cihaz?.getServiceRecord(for: u) else {
            if deneme < 3 { return tekrar() }
            bitti = true           // not a Samsung headset, or it does not offer this service
            return gunluk("buds: servis yok")
        }
        var no: BluetoothRFCOMMChannelID = 0
        guard kayit.getRFCOMMChannelID(&no) == kIOReturnSuccess else { return tekrar() }
        var k: IOBluetoothRFCOMMChannel?
        let r = cihaz!.openRFCOMMChannelAsync(&k, withChannelID: no, delegate: self)
        if r == kIOReturnSuccess { kanal = k } else { gunluk("buds: açılış \(String(format: "%08x", r))"); tekrar() }
    }

    private func tekrar() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.ac() }
    }

    func kapat() {
        bitti = true
        kanal?.setDelegate(nil)
        kanal?.close()
        kanal = nil
    }

    func rfcommChannelOpenComplete(_ k: IOBluetoothRFCOMMChannel!, status: IOReturn) {
        if status == kIOReturnSuccess { gunluk("buds: kanal açık") } else { kanal = nil; tekrar() }
    }

    func rfcommChannelData(_ k: IOBluetoothRFCOMMChannel!, data: UnsafeMutableRawPointer!, length: Int) {
        tampon += UnsafeRawBufferPointer(start: data, count: length)
        for m in SamsungMesaj.ayir(&tampon) {
            guard var p = SamsungMesaj.pil(m.no, m.icerik) else { continue }
            if p.kutu == nil { p.kutu = pil?.kutu }     // the case only reports while a bud is inside
            if p != pil { pil = p; degisti?() }
        }
    }

    func rfcommChannelClosed(_ k: IOBluetoothRFCOMMChannel!) { kanal = nil; bitti = true; degisti?() }
}
