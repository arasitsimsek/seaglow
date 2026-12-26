import AppKit
import SwiftUI
import IOKit
import CoreLocation

/// Runs a command and returns its output. Never call on the main thread.
func komutCiktisi(_ yol: String, _ arg: [String]) -> Data? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: yol)
    p.arguments = arg
    var ortam = ProcessInfo.processInfo.environment
    ortam["LC_ALL"] = "C"
    p.environment = ortam
    let boru = Pipe()
    p.standardOutput = boru
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let v = boru.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return v
}

// MARK: - Processes

struct Surec {
    var pid: Int32
    var uid: UInt32
    var cpu: Double
    var gecen: Double
    var cpuSn: Double
    var komut: String
}

struct Uygulama_: Identifiable, Equatable {
    var id: String            // bundle path or "pid:path"
    var ad: String
    var pidler: [Int32]
    var yol: String
    var bellek: Double
    var cpu: Double
    var gecen: Double
    var paket: Bool
    var gpu = 0.0             // percent
    var watt = 0.0
    var okuma = 0.0           // bytes/s
    var yazma = 0.0
    var indirme = 0.0
    var yukleme = 0.0
    var kapatilir = true      // macOS's own processes cannot be quit
}

enum Olcut: String, CaseIterable {
    case cpu = "İşlemci", gpu = "GPU", bellek = "Bellek", enerji = "Enerji", disk = "Disk", ag = "Ağ"

    var ad: String {
        switch self {
        case .cpu: return L("İşlemci", "CPU")
        case .gpu: return "GPU"
        case .bellek: return L("Bellek", "Memory")
        case .enerji: return L("Enerji", "Energy")
        case .disk: return "Disk"
        case .ag: return L("Ağ", "Network")
        }
    }

    func deger(_ u: Uygulama_) -> Double {
        switch self {
        case .cpu: return u.cpu
        case .gpu: return u.gpu
        case .bellek: return u.bellek
        case .enerji: return u.watt
        case .disk: return u.okuma + u.yazma
        case .ag: return u.indirme + u.yukleme
        }
    }

    /// Anything below this is left out of the list.
    var esik: Double {
        switch self {
        case .cpu, .gpu: return 0.1
        case .bellek: return 1_000_000
        case .enerji: return 0.005
        case .disk, .ag: return 100
        }
    }

    func yazi(_ u: Uygulama_) -> String {
        let v = deger(u)
        switch self {
        case .cpu, .gpu: return Y(v < 10 ? Sistem.ondalik(v) : "\(Int(v.rounded()))")
        case .bellek: return v >= 1_073_741_824 ? Sistem.ondalik(v / 1_073_741_824) + " GB" : "\(Int(v / 1_048_576)) MB"
        case .enerji: return v >= 0.1 ? Sistem.ondalik(v) + " W" : "\(Int((v * 1000).rounded())) mW"
        case .disk, .ag: return Sistem.hiz(v)
        }
    }

    func alt(_ u: Uygulama_) -> String {
        switch self {
        case .disk: return L("Okuma \(Sistem.hiz(u.okuma)), yazma \(Sistem.hiz(u.yazma))", "Read \(Sistem.hiz(u.okuma)), write \(Sistem.hiz(u.yazma))")
        case .ag: return L("İndirme \(Sistem.hiz(u.indirme)), yükleme \(Sistem.hiz(u.yukleme))", "Down \(Sistem.hiz(u.indirme)), up \(Sistem.hiz(u.yukleme))")
        case .bellek, .cpu: return u.pidler.count > 1 ? L("\(sureKisa(u.gecen)), \(u.pidler.count) süreç", "\(sureKisa(u.gecen)), \(u.pidler.count) processes") : sureKisa(u.gecen)
        case .gpu, .enerji: return L("İşlemci %\(Int(u.cpu.rounded()))", "CPU \(Int(u.cpu.rounded()))%")
        }
    }

    func sirala(_ l: [Uygulama_]) -> [Uygulama_] {
        Array(l.filter { deger($0) >= esik }.sorted { deger($0) > deger($1) }.prefix(15))
    }
}

/// Running totals of a process. Rates come from the difference between two samples.
struct SurecSayaci {
    var cpuSn = 0.0
    var enerji = 0.0       // joules
    var okunan = 0.0
    var yazilan = 0.0
    var gpu = 0.0          // seconds
}

enum SurecOkuyucu {
    /// Converts "2-03:04:05", "12:40" and "0:01.23" to seconds.
    static func saniye(_ s: Substring) -> Double {
        let gun = s.split(separator: "-")
        let saat = (gun.last ?? "").split(separator: ":").compactMap { Double($0) }.reduce(0) { $0 * 60 + $1 }
        return saat + (gun.count == 2 ? (Double(gun[0]) ?? 0) * 86400 : 0)
    }

    static func coz(_ cikti: String) -> [Surec] {
        cikti.split(separator: "\n").compactMap { satir in
            let p = satir.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
            guard p.count == 6, let pid = Int32(p[0]), let uid = UInt32(p[1]), let cpu = Double(p[2]) else { return nil }
            return Surec(pid: pid, uid: uid, cpu: cpu, gecen: saniye(p[3]), cpuSn: saniye(p[4]), komut: String(p[5]))
        }
    }

    static func oku() -> [Surec] {
        let v = komutCiktisi("/bin/ps", ["-Axo", "pid=,uid=,pcpu=,etime=,time=,command="]) ?? Data()
        return coz(String(decoding: v, as: UTF8.self))
    }

    static func yol(_ pid: Int32) -> String {
        var b = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &b, UInt32(b.count)) > 0 ? String(cString: b) : ""
    }

    /// Memory and counters. Not readable for other users' (macOS) processes, which stay at zero.
    static func kullanim(_ pid: Int32) -> (bellek: Double, sayac: SurecSayaci) {
        var r = rusage_info_v6()
        let s = withUnsafeMutablePointer(to: &r) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
        }
        guard s == 0 else { return (0, SurecSayaci()) }
        return (Double(r.ri_phys_footprint), SurecSayaci(enerji: Double(r.ri_energy_nj) / 1e9, okunan: Double(r.ri_diskio_bytesread),
                                                         yazilan: Double(r.ri_diskio_byteswritten)))
    }

    /// Total GPU time per process, in seconds.
    static func gpu() -> [Int32: Double] {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(it) }
        var l: [Int32: Double] = [:]
        while case let a = IOIteratorNext(it), a != 0 {
            defer { IOObjectRelease(a) }
            var c: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(a, kIOServicePlane, &c) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(c) }
            while case let u = IOIteratorNext(c), u != 0 {
                defer { IOObjectRelease(u) }
                func oku(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(u, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
                guard let sahip = oku("IOUserClientCreator") as? String, let pid = gpuPid(sahip),
                      let kul = oku("AppUsage") as? [[String: Any]] else { continue }
                l[pid, default: 0] += kul.reduce(0) { $0 + ((($1["accumulatedGPUTime"] as? NSNumber)?.doubleValue ?? 0) / 1e9) }
            }
        }
        return l
    }

    static func gpuPid(_ s: String) -> Int32? {
        guard s.hasPrefix("pid ") else { return nil }
        return Int32(s.dropFirst(4).prefix { $0.isNumber })
    }

    /// The last one-second section of nettop: bytes in and out per process.
    static func ag(_ cikti: String) -> [Int32: (Double, Double)] {
        let satirlar = cikti.split(separator: "\n")
        guard let bas = satirlar.lastIndex(where: { $0.contains("bytes_in") }) else { return [:] }
        var l: [Int32: (Double, Double)] = [:]
        for s in satirlar[(bas + 1)...] {
            let p = s.split(separator: ",", omittingEmptySubsequences: false)
            guard p.count >= 3, let nokta = p[0].lastIndex(of: "."), let pid = Int32(p[0][p[0].index(after: nokta)...]),
                  let g = Double(p[1]), let c = Double(p[2]) else { continue }
            l[pid] = (g, c)
        }
        return l
    }

    /// Path of the .app bundle inside an Applications folder, otherwise nil.
    static func paket(_ yol: String) -> String? {
        let kokler = ["/Applications/", "/System/Applications/", NSHomeDirectory() + "/Applications/"]
        guard kokler.contains(where: { yol.hasPrefix($0) }), let r = yol.range(of: ".app/") else { return nil }
        return String(yol[..<r.lowerBound]) + ".app"
    }

    static func sistemMi(_ yol: String) -> Bool {
        yol.isEmpty || (yol.hasPrefix("/System/") && !yol.hasPrefix("/System/Applications/"))
            || ["/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/", "/bin/", "/usr/bin/"].contains { yol.hasPrefix($0) }
    }

    /// Name of the script run by an interpreter such as Python. The rest of the command is never shown.
    static func ad(komut: String, yol: String) -> String {
        let taban = (yol as NSString).lastPathComponent
        let yorumlayici = ["python", "node", "ruby", "perl"].contains { taban.lowercased().hasPrefix($0) }
        guard yorumlayici else { return taban }
        let kalan = komut.hasPrefix(yol) ? String(komut.dropFirst(yol.count)) : komut.drop { $0 != " " }.description
        for t in kalan.split(separator: " ") {
            if t == "-c" || t == "-e" { return taban }
            if !t.hasPrefix("-") { return (String(t) as NSString).lastPathComponent }
        }
        return taban
    }

    /// Groups processes into apps. With `onceki` (previous sample), rates come from the difference.
    static func grupla(_ liste: [Surec], onceki: [Int32: SurecSayaci], gecen sn: Double, agAktif: Bool) -> ([Uygulama_], [Int32: SurecSayaci]) {
        var g: [String: Uygulama_] = [:]
        var yeni: [Int32: SurecSayaci] = [:]
        let gpular = gpu()
        let aglar = agAktif ? ag(String(decoding: komutCiktisi("/usr/bin/nettop", ["-P", "-L", "2", "-d", "-s", "1", "-x", "-n", "-J", "bytes_in,bytes_out"]) ?? Data(), as: UTF8.self)) : [:]
        for s in liste {
            let y = yol(s.pid)
            let sistem = sistemMi(y) || s.uid != getuid() || s.pid == getpid()
            let p = sistemMi(y) ? nil : paket(y)
            let taban = y.isEmpty ? String(s.komut.prefix { $0 != " " }) : y
            let k = p ?? (sistem ? "sistem:" + taban : "\(s.pid):\(y)")
            var (bellek, c) = kullanim(s.pid)
            c.cpuSn = s.cpuSn
            c.gpu = gpular[s.pid] ?? 0
            yeni[s.pid] = c
            var u = g[k] ?? Uygulama_(id: k, ad: p.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
                                        ?? (y.isEmpty ? (taban as NSString).lastPathComponent : ad(komut: s.komut, yol: y)),
                                      pidler: [], yol: y, bellek: 0, cpu: 0, gecen: 0, paket: p != nil, kapatilir: !sistem)
            u.pidler.append(s.pid)
            u.bellek += bellek
            u.gecen = max(u.gecen, s.gecen)
            if sistem { u.kapatilir = false }
            if let e = onceki[s.pid], sn > 0.3 {
                u.cpu += max(0, c.cpuSn - e.cpuSn) / sn * 100
                u.gpu += max(0, c.gpu - e.gpu) / sn * 100
                u.watt += max(0, c.enerji - e.enerji) / sn
                u.okuma += max(0, c.okunan - e.okunan) / sn
                u.yazma += max(0, c.yazilan - e.yazilan) / sn
            } else {
                u.cpu += s.cpu
            }
            if let a = aglar[s.pid] { u.indirme += a.0; u.yukleme += a.1 }
            g[k] = u
        }
        return (Array(g.values), yeni)
    }
}

func sureKisa(_ sn: Double) -> String {
    let t = Int(sn)
    if t >= 86400 { return L("\(t / 86400) gün", "\(t / 86400) d") }
    if t >= 3600 { return L("\(t / 3600) sa \(t / 60 % 60) dk", "\(t / 3600) h \(t / 60 % 60) min") }
    return t >= 60 ? L("\(t / 60) dk", "\(t / 60) min") : L("\(t) sn", "\(t) s")
}

/// Watches long jobs that really use the CPU and reports when they finish.
struct UzunIsler {
    struct Is: Equatable { var ad: String; var gecen: Double }
    static let enAzSure = 180.0
    static let enAzCpu = 0.15
    private(set) var izlenen: [Int32: Is] = [:]

    static func uygunMu(gecen: Double, cpuSn: Double) -> Bool {
        gecen >= enAzSure && cpuSn / gecen >= enAzCpu
    }

    /// Takes the new list and returns the jobs that ended in the meantime.
    mutating func guncelle(_ yasayan: Set<Int32>, uygun: [Int32: Is]) -> [Is] {
        let biten = izlenen.filter { !yasayan.contains($0.key) }.map(\.value)
        izlenen = izlenen.filter { yasayan.contains($0.key) }
        for (p, i) in uygun { izlenen[p] = i }
        return biten.sorted { $0.gecen > $1.gecen }
    }
}

@MainActor
final class Surecler: ObservableObject {
    @Published var liste: [Uygulama_] = []
    @Published var olcut = Olcut.cpu { didSet { if olcut != oldValue { hazir = false; onay = nil } } }
    @Published var hazir = false          // has the first result for the selected metric arrived
    @Published var onay: String?          // app waiting for quit confirmation
    var bitti: ((UzunIsler.Is) -> Void)?
    private var uzun = UzunIsler()
    var dondur = false                    // sample screenshots never read the real apps
    private var mesgul = false
    private var sayaclar: [Int32: SurecSayaci] = [:]
    private var sonAn = Date.distantPast

    var sirali: [Uygulama_] { olcut.sirala(liste) }

    /// Called every 10 seconds for long jobs, more often while the list is open.
    func olc(liste istenen: Bool) {
        guard !mesgul, !dondur else { return }
        mesgul = true
        let o = olcut, an = Date(), eski = an.timeIntervalSince(sonAn) < 15 ? sayaclar : [:], sn = an.timeIntervalSince(sonAn)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let s = SurecOkuyucu.oku()
            let ben = getuid()
            var uygun: [Int32: UzunIsler.Is] = [:]
            for x in s where x.uid == ben && UzunIsler.uygunMu(gecen: x.gecen, cpuSn: x.cpuSn) {
                let y = SurecOkuyucu.yol(x.pid)
                if SurecOkuyucu.sistemMi(y) || SurecOkuyucu.paket(y) != nil || y.contains("/Application Support/") { continue }
                uygun[x.pid] = .init(ad: SurecOkuyucu.ad(komut: x.komut, yol: y), gecen: x.gecen)
            }
            let g = istenen ? SurecOkuyucu.grupla(s, onceki: eski, gecen: sn, agAktif: o == .ag) : nil
            let yasayan = Set(s.map(\.pid))
            Task { @MainActor in
                guard let self else { return }
                self.mesgul = false
                guard !yasayan.isEmpty else { return }
                if let g {
                    self.sayaclar = g.1
                    self.sonAn = an
                    if o == self.olcut {
                        self.liste = g.0
                        // Memory and network need one sample, the others need the difference of two.
                        if o == .bellek || o == .ag || !eski.isEmpty { self.hazir = true }
                    }
                }
                self.uzun.guncelle(yasayan, uygun: uygun).first.map { self.bitti?($0) }
            }
        }
    }

    func kapat(_ u: Uygulama_) {
        guard u.kapatilir else { return }
        guard onay == u.id else {
            onay = u.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                if self?.onay == u.id { self?.onay = nil }
            }
            return
        }
        onay = nil
        if u.paket {
            // Normal quit: the app asks if there is unsaved work.
            NSWorkspace.shared.runningApplications
                .filter { $0.bundleURL?.path == u.id }
                .forEach { $0.terminate() }
        } else {
            for p in u.pidler where SurecOkuyucu.yol(p) == u.yol { kill(p, SIGTERM) }
        }
    }
}

// MARK: - Downloads

/// Download progress that browsers report to macOS. File contents are never read.
@MainActor
final class Indirmeler: ObservableObject {
    struct Oge: Equatable { var ad: String; var oran: Double }
    @Published var suan: Oge?
    var bitti: ((String) -> Void)?
    private var abone: Any?
    private var isler: [ObjectIdentifier: Progress] = [:]

    /// fileURL can be empty for progress from another process, the address is in the user info.
    static func adres(_ p: Progress) -> URL? {
        if let u = p.fileURL { return u }
        let v = p.userInfo[.fileURLKey]
        return (v as? URL) ?? (v as? String).flatMap(URL.init(string:))
    }

    static func temizAd(_ u: URL?) -> String {
        guard let u else { return L("İndirme", "Download") }
        let ekler = ["crdownload", "download", "part", "opdownload"]
        return ekler.contains(u.pathExtension) ? u.deletingPathExtension().lastPathComponent : u.lastPathComponent
    }

    func basla(_ klasor: URL? = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first) {
        guard let klasor else { return }
        abone = Progress.addSubscriber(forFileURL: klasor) { [weak self] p in
            Task { @MainActor in self?.isler[ObjectIdentifier(p)] = p }
            return {
                let ad = Self.temizAd(Self.adres(p)), tamam = p.fractionCompleted >= 0.999 && !p.isCancelled
                Task { @MainActor in
                    self?.isler[ObjectIdentifier(p)] = nil
                    self?.olc()
                    if tamam { self?.bitti?(ad) }
                }
            }
        }
    }

    func olc() {
        let p = isler.values.filter { !$0.isIndeterminate }.max { $0.fractionCompleted < $1.fractionCompleted }
        let yeni = p.map { Oge(ad: Self.temizAd(Self.adres($0)), oran: ($0.fractionCompleted * 100).rounded() / 100) }
        if yeni != suan { suan = yeni }
    }
}

// MARK: - Device batteries

struct Cihaz: Identifiable, Equatable {
    var id: String { ad }
    var ad: String
    var yuzde: Int?
    var ikon: String
    struct Parca: Equatable { var ad: String; var yuzde: Int? }
    var parcalar: [Parca] = []       // when left, right and case are known separately
    var adres = ""
    var kulaklik = false
    var apple = false
    var sarjda = false
}

@MainActor
final class Cihazlar: ObservableObject {
    @Published var liste: [Cihaz] = []
    @Published var okundu = false
    var azaldi: ((Cihaz) -> Void)?
    @Published var bleIzni = BlePil.izin
    private let ble = BlePil()
    private var samsung: [String: SamsungBuds] = [:]
    private var uyarilan: Set<String> = []

    nonisolated static func coz(_ json: Data) -> [Cihaz] {
        guard let kok = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let bolum = kok["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        return bolum.flatMap { $0["device_connected"] as? [[String: Any]] ?? [] }.flatMap { grup in
            grup.compactMap { ad, v -> Cihaz? in
                guard let d = v as? [String: Any] else { return nil }
                func pil(_ k: String) -> Int? { (d["device_batteryLevel" + k] as? String).flatMap { Int($0.filter(\.isNumber)) } }
                let piller = ["Left", "Right", "Main"].compactMap(pil)
                let p = [("Sol", "Left"), ("Sağ", "Right"), ("Kutu", "Case")].map { Cihaz.Parca(ad: $0.0, yuzde: pil($0.1)) }
                let tur = (d["device_minorType"] as? String ?? "").lowercased()
                let ikon = tur.contains("mouse") ? "computermouse.fill" : tur.contains("keyboard") ? "keyboard.fill"
                    : tur.contains("head") ? "headphones" : tur.contains("speaker") ? "hifispeaker.fill"
                    : tur.contains("game") ? "gamecontroller.fill" : "dot.radiowaves.left.and.right"
                return Cihaz(ad: ad, yuzde: piller.min(), ikon: ikon, parcalar: p.contains { $0.yuzde != nil } ? p : [],
                             adres: d["device_address"] as? String ?? "", kulaklik: tur.contains("head"),
                             apple: (d["device_vendorID"] as? String ?? "").contains("004C"))
            }
        }.sorted { ($0.yuzde ?? 101, $0.ad) < ($1.yuzde ?? 101, $1.ad) }
    }

    /// For keyboards, mice and others that no other source knows. Asks for access only when the button is pressed.
    func bleBaslat() {
        if bleIzni == .denied, let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
            NSWorkspace.shared.open(u)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        ble.oku()
    }

    func oku(_ bitince: (([Cihaz]) -> Void)? = nil) {
        guard !Ornek.acik else { return }
        bleIzni = BlePil.izin
        ble.degisti = { [weak self] in self?.birlestir() }
        if bleIzni == .allowedAlways { ble.oku() }
        birlestir(bitince)
    }

    /// Adds left, right and case levels from the Galaxy Buds channel. Never tried without Bluetooth access.
    private func samsungIsle(_ l: [Cihaz]) -> [Cihaz] {
        let bagli = Set(l.map(\.adres))
        for (a, b) in samsung where !bagli.contains(a) { b.kapat(); samsung[a] = nil }
        guard bleIzni == .allowedAlways else { return l }
        return l.map { c in
            guard c.kulaklik, !c.apple, !c.adres.isEmpty else { return c }
            guard let b = samsung[c.adres] else {
                let yeni = SamsungBuds(adres: c.adres)
                yeni.degisti = { [weak self] in Task { @MainActor in self?.birlestir() } }
                samsung[c.adres] = yeni
                yeni.basla()
                return c
            }
            guard let p = b.pil else { return c }
            var c = c
            c.parcalar = [.init(ad: "Sol", yuzde: p.sol), .init(ad: "Sağ", yuzde: p.sag), .init(ad: "Kutu", yuzde: p.kutu)]
            c.yuzde = [p.sol, p.sag].compactMap { $0 }.min() ?? c.yuzde
            return c
        }
    }

    private func birlestir(_ bitince: (([Cihaz]) -> Void)? = nil) {
        bleIzni = BlePil.izin
        let o = Array(ble.olcumler.values)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let l = PilKaynaklari.topla(o)
            Task { @MainActor in
                guard let self else { return }
                let l = self.samsungIsle(l)
                self.liste = l
                self.okundu = true
                bitince?(l)
                for c in l {
                    guard let y = c.yuzde else { continue }
                    if y <= 20, self.uyarilan.insert(c.ad).inserted { self.azaldi?(c) }
                    if y > 30 { self.uyarilan.remove(c.ad) }
                }
            }
        }
    }
}

// MARK: - Weather

struct HavaDurumu: Equatable {
    struct Saat: Equatable, Identifiable { var id: String; var derece: Int; var ikon: String }
    var derece: Int
    var hissedilen: Int
    var kod: Int
    var gunduz: Bool
    var saatler: [Saat]

    static func ikon(_ k: Int, _ gunduz: Bool) -> String {
        switch k {
        case 0: return gunduz ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return gunduz ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 61...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func ad(_ k: Int) -> String {
        switch k {
        case 0: return L("Açık", "Clear")
        case 1, 2: return L("Parçalı bulutlu", "Partly cloudy")
        case 3: return L("Bulutlu", "Cloudy")
        case 45, 48: return L("Sisli", "Foggy")
        case 51...57: return L("Çiseleme", "Drizzle")
        case 61...67: return L("Yağmurlu", "Rain")
        case 80...82: return L("Sağanak", "Showers")
        case 71...77, 85, 86: return L("Karlı", "Snow")
        case 95...99: return L("Fırtına", "Thunderstorm")
        default: return L("Bilinmiyor", "Unknown")
        }
    }

    static func coz(_ v: Data) -> HavaDurumu? {
        guard let k = try? JSONSerialization.jsonObject(with: v) as? [String: Any],
              let s = k["current"] as? [String: Any], let an = s["time"] as? String,
              let d = s["temperature_2m"] as? Double, let h = s["apparent_temperature"] as? Double,
              let kod = s["weather_code"] as? Int, let g = s["is_day"] as? Int,
              let hr = k["hourly"] as? [String: Any], let z = hr["time"] as? [String],
              let hd = hr["temperature_2m"] as? [Double], let hk = hr["weather_code"] as? [Int], let hg = hr["is_day"] as? [Int],
              hd.count == z.count, hk.count == z.count, hg.count == z.count else { return nil }
        let sonraki = z.indices.filter { z[$0] > an }.prefix(4).map { i in
            Saat(id: String(z[i].suffix(5).prefix(2)), derece: Int(hd[i].rounded()), ikon: ikon(hk[i], hg[i] == 1))
        }
        return HavaDurumu(derece: Int(d.rounded()), hissedilen: Int(h.rounded()), kod: kod, gunduz: g == 1, saatler: sonraki)
    }
}

/// Approximate place and city of the computer. Coordinates are rounded to about 1 km.
struct Yer: Codable, Equatable {
    var ad: String
    var enlem: Double
    var boylam: Double
    static var varsayilan: Yer { Yer(ad: L("İstanbul", "Istanbul"), enlem: 41.01, boylam: 28.98) }

    /// Province name in Türkiye, city name elsewhere.
    static func sehir(ulke: String?, il: String?, yerlesim: String?) -> String? {
        ulke == "TR" ? (il ?? yerlesim) : (yerlesim ?? il)
    }

    static func yuvarla(_ v: Double) -> Double { (v * 100).rounded() / 100 }

    var havaAdresi: URL {
        URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(enlem)&longitude=\(boylam)&current=temperature_2m,apparent_temperature,weather_code,is_day&hourly=temperature_2m,weather_code,is_day&timezone=auto&forecast_days=2")!
    }
}

@MainActor
final class Hava: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published var durum: HavaDurumu?
    @Published private(set) var hata = false
    @Published private(set) var yer: Yer
    @Published private(set) var izin = CLAuthorizationStatus.notDetermined
    private let konum = CLLocationManager()
    @Published private(set) var alindi: Date?       // when the shown data arrived
    private var son = Date.distantPast
    private var soruldu = false

    override init() {
        yer = UserDefaults.standard.data(forKey: "yer").flatMap { try? JSONDecoder().decode(Yer.self, from: $0) } ?? .varsayilan
        super.init()
        konum.desiredAccuracy = kCLLocationAccuracyKilometer
        konum.delegate = self
        izin = konum.authorizationStatus
    }

    var izinli: Bool { izin == .authorizedAlways || izin == .authorized }

    /// Called when the Today tab opens. Location access is first requested here.
    func yenile(izinSor: Bool = false) {
        if izin == .notDetermined, izinSor, !soruldu, !Ornek.acik {
            soruldu = true
            NSApp.activate(ignoringOtherApps: true)
            konum.requestWhenInUseAuthorization()
        }
        guard !Ornek.acik, Date().timeIntervalSince(son) > (hata ? 90 : durum == nil ? 60 : 1800) else { return }
        son = Date()
        if izinli { konum.requestLocation() }
        cek()
    }

    func konumAyarlariniAc() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(u)
        }
    }

    func yenidenDene() {
        son = .distantPast
        yenile()
    }

    private func cek() {
        let y = yer
        if durum == nil { hata = false }       // keep the "old data" note until fresh data arrives
        Task { @MainActor in
            do {
                let (v, _) = try await URLSession.shared.data(from: y.havaAdresi)
                guard y == self.yer else { return }        // the place changed in the meantime
                if let d = HavaDurumu.coz(v) { self.durum = d; self.alindi = Date(); self.hata = false } else { self.hata = true; Gunluk.yaz("hava: yanıt okunamadı") }
            } catch { self.hata = true; Gunluk.yaz("hava: bağlantı hatası \((error as NSError).code)") }
        }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        izin = m.authorizationStatus
        if izinli { m.requestLocation() }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        guard let k = l.last else { return }
        CLGeocoder().reverseGeocodeLocation(k, preferredLocale: Dil.yerel) { [weak self] p, _ in
            Task { @MainActor in
                guard let self else { return }
                let a = p?.first
                let ad = Yer.sehir(ulke: a?.isoCountryCode, il: a?.administrativeArea, yerlesim: a?.locality)
                let yeni = Yer(ad: ad ?? L("Konumun", "Your location"), enlem: Yer.yuvarla(k.coordinate.latitude), boylam: Yer.yuvarla(k.coordinate.longitude))
                guard yeni != self.yer else { return }
                self.yer = yeni
                self.durum = nil        // never show the old city's weather under the new name
                UserDefaults.standard.set(try? JSONEncoder().encode(yeni), forKey: "yer")
                self.cek()
            }
        }
    }

    func locationManager(_ m: CLLocationManager, didFailWithError e: Error) {
        Gunluk.yaz("konum: hata \((e as NSError).code)")
    }

    func ornekYer() { yer = .varsayilan }
    func ornekEski(_ v: Bool) { hata = v; alindi = Date().addingTimeInterval(-3600) }
}

// MARK: - Claude sessions

struct ClaudeOturumu: Identifiable, Equatable {
    enum Hal: Equatable { case calisiyor, bekliyor, bitti }
    var id: String
    var proje: String
    var hal: Hal
    var sonHareket: Date
}

/// Only reads the local records under ~/.claude/projects. Message text is never shown, stored or sent.
@MainActor
final class ClaudeIzleyici: ObservableObject {
    @Published var oturumlar: [ClaudeOturumu] = []
    @Published var token = 0
    @Published var okundu = false
    private var sayi = 0
    private var mesgul = false
    nonisolated static let kok = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")

    nonisolated static func nesneler(_ v: Data) -> [[String: Any]] {
        v.split(separator: 10).compactMap { (try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any] }
    }

    /// State from the latest records. An unanswered tool call means it is waiting for approval or running a long command.
    nonisolated static func coz(_ v: Data, dosya: String, son: Date, an: Date) -> ClaudeOturumu? {
        let l = nesneler(v).filter { ["user", "assistant"].contains($0["type"] as? String ?? "") && ($0["isSidechain"] as? Bool) != true }
        guard let x = l.last else { return nil }
        let proje = l.reversed().compactMap { $0["cwd"] as? String }.first.map { ($0 as NSString).lastPathComponent } ?? L("Oturum", "Session")
        let icerik = (x["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
        let arac = x["type"] as? String == "assistant" && icerik.contains { $0["type"] as? String == "tool_use" }
        let yas = an.timeIntervalSince(son)
        let hal: ClaudeOturumu.Hal
        if x["type"] as? String == "assistant" { hal = arac ? (yas < 20 ? .calisiyor : .bekliyor) : .bitti }
        else { hal = yas < 300 ? .calisiyor : .bitti }
        return ClaudeOturumu(id: dosya, proje: proje, hal: yas > 6 * 3600 ? .bitti : hal, sonHareket: son)
    }

    /// Input and output tokens since the given time. Each message counts once, cache reads are left out.
    nonisolated static func tokenler(_ v: Data, sonra: String, gorulen: inout Set<String>) -> Int {
        var t = 0
        for x in nesneler(v) where (x["timestamp"] as? String ?? "") >= sonra {
            guard let m = x["message"] as? [String: Any], let u = m["usage"] as? [String: Any],
                  let id = m["id"] as? String, gorulen.insert(id).inserted else { continue }
            t += (u["input_tokens"] as? Int ?? 0) + (u["output_tokens"] as? Int ?? 0) + (u["cache_creation_input_tokens"] as? Int ?? 0)
        }
        return t
    }

    nonisolated static func dosyalar(_ kok: URL) -> [(URL, Date)] {
        let f = FileManager.default
        let klasorler = (try? f.contentsOfDirectory(at: kok, includingPropertiesForKeys: nil)) ?? []
        return klasorler.flatMap { (try? f.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] }
            .filter { $0.pathExtension == "jsonl" && !$0.lastPathComponent.hasPrefix("agent-") }
            .compactMap { u in
                (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate.map { (u, $0) }
            }
            .sorted { $0.1 > $1.1 }
    }

    nonisolated static func kuyruk(_ u: URL, _ n: UInt64) -> Data {
        guard let h = try? FileHandle(forReadingFrom: u) else { return Data() }
        defer { try? h.close() }
        let boy = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: boy > n ? boy - n : 0)
        return (try? h.readToEnd()) ?? Data()
    }

    func oku(_ kok: URL = ClaudeIzleyici.kok) {
        guard !Ornek.acik, !mesgul else { return }
        mesgul = true
        let tokenDa = sayi % 12 == 0
        sayi += 1
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let an = Date()
            let d = Self.dosyalar(kok)
            let o = d.prefix(while: { an.timeIntervalSince($0.1) < 86400 }).prefix(8).compactMap {
                Self.coz(Self.kuyruk($0.0, 262_144), dosya: $0.0.path, son: $0.1, an: an)
            }
            var t: Int?
            if tokenDa {
                let esik = an.addingTimeInterval(-5 * 3600)
                let b = ISO8601DateFormatter()
                var gorulen: Set<String> = []
                t = d.filter { $0.1 > esik }.prefix(20).reduce(0) {
                    $0 + Self.tokenler(Self.kuyruk($1.0, 30_000_000), sonra: b.string(from: esik), gorulen: &gorulen)
                }
            }
            Task { @MainActor in
                guard let self else { return }
                self.mesgul = false
                self.okundu = true
                self.oturumlar = Array(o.prefix(3))
                if let t { self.token = t }
            }
        }
    }

    nonisolated static func kisa(_ n: Int) -> String {
        n >= 1_000_000 ? Sistem.ondalik(Double(n) / 1e6) + L(" milyon", " million") : n >= 1000 ? L("\(n / 1000) bin", "\(n / 1000) thousand") : "\(n)"
    }
}
