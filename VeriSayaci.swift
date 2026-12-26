import AppKit
import SwiftUI

/// İnternet kullanım sayacı. Uygulama ya da Mac kapansa da kaldığı yeri hatırlar.
struct VeriKaydi: Codable, Equatable {
    struct Kart: Codable, Equatable { var gelen: UInt32; var giden: UInt32 }
    var calisiyor = false
    var baslangic: Date?
    var indirilen: Double = 0
    var yuklenen: Double = 0
    var son: [String: Kart] = [:]     // ağ kartlarının son sayaçları
    var acilis = 0                    // Mac'in açılış anı, sayaçlar her açılışta sıfırlanır

    var toplam: Double { indirilen + yuklenen }

    /// Kart sayacı 32 bit: 4 GB'ta başa döner. Küçük bir değere düştüyse kart sıfırlanmıştır.
    static func fark(_ eski: UInt32, _ yeni: UInt32) -> Double {
        if yeni >= eski { return Double(yeni - eski) }
        return eski > 3_000_000_000 && yeni < 1_300_000_000 ? Double(yeni &- eski) : Double(yeni)
    }

    mutating func isle(_ yeni: [String: Kart], acilis a: Int) {
        // Açılış anı saat düzeltmeleriyle birkaç saniye oynayabilir.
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

    /// Saniyede bir çağrılır, yalnızca ölçüm açıkken iş yapar.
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
            kayit.son = Self.oku()        // duraktaki kullanım sayılmaz
            kayit.acilis = Self.acilis()
        }
        kaydet()
    }

    /// İlk basış onay ister, ikincisi sıfırlar. Ölçüm açıksa sıfırdan devam eder.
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
        let tr = Locale(identifier: "tr_TR")
        if b >= 1e9 { return String(format: "%.2f GB", locale: tr, b / 1e9) }
        if b >= 1e6 { return String(format: b < 1e7 ? "%.1f MB" : "%.0f MB", locale: tr, b / 1e6) }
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
                Text(v.kayit.calisiyor ? "Şu an ↓ \(Sistem.hiz(s.indirme))  ↑ \(Sistem.hiz(s.yukleme))" : "Bu Mac'in internet kullanımı")
                    .font(.system(size: 11).monospacedDigit()).foregroundColor(.white.opacity(0.6))
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 12) {
                satir("İndirilen", v.kayit.indirilen)
                satir("Yüklenen", v.kayit.yuklenen)
            }
            .frame(width: 96, alignment: .leading)
            VStack(spacing: 8) {
                dugme(v.kayit.calisiyor ? "Duraklat" : v.kayit.baslangic == nil ? "Ölçmeye başla" : "Sürdür",
                      zemin: v.kayit.calisiyor ? Color.white.opacity(0.16) : .white, yazi: v.kayit.calisiyor ? .white : .black) {
                    v.baslatVeyaDuraklat()
                }
                if v.kayit.baslangic != nil {
                    dugme(v.sifirlaOnay ? "Emin misin?" : "Sıfırla",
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
        guard let b = v.kayit.baslangic else { return "Ölçüm kapalı" }
        let bas = "\(SaatTarih.tarih(b)) \(SaatTarih.saat(b))"
        return v.kayit.calisiyor ? "Ölçülüyor, başlangıç \(bas)" : "Duraklatıldı, başlangıç \(bas)"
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
