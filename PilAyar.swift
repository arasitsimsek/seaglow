import AppKit
import SwiftUI

/// macOS'in kendi pil servisi (Sistem Ayarları > Pil ile aynı ayar). Açık bir arayüz değil, bulunamazsa özellik gizlenir.
/// Çağrılar yanıt bekler, ana iş parçacığında kullanılmaz.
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

    /// 1: açık. Diğer değerlerde sınır kapalı ya da geçici olarak askıda.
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

    /// Sınırı yazar ve geri okuyup gerçekten değiştiğini doğrular.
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
    private let sira = DispatchQueue(label: "centik.pil")

    func basla() {
        NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.dusukGuc = ProcessInfo.processInfo.isLowPowerModeEnabled } }
    }

    func yenile() {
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
        let kap = (s["sppower_battery_health_maximum_capacity"] as? String).map { "Sağlık %" + $0.filter(\.isNumber) }
        let don = (s["sppower_battery_cycle_count"] as? Int).map { "\($0) döngü" }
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
                self.hata = oldu ? "" : "macOS bu değişikliği kabul etmedi"
            }
        }
    }

    func sinirSec(_ n: Int) { islem { $0.sinirYaz(n) } }
    func birKezDoldur() { islem { $0.birKezDoldur() } }
    func sinirAc() { islem { $0.sinirAc() } }

    /// macOS bunu yönetici onayına bağlıyor, şifre ya da Touch ID'yi macOS kendi penceresinde sorar.
    func dusukGucDegistir() {
        let n = dusukGuc ? 0 : 1
        Betik.calistir("do shell script \"/usr/bin/pmset -a lowpowermode \(n)\" with prompt \"Çentik, Düşük Güç Modu'nu \(n == 1 ? "açmak" : "kapatmak") istiyor.\" with administrator privileges") { [weak self] _ in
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
    private let soluk = Color.white.opacity(0.6)

    var body: some View {
        HStack(spacing: 10) {
            Kart {
                VStack(alignment: .leading, spacing: 4) {
                    Text(d.sarjda ? "Güç adaptörü" : "Pil").font(.system(size: 11)).foregroundColor(soluk)
                    HStack(spacing: 6) {
                        Text("%\(d.pil)").font(.system(size: 32, weight: .semibold).monospacedDigit())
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
                        Text("Şarj sınırı").font(.system(size: 11)).foregroundColor(soluk)
                        Spacer()
                        Text(p.hata).font(.system(size: 11)).foregroundColor(.orange)
                    }
                    if p.destekli {
                        HStack(spacing: 5) {
                            ForEach(p.secenekler, id: \.self) { n in
                                Button { p.sinirSec(n) } label: {
                                    let secili = p.sinirAcik ? p.sinir == n : n == 100
                                    Text("%\(n)").font(.system(size: 12, weight: .semibold))
                                        .frame(maxWidth: .infinity, minHeight: 28)
                                        .foregroundColor(secili ? .black : .white)
                                        .background(Capsule().fill(Color.white.opacity(secili ? 1 : 0.14)))
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Spacer(minLength: 0)
                        if p.sinirAcik, let s = p.sinir, s < 100 {
                            Hap(ad: "Bu seferlik %100 doldur") { p.birKezDoldur() }
                        } else if !p.sinirAcik, let s = p.sinir, s < 100 {
                            Hap(ad: "%\(s) sınırına dön", dolu: true) { p.sinirAc() }
                        }
                    } else {
                        Text(p.bekliyor ? "Okunuyor" : "Bu Mac'te şarj sınırı okunamadı").font(.system(size: 13))
                        Spacer(minLength: 0)
                    }
                }
                .opacity(p.bekliyor && p.destekli ? 0.6 : 1)
            }
            VStack(spacing: 7) {
                satir("leaf.fill", "Düşük güç", p.dusukGuc ? "Açık" : "Kapalı", p.dusukGuc) { p.dusukGucDegistir() }
                satir("bolt.fill", "Kim yiyor", nil, false, eylem: enerjiListesi)
                satir("gearshape.fill", "Pil ayarları", nil, false) { p.ayarlariAc() }
            }
            .frame(width: 178)
        }
        .onAppear { p.yenile(); d.pilOku() }
    }

    private var hal: String {
        let sure = d.pilKalan.map { $0 >= 60 ? "\($0 / 60) sa \($0 % 60) dk" : "\($0) dk" }
        if !d.sarjda { return sure.map { "\($0) kaldı" } ?? "Kalan süre hesaplanıyor" }
        if d.doluyor { return sure.map { "Dolmasına \($0)" } ?? "Şarj oluyor" }
        if d.pil >= 100 { return "Tam dolu" }
        if p.sinirAcik, let s = p.sinir, s < 100, d.pil >= s - 1 { return "%\(s) sınırında bekliyor" }
        return "Şarj olmuyor"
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
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(acik ? Color.yellow : Color.white.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
