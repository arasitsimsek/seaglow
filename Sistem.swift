import AppKit
import SwiftUI
import IOKit

/// Current state of the computer. Measures only while the System tab is open.
@MainActor
final class Sistem: ObservableObject {
    enum Gorunum { case ozet, uygulamalar, cihazlar, veri }
    @Published var gorunum = Gorunum.ozet
    @Published var cpu: Double?                 // 0-100
    @Published var cpuGecmis: [Double] = []
    @Published var enCok = ""                   // the app using the most CPU
    @Published var ram: Double = 0              // bytes
    @Published var ramBaski = 1                 // 1 normal, 2 high, 4 critical
    @Published var gpu: Double?
    @Published var gpuBellek: Double?           // bytes
    @Published var gpuGecmis: [Double] = []
    @Published var sicaklik: Double?
    @Published var pilSicaklik: Double?
    @Published var watt: Double?
    @Published var kalanDakika: Int?
    @Published var prizde = false
    @Published var diskBos: Double = 0
    @Published var diskToplam: Double = 1
    @Published var okuma: Double?               // bytes/s
    @Published var yazma: Double?
    @Published var indirme: Double?
    @Published var yukleme: Double?
    @Published var agGecmis: [Double] = []

    static let ramToplam = Double(ProcessInfo.processInfo.physicalMemory)

    private let makine = mach_host_self()
    private let isi = IsiOlcer()
    private var oncekiCpu: (mesgul: Double, toplam: Double)?
    private var oncekiDisk: (o: Double, y: Double)?
    private var oncekiAg: [String: (UInt32, UInt32)] = [:]
    private var oncekiAn: Date?
    private var sayi = 0

    func olc() {
        let an = Date()
        var gecen = oncekiAn.map { an.timeIntervalSince($0) } ?? 0
        if gecen > 5 {       // the tab was closed for a while, drop the old differences
            oncekiCpu = nil; oncekiDisk = nil; oncekiAg = [:]
            cpuGecmis = []; agGecmis = []; gpuGecmis = []
            gecen = 0; sayi = 0
        }
        oncekiAn = an
        cpuOlc()
        ramOlc()
        diskOlc(gecen)
        agOlc(gecen)
        let g = Self.ozellikler("IOAccelerator").compactMap { $0["PerformanceStatistics"] as? [String: Any] }
        gpu = g.compactMap { ($0["Device Utilization %"] as? NSNumber)?.doubleValue }.max()
        gpuBellek = g.compactMap { ($0["In use system memory"] as? NSNumber)?.doubleValue }.max()
        if let v = gpu { gpuGecmis = Array((gpuGecmis + [v]).suffix(40)) }
        if sayi % 3 == 0 {
            pilOlc()
            let s = isi.oku()
            sicaklik = s.cip
            pilSicaklik = s.pil
            diskAlani()
            enCokOlc()
        }
        sayi += 1
    }

    private func cpuOlc() {
        var b = host_cpu_load_info()
        var n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &b) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                host_statistics(makine, HOST_CPU_LOAD_INFO, $0, &n)
            }
        }
        guard r == KERN_SUCCESS else { return }
        let t = b.cpu_ticks     // user, system, idle, nice
        let mesgul = Double(t.0) + Double(t.1) + Double(t.3)
        let toplam = mesgul + Double(t.2)
        if let o = oncekiCpu, toplam > o.toplam {
            let v = min(max((mesgul - o.mesgul) / (toplam - o.toplam) * 100, 0), 100)
            cpu = v
            cpuGecmis = Array((cpuGecmis + [v]).suffix(40))
        }
        oncekiCpu = (mesgul, toplam)
    }

    /// Same calculation as "Memory Used" in Activity Monitor.
    private func ramOlc() {
        var b = vm_statistics64()
        var n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &b) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                host_statistics64(makine, HOST_VM_INFO64, $0, &n)
            }
        }
        guard r == KERN_SUCCESS else { return }
        let sayfa = Double(b.internal_page_count) - Double(b.purgeable_count)
            + Double(b.wire_count) + Double(b.compressor_page_count)
        ram = max(0, sayfa) * Double(getpagesize())
        var baski: Int32 = 1
        var boy = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &baski, &boy, nil, 0) == 0 { ramBaski = Int(baski) }
    }

    private func diskOlc(_ gecen: Double) {
        var o = 0.0, y = 0.0
        for d in Self.ozellikler("IOBlockStorageDriver") {
            guard let s = d["Statistics"] as? [String: Any] else { continue }
            o += (s["Bytes (Read)"] as? NSNumber)?.doubleValue ?? 0
            y += (s["Bytes (Write)"] as? NSNumber)?.doubleValue ?? 0
        }
        if let e = oncekiDisk, gecen > 0 {
            okuma = max(0, o - e.o) / gecen
            yazma = max(0, y - e.y) / gecen
        }
        oncekiDisk = (o, y)
    }

    private func diskAlani() {
        let anahtarlar: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: anahtarlar) else { return }
        diskBos = Double(v.volumeAvailableCapacityForImportantUsage ?? 0)
        diskToplam = Double(max(v.volumeTotalCapacity ?? 1, 1))
    }

    /// Byte counters of the Wi-Fi, Ethernet and USB tethering interfaces (en*).
    nonisolated static func agSayaclari() -> [String: (UInt32, UInt32)] {
        var ilk: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ilk) == 0 else { return [:] }
        defer { freeifaddrs(ilk) }
        var simdi: [String: (UInt32, UInt32)] = [:]
        var p = ilk
        while let a = p {
            let i = a.pointee
            let ad = String(cString: i.ifa_name)
            if ad.hasPrefix("en"), let adres = i.ifa_addr, adres.pointee.sa_family == UInt8(AF_LINK), let veri = i.ifa_data {
                let d = veri.assumingMemoryBound(to: if_data.self).pointee
                simdi[ad] = (d.ifi_ibytes, d.ifi_obytes)
            }
            p = i.ifa_next
        }
        return simdi
    }

    private func agOlc(_ gecen: Double) {
        let simdi = Self.agSayaclari()
        if gecen > 0, !oncekiAg.isEmpty {
            var g = 0.0, c = 0.0
            for (ad, v) in simdi {
                guard let e = oncekiAg[ad] else { continue }
                g += Double(v.0 &- e.0)     // the counter wraps at 4 GB
                c += Double(v.1 &- e.1)
            }
            indirme = g / gecen
            yukleme = c / gecen
            agGecmis = Array((agGecmis + [(g + c) / gecen]).suffix(40))
        }
        oncekiAg = simdi
    }

    private func pilOlc() {
        guard let b = Self.ozellikler("AppleSmartBattery").first else { return }
        prizde = (b["ExternalConnected"] as? NSNumber)?.boolValue ?? false
        let volt = (b["Voltage"] as? NSNumber)?.doubleValue ?? 0
        let amper = Double((b["InstantAmperage"] as? NSNumber)?.int64Value ?? 0)
        let giris = ((b["PowerTelemetryData"] as? [String: Any])?["SystemPowerIn"] as? NSNumber)?.doubleValue ?? 0
        watt = prizde ? (giris > 0 ? giris / 1000 : nil) : abs(volt * amper) / 1_000_000
    }

    private func enCokOlc() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/ps")
            p.arguments = ["-Aceo", "pcpu=,comm=", "-r"]
            p.environment = ["LC_ALL": "C"]
            let boru = Pipe()
            p.standardOutput = boru
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return }
            let veri = boru.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let s = Self.ilkSurec(String(decoding: veri, as: UTF8.self))
            Task { @MainActor in self?.enCok = s }
        }
    }

    nonisolated static func ilkSurec(_ cikti: String) -> String {
        for satir in cikti.split(separator: "\n") {
            let p = satir.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard p.count == 2, let v = Double(p[0]) else { continue }
            let ad = p[1].trimmingCharacters(in: .whitespaces)
            if ad == "ps" { continue }
            return "\(ad) " + Y(Int(v.rounded()))
        }
        return ""
    }

    private static func ozellikler(_ sinif: String) -> [[String: Any]] {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(sinif), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        var sonuc: [[String: Any]] = []
        while case let s = IOIteratorNext(it), s != 0 {
            var o: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(s, &o, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let d = o?.takeRetainedValue() as? [String: Any] { sonuc.append(d) }
            IOObjectRelease(s)
        }
        return sonuc
    }

    // MARK: Formatting

    nonisolated static func hiz(_ b: Double?) -> String {
        guard let b else { return "…" }
        if b < 1000 { return L("0 KB/sn", "0 KB/s") }
        if b < 1_000_000 { return L("\(Int((b / 1000).rounded())) KB/sn", "\(Int((b / 1000).rounded())) KB/s") }
        return String(format: b < 10_000_000 ? "%.1f" : "%.0f", locale: Dil.yerel, b / 1_000_000) + L(" MB/sn", " MB/s")
    }

    /// Two rates with one unit to fit a narrow box: "R 379, W 334 MB/s".
    nonisolated static func diskHizi(_ o: Double?, _ y: Double?) -> String {
        guard let o, let y else { return "…" }
        let mb = max(o, y) >= 1_000_000
        func yaz(_ v: Double) -> String {
            let x = v / (mb ? 1_000_000 : 1000)
            return mb && x < 10 ? ondalik(x) : "\(Int(x.rounded()))"
        }
        return L("O \(yaz(o)), Y \(yaz(y)) \(mb ? "MB" : "KB")/sn", "R \(yaz(o)), W \(yaz(y)) \(mb ? "MB" : "KB")/s")
    }

    nonisolated static func ondalik(_ v: Double) -> String {
        String(format: "%.1f", locale: Dil.yerel, v)
    }
}

/// Apple Silicon temperature sensors. No public API: temperature stays empty if they are missing.
@MainActor
final class IsiOlcer {
    private typealias P = UnsafeMutableRawPointer
    private typealias Olustur = @convention(c) (P?) -> P?
    private typealias Esle = @convention(c) (P, P) -> Int32
    private typealias Servisler = @convention(c) (P) -> P?
    private typealias Ozellik = @convention(c) (P, P) -> P?
    private typealias Olay = @convention(c) (P, Int64, Int32, Int64) -> P?
    private typealias Deger = @convention(c) (P, Int32) -> Double

    private var algilayicilar: [(ad: String, servis: P)] = []
    private var tutulan: [AnyObject] = []
    private var olay: Olay?
    private var deger: Deger?

    init() {
        guard let k = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else { return }
        func bul<T>(_ ad: String, _ t: T.Type) -> T? { dlsym(k, ad).map { unsafeBitCast($0, to: t) } }
        guard let olustur = bul("IOHIDEventSystemClientCreate", Olustur.self),
              let esle = bul("IOHIDEventSystemClientSetMatching", Esle.self),
              let servisler = bul("IOHIDEventSystemClientCopyServices", Servisler.self),
              let ozellik = bul("IOHIDServiceClientCopyProperty", Ozellik.self),
              let olay = bul("IOHIDServiceClientCopyEvent", Olay.self),
              let deger = bul("IOHIDEventGetFloatValue", Deger.self),
              let istemci = olustur(nil) else { return }
        self.olay = olay
        self.deger = deger
        tutulan.append(Unmanaged<AnyObject>.fromOpaque(istemci).takeRetainedValue())
        let filtre = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as NSDictionary
        _ = esle(istemci, Unmanaged.passUnretained(filtre).toOpaque())
        guard let ham = servisler(istemci) else { return }
        let liste = Unmanaged<NSArray>.fromOpaque(ham).takeRetainedValue()
        tutulan.append(liste)
        let anahtar = "Product" as NSString
        for s in liste {
            let nesne = s as AnyObject
            let p = Unmanaged.passUnretained(nesne).toOpaque()
            guard let adHam = ozellik(p, Unmanaged.passUnretained(anahtar).toOpaque()),
                  let ad = Unmanaged<AnyObject>.fromOpaque(adHam).takeRetainedValue() as? String else { continue }
            algilayicilar.append((ad, p))
        }
    }

    func oku() -> (cip: Double?, pil: Double?) {
        guard let olay, let deger else { return (nil, nil) }
        var cip: [Double] = [], pil: [Double] = []
        for a in algilayicilar {
            let cipMi = a.ad.contains("tdie"), pilMi = a.ad.contains("battery")
            guard cipMi || pilMi, let e = olay(a.servis, 15, 0, 0) else { continue }
            let v = deger(e, 15 << 16)
            Unmanaged<AnyObject>.fromOpaque(e).release()
            guard v > 5, v < 130 else { continue }
            if cipMi { cip.append(v) } else { pil.append(v) }
        }
        return (cip.max(), pil.max())
    }
}

// MARK: - Views

struct Cizgi: Shape {
    var degerler: [Double]
    var tavan: Double

    func path(in r: CGRect) -> Path {
        var p = Path()
        guard degerler.count > 1, tavan > 0 else { return p }
        let adim = r.width / 39
        let bas = r.maxX - adim * CGFloat(degerler.count - 1)
        for (i, v) in degerler.enumerated() {
            let n = CGPoint(x: bas + adim * CGFloat(i), y: r.maxY - r.height * CGFloat(min(v / tavan, 1)))
            if i == 0 { p.move(to: n) } else { p.addLine(to: n) }
        }
        return p
    }
}

struct SistemSekmesi: View {
    @ObservedObject var s: Sistem
    @ObservedObject var veri: VeriSayaci
    var ac: (Olcut) -> Void

    private static let gb = 1_073_741_824.0

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                kutu(.cpu, "cpu", L("İşlemci", "CPU"), s.cpu.map { Y(Int($0.rounded())) } ?? "…",
                     s.enCok.isEmpty ? " " : s.enCok, renk: uyari((s.cpu ?? 0) > 85)) {
                    Cizgi(degerler: s.cpuGecmis, tavan: 100).stroke(Color.cyan, style: cizgi)
                }
                kutu(.gpu, "square.stack.3d.up.fill", "GPU", s.gpu.map { Y(Int($0.rounded())) } ?? L("yok", "none"),
                     s.gpuBellek.map { Sistem.ondalik($0 / Self.gb) + L(" GB bellek", " GB memory") } ?? " ", renk: uyari((s.gpu ?? 0) > 90)) {
                    Cizgi(degerler: s.gpuGecmis, tavan: 100).stroke(Color.pink, style: cizgi)
                }
                kutu(.bellek, "memorychip", L("Bellek", "Memory"), Y(Int((s.ram / Sistem.ramToplam * 100).rounded())),
                     "\(Sistem.ondalik(s.ram / Self.gb)) / \(Int((Sistem.ramToplam / Self.gb).rounded())) GB",
                     renk: s.ramBaski >= 4 ? .red : uyari(s.ramBaski >= 2)) {
                    cubuk(s.ram / Sistem.ramToplam, .purple)
                }
                kutu(.enerji, "thermometer.medium", L("Sıcaklık", "Temperature"), s.sicaklik.map { "\(Int($0.rounded()))°" } ?? L("yok", "none"),
                     s.pilSicaklik.map { L("Pil \(Int($0.rounded()))°", "Battery \(Int($0.rounded()))°") } ?? " ",
                     renk: uyari((s.sicaklik ?? 0) > 95)) {
                    cubuk(((s.sicaklik ?? 20) - 20) / 90, .orange)
                }
            }
            HStack(spacing: 8) {
                kutu(.enerji, "bolt.fill", L("Enerji", "Energy"), s.watt.map { Sistem.ondalik($0) + " W" } ?? (s.prizde ? L("Prizde", "Plugged in") : "…"),
                     enerjiAlt, renk: .white) {
                    cubuk((s.watt ?? 0) / 35, .yellow)
                }
                kutu(.disk, "internaldrive", "Disk", L("\(Int(s.diskBos / 1e9)) GB boş", "\(Int(s.diskBos / 1e9)) GB free"),
                     Sistem.diskHizi(s.okuma, s.yazma),
                     renk: uyari(s.diskBos / s.diskToplam < 0.1)) {
                    cubuk(1 - s.diskBos / s.diskToplam, .gray)
                }
                    kutu(.ag, "network", veri.kayit.calisiyor ? L("Ağ, sayaç \(VeriSayaci.boyut(veri.kayit.toplam))", "Network, \(VeriSayaci.boyut(veri.kayit.toplam))") : L("Ağ", "Network"),
                         "↓ " + Sistem.hiz(s.indirme), "↑ " + Sistem.hiz(s.yukleme), renk: .white) {
                        Cizgi(degerler: s.agGecmis, tavan: max(s.agGecmis.max() ?? 0, 100_000)).stroke(Color.green, style: cizgi)
                    }
            }
        }
    }

    private var cizgi: StrokeStyle { StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round) }

    private func uyari(_ var_: Bool) -> Color { var_ ? .orange : .white }

    private var enerjiAlt: String {
        guard let d = s.kalanDakika else { return s.prizde ? L("Prizde", "Plugged in") : L("Pilde", "On battery") }
        let sure = d >= 60 ? L("\(d / 60) sa \(d % 60) dk", "\(d / 60) h \(d % 60) min") : L("\(d) dk", "\(d) min")
        return s.prizde ? L("Dolmasına \(sure)", "Full in \(sure)") : L("\(sure) kaldı", "\(sure) left")
    }

    private func cubuk(_ oran: Double, _ renk: Color) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16))
                Capsule().fill(renk).frame(width: g.size.width * CGFloat(min(max(oran, 0), 1)))
            }
            .frame(height: 4)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    private func kutu<G: View>(_ olcut: Olcut, _ ikon: String, _ ad: String, _ deger: String, _ alt: String, renk: Color,
                               @ViewBuilder grafik: () -> G) -> some View {
        let g = grafik()
        return Button { ac(olcut) } label: { HStack(alignment: .bottom, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Image(systemName: ikon).font(.system(size: 9))
                    Text(ad).font(.system(size: 10))
                }
                .foregroundColor(.white.opacity(0.6))
                Text(deger).font(.system(size: 16, weight: .semibold).monospacedDigit()).foregroundColor(renk)
                Text(alt).font(.system(size: 10).monospacedDigit()).truncationMode(.middle).foregroundColor(.white.opacity(0.6))
            }
            .lineLimit(1)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            g.frame(width: 36, height: 26).padding(.bottom, 3)
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.07)))
        .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("Hangi uygulama ne kadar kullanıyor", "See which apps are using it"))
    }
}
