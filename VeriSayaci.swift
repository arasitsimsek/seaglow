import AppKit
import SwiftUI

/// Internet usage counter. Remembers its total when the app or the Mac restarts.
struct VeriKaydi: Codable, Equatable {
    struct Kart: Codable, Equatable { var gelen: UInt32; var giden: UInt32 }
    var calisiyor = false
    var baslangic: Date?
    var indirilen: Double = 0
    var yuklenen: Double = 0
    var son: [String: Kart] = [:]     // last counters of the network interfaces
    var acilis = 0                    // boot time, the counters restart with every boot

    var toplam: Double { indirilen + yuklenen }

    /// The interface counter is 32 bit and wraps at 4 GB. A drop to a small value means the interface was reset.
    static func fark(_ eski: UInt32, _ yeni: UInt32) -> Double {
        if yeni >= eski { return Double(yeni - eski) }
        return eski > 3_000_000_000 && yeni < 1_300_000_000 ? Double(yeni &- eski) : Double(yeni)
    }

    mutating func isle(_ yeni: [String: Kart], acilis a: Int) {
        // Clock corrections can shift the boot time by a few seconds.
        let ayniAcilis = abs(a - acilis) < 60
        for (ad, k) in yeni {
            if let e = son[ad], ayniAcilis {
                indirilen += Self.fark(e.gelen, k.gelen)
                yuklenen += Self.fark(e.giden, k.giden)
            }
            son[ad] = k
        }
        acilis = a
    }
}

@MainActor
final class VeriSayaci: ObservableObject {
    @Published private(set) var kayit: VeriKaydi
    @Published var sifirlaOnay = false
    private let anahtar: String?
    private var tik = 0

    init(anahtar: String? = "veriSayaci") {
        self.anahtar = anahtar
        kayit = anahtar.flatMap { UserDefaults.standard.data(forKey: $0) }
            .flatMap { try? JSONDecoder().decode(VeriKaydi.self, from: $0) } ?? VeriKaydi()
    }

    nonisolated static func acilis() -> Int {
        var t = timeval()
        var boy = MemoryLayout<timeval>.size
        return sysctlbyname("kern.boottime", &t, &boy, nil, 0) == 0 ? t.tv_sec : 0
    }

    private static func oku() -> [String: VeriKaydi.Kart] {
        Sistem.agSayaclari().mapValues { .init(gelen: $0.0, giden: $0.1) }
    }

    /// Called every second, works only while measuring.
    func olc() {
        guard kayit.calisiyor else { return }
        kayit.isle(Self.oku(), acilis: Self.acilis())
        tik += 1
        if tik % 10 == 0 { kaydet() }
    }

    func baslatVeyaDuraklat() {
        if kayit.calisiyor {
            olc()
            kayit.calisiyor = false
        } else {
            kayit.calisiyor = true
            if kayit.baslangic == nil { kayit.baslangic = Date() }
            kayit.son = Self.oku()        // usage during the pause does not count
            kayit.acilis = Self.acilis()
        }
        kaydet()
    }

    /// The first press asks, the second resets. If measuring, it continues from zero.
    func sifirla() {
        guard sifirlaOnay else {
            sifirlaOnay = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.sifirlaOnay = false }
            return
        }
        sifirlaOnay = false
        let acik = kayit.calisiyor
        kayit = VeriKaydi()
        if acik { baslatVeyaDuraklat() } else { kaydet() }
    }

    private func kaydet() {
        guard let anahtar, let v = try? JSONEncoder().encode(kayit) else { return }
        UserDefaults.standard.set(v, forKey: anahtar)
    }

    func ornek() {
        kayit = VeriKaydi(calisiyor: true, baslangic: Date().addingTimeInterval(-7200), indirilen: 1_240_000_000, yuklenen: 86_000_000)
    }

    nonisolated static func boyut(_ b: Double) -> String {
        let y = Dil.yerel
        if b >= 1e9 { return String(format: "%.2f GB", locale: y, b / 1e9) }
        if b >= 1e6 { return String(format: b < 1e7 ? "%.1f MB" : "%.0f MB", locale: y, b / 1e6) }
        return "\(Int(b / 1000)) KB"
    }
}

struct VeriSayaciGorunumu: View {
    @ObservedObject var v: VeriSayaci
    @ObservedObject var s: Sistem

    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle().fill(v.kayit.calisiyor ? Color.green : Color.white.opacity(0.35)).frame(width: 7, height: 7)
                    Text(durum).font(.system(size: 11)).foregroundColor(.white.opacity(0.6))
                }
                Text(VeriSayaci.boyut(v.kayit.toplam)).font(.system(size: 36, weight: .semibold).monospacedDigit())
                Text(v.kayit.calisiyor ? L("Şu an ↓ \(Sistem.hiz(s.indirme))  ↑ \(Sistem.hiz(s.yukleme))", "Now ↓ \(Sistem.hiz(s.indirme))  ↑ \(Sistem.hiz(s.yukleme))") : L("Bu Mac'in internet kullanımı", "This Mac's internet usage"))
                    .font(.system(size: 11).monospacedDigit()).foregroundColor(.white.opacity(0.6))
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 12) {
                satir(L("İndirilen", "Downloaded"), v.kayit.indirilen)
                satir(L("Yüklenen", "Uploaded"), v.kayit.yuklenen)
            }
            .frame(width: 96, alignment: .leading)
            VStack(spacing: 8) {
                dugme(v.kayit.calisiyor ? L("Duraklat", "Pause") : v.kayit.baslangic == nil ? L("Ölçmeye başla", "Start") : L("Sürdür", "Resume"),
                      zemin: v.kayit.calisiyor ? Color.white.opacity(0.16) : .white, yazi: v.kayit.calisiyor ? .white : .black) {
                    v.baslatVeyaDuraklat()
                }
                if v.kayit.baslangic != nil {
                    dugme(v.sifirlaOnay ? L("Emin misin?", "Are you sure?") : L("Sıfırla", "Reset"),
                          zemin: v.sifirlaOnay ? .red : Color.white.opacity(0.1), yazi: .white) { v.sifirla() }
                }
            }
            .frame(width: 124)
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))
    }

    private var durum: String {
        guard let b = v.kayit.baslangic else { return L("Ölçüm kapalı", "Not measuring") }
        let bas = "\(SaatTarih.tarih(b)) \(SaatTarih.saat(b))"
        return v.kayit.calisiyor ? L("Ölçülüyor, başlangıç \(bas)", "Measuring since \(bas)") : L("Duraklatıldı, başlangıç \(bas)", "Paused, started \(bas)")
    }

    private func satir(_ ad: String, _ b: Double) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(ad).font(.system(size: 11)).foregroundColor(.white.opacity(0.6))
            Text(VeriSayaci.boyut(b)).font(.system(size: 15, weight: .semibold).monospacedDigit()).lineLimit(1)
        }
    }

    private func dugme(_ ad: String, zemin: Color, yazi: Color, _ eylem: @escaping () -> Void) -> some View {
        Button(action: eylem) {
            Text(ad).font(.system(size: 12, weight: .semibold)).foregroundColor(yazi)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(Capsule().fill(zemin)).contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
