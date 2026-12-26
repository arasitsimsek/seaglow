import AppKit
import SwiftUI

/// macOS's own battery service (same setting as System Settings > Battery). Undocumented: the feature hides if it is missing.
/// Calls wait for a reply, so never use it on the main thread.
final class PilServisi {
    private typealias Hata = AutoreleasingUnsafeMutablePointer<NSError?>
    private let istemci: NSObject?

    init() {
        guard dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_LAZY) != nil,
              let k = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type,
              let ham = k.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject,
              ham.responds(to: NSSelectorFromString("initWithClientName:"))
        else { istemci = nil; return }
        istemci = ham.perform(NSSelectorFromString("initWithClientName:"), with: "Centik")?.takeUnretainedValue() as? NSObject
    }

    private func bul<T>(_ ad: String, _ t: T.Type) -> (NSObject, Selector, T)? {
        let s = NSSelectorFromString(ad)
        guard let i = istemci, i.responds(to: s) else { return nil }
        return (i, s, unsafeBitCast(i.method(for: s), to: t))
    }

    var destekli: Bool {
        guard let (i, s, f) = bul("isMCLSupported", (@convention(c) (NSObject, Selector) -> Bool).self) else { return false }
        return f(i, s)
    }

    var secenekler: [Int] {
        guard let (i, s, f) = bul("availableChargeLimitsWithError:", (@convention(c) (NSObject, Selector, Hata) -> Unmanaged<AnyObject>?).self) else { return [] }
        var e: NSError?
        return (f(i, s, &e)?.takeUnretainedValue() as? [NSNumber])?.map(\.intValue).sorted() ?? []
    }

    var sinir: Int? {
        guard let (i, s, f) = bul("getMCLLimitWithError:", (@convention(c) (NSObject, Selector, Hata) -> UInt8).self) else { return nil }
        var e: NSError?
        let v = f(i, s, &e)
        return e == nil && v > 0 ? Int(v) : nil
    }

    /// 1: on. Any other value means the limit is off or paused.
    var acik: Bool {
        guard let (i, s, f) = bul("isMCLCurrentlyEnabled:", (@convention(c) (NSObject, Selector, Hata) -> UInt).self) else { return false }
        var e: NSError?
        return f(i, s, &e) == 1 && e == nil
    }

    private func calistir(_ ad: String) -> Bool {
        guard let (i, s, f) = bul(ad, (@convention(c) (NSObject, Selector, Hata) -> Bool).self) else { return false }
        var e: NSError?
        return f(i, s, &e) && e == nil
    }

    /// Writes the limit, then reads it back to confirm that it changed.
    func sinirYaz(_ n: Int) -> Bool {
        guard secenekler.contains(n), let (i, s, f) = bul("setMCLLimit:error:", (@convention(c) (NSObject, Selector, UInt8, Hata) -> Bool).self) else { return false }
        if !acik { _ = calistir("enableMCL:") }
        var e: NSError?
        return f(i, s, UInt8(n), &e) && e == nil && sinir == n
    }

    func birKezDoldur() -> Bool { calistir("temporarilyDisableMCL:") }
    func sinirAc() -> Bool { calistir("enableMCL:") && acik }
}

@MainActor
final class PilAyar: ObservableObject {
    @Published var destekli = false
    @Published var secenekler: [Int] = []
    @Published var sinir: Int?
    @Published var sinirAcik = false
    @Published var dusukGuc = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Published var saglik = ""
    @Published var bekliyor = false
    @Published var hata = ""
    private let sira = DispatchQueue(label: "ada.pil")

    func basla() {
        NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.dusukGuc = ProcessInfo.processInfo.isLowPowerModeEnabled } }
    }

    func yenile() {
        guard !Ornek.acik else { return }
        dusukGuc = ProcessInfo.processInfo.isLowPowerModeEnabled
        hata = ""
        islem { _ in true }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let v = komutCiktisi("/usr/sbin/system_profiler", ["SPPowerDataType", "-json"]) ?? Data()
            let s = Self.saglikYazi(v)
            Task { @MainActor in self?.saglik = s }
        }
    }

    nonisolated static func saglikYazi(_ json: Data) -> String {
        guard let k = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let l = k["SPPowerDataType"] as? [[String: Any]],
              let s = l.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first else { return "" }
        let kap = (s["sppower_battery_health_maximum_capacity"] as? String)
            .map { $0.filter(\.isNumber) }.map { L("Sağlık %\($0)", "Health \($0)%") }
        let don = (s["sppower_battery_cycle_count"] as? Int).map { L("\($0) döngü", "\($0) cycles") }
        return [kap, don].compactMap { $0 }.joined(separator: ", ")
    }

    private func islem(_ is_: @escaping (PilServisi) -> Bool) {
        bekliyor = true
        sira.async { [weak self] in
            let s = PilServisiKutusu.ortak
            let oldu = is_(s)
            let d = s.destekli
            let (l, n, a) = d ? (s.secenekler, s.sinir, s.acik) : ([], nil, false)
            Task { @MainActor in
                guard let self else { return }
                self.bekliyor = false
                (self.destekli, self.secenekler, self.sinir, self.sinirAcik) = (d, l, n, a)
                self.hata = oldu ? "" : L("macOS bu değişikliği kabul etmedi", "macOS did not accept this")
            }
        }
    }

    func sinirSec(_ n: Int) { islem { $0.sinirYaz(n) } }
    func birKezDoldur() { islem { $0.birKezDoldur() } }
    func sinirAc() { islem { $0.sinirAc() } }

    /// macOS requires administrator approval. It asks for the password or Touch ID in its own window.
    func dusukGucDegistir() {
        let n = dusukGuc ? 0 : 1
        let istem = n == 1 ? L("Dinamik Ada, Düşük Güç Modu'nu açmak istiyor.", "Dynamic Island wants to turn on Low Power Mode.")
                           : L("Dinamik Ada, Düşük Güç Modu'nu kapatmak istiyor.", "Dynamic Island wants to turn off Low Power Mode.")
        Betik.calistir("do shell script \"/usr/bin/pmset -a lowpowermode \(n)\" with prompt \"\(istem)\" with administrator privileges") { [weak self] _ in
            self?.dusukGuc = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    func ayarlariAc() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") { NSWorkspace.shared.open(u) }
    }
}

enum PilServisiKutusu { static let ortak = PilServisi() }

struct PilSekmesi: View {
    @ObservedObject var d: Durum
    @ObservedObject var p: PilAyar
    var enerjiListesi: () -> Void
    private var soluk: Color { Stil.soluk }

    var body: some View {
        HStack(spacing: Stil.bosluk) {
            Kart {
                VStack(alignment: .leading, spacing: 4) {
                    Text(d.sarjda ? L("Güç adaptörü", "Power adapter") : L("Pil", "Battery")).font(.system(size: 11)).foregroundColor(soluk)
                    HStack(spacing: 6) {
                        Text(Y(d.pil)).font(.system(size: 32, weight: .semibold).monospacedDigit())
                        if d.doluyor { Image(systemName: "bolt.fill").font(.system(size: 16)).foregroundColor(.green) }
                    }
                    Text(hal).font(.system(size: 12)).lineLimit(2)
                    Spacer(minLength: 0)
                    Text(p.saglik).font(.system(size: 11)).foregroundColor(soluk).lineLimit(1)
                }
            }
            .frame(width: 160)
            Kart {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L("Şarj sınırı", "Charge limit")).font(.system(size: 11)).foregroundColor(soluk)
                        Spacer()
                        Text(p.hata).font(.system(size: 11)).foregroundColor(.orange)
                    }
                    if p.destekli {
                        HStack(spacing: 6) {
                            ForEach(p.secenekler, id: \.self) { n in
                                Button { p.sinirSec(n) } label: {
                                    let secili = p.sinirAcik ? p.sinir == n : n == 100
                                    Text(Y(n)).font(.system(size: 12, weight: .semibold))
                                        .frame(maxWidth: .infinity, minHeight: 28)
                                        .foregroundColor(secili ? .black : .white)
                                        .background(Capsule().fill(secili ? Color.white : Stil.dugme))
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L("Şarj sınırı yüzde \(n)", "Charge limit \(n) percent"))
                                .accessibilityAddTraits((p.sinirAcik ? p.sinir == n : n == 100) ? .isSelected : [])
                            }
                        }
                        Spacer(minLength: 0)
                        if p.sinirAcik, let s = p.sinir, s < 100 {
                            Hap(ad: L("Bu seferlik %100 doldur", "Charge to 100% this time")) { p.birKezDoldur() }
                        } else if !p.sinirAcik, let s = p.sinir, s < 100 {
                            Hap(ad: L("%\(s) sınırına dön", "Back to the \(s)% limit"), dolu: true) { p.sinirAc() }
                        }
                    } else {
                        Text(p.bekliyor ? L("Okunuyor", "Reading") : L("Bu Mac'te şarj sınırı okunamadı", "Charge limit is not available on this Mac")).font(.system(size: 13))
                        Spacer(minLength: 0)
                    }
                }
                .opacity(p.bekliyor && p.destekli ? 0.6 : 1)
            }
            VStack(spacing: Stil.bosluk) {
                satir("leaf.fill", L("Düşük güç", "Low Power"), p.dusukGuc ? L("Açık", "On") : L("Kapalı", "Off"), p.dusukGuc) { p.dusukGucDegistir() }
                satir("bolt.fill", L("Enerji kullanan", "Energy use"), nil, false, eylem: enerjiListesi)
                satir("gearshape.fill", L("Sistem Ayarları", "System Settings"), nil, false) { p.ayarlariAc() }
            }
            .frame(width: 178)
        }
        .onAppear { p.yenile(); d.pilOku() }
    }

    private var hal: String {
        let sure = d.pilKalan.map { $0 >= 60 ? L("\($0 / 60) sa \($0 % 60) dk", "\($0 / 60) h \($0 % 60) min") : L("\($0) dk", "\($0) min") }
        if !d.sarjda { return sure.map { L("\($0) kaldı", "\($0) left") } ?? L("Kalan süre hesaplanıyor", "Estimating time left") }
        if d.doluyor { return sure.map { L("Dolmasına \($0)", "Full in \($0)") } ?? L("Şarj oluyor", "Charging") }
        if d.pil >= 100 { return L("Tam dolu", "Fully charged") }
        if p.sinirAcik, let s = p.sinir, s < 100, d.pil >= s - 1 { return L("%\(s) sınırında bekliyor", "Holding at the \(s)% limit") }
        return L("Şarj olmuyor", "Not charging")
    }

    private func satir(_ ikon: String, _ ad: String, _ sag: String?, _ acik: Bool, eylem: @escaping () -> Void) -> some View {
        Button(action: eylem) {
            HStack(spacing: 8) {
                Image(systemName: ikon).font(.system(size: 12)).frame(width: 16)
                Text(ad).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                if let sag { Text(sag).font(.system(size: 11)).opacity(0.7) }
                else { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).opacity(0.5) }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundColor(acik ? .black : .white)
            .zemin(Stil.kose, acik ? Stil.etkin : Stil.yuzey)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
