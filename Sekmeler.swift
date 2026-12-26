import AppKit
import SwiftUI
import AVFoundation

private let soluk = Color.white.opacity(0.6)

struct Kart<Icerik: View>: View {
    @ViewBuilder var icerik: Icerik
    var body: some View {
        icerik
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.07)))
    }
}

struct Hap: View {
    var ad: String
    var dolu = false
    var eylem: () -> Void
    var body: some View {
        Button(action: eylem) {
            Text(ad)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 11)
                .frame(height: 25)
                .foregroundColor(dolu ? .black : .white)
                .background(Capsule().fill(Color.white.opacity(dolu ? 1 : 0.14)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

func sureYaz(_ sn: Double) -> String {
    let t = Int(sn.rounded(.up))
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
                     : String(format: "%d:%02d", t / 60, t % 60)
}

struct BugunSekmesi: View {
    @ObservedObject var takvim: Takvim
    @ObservedObject var sayac: Zamanlayici
    @ObservedObject var hava: Hava

    var body: some View {
        HStack(spacing: 10) {
            Kart { havaDurumu }.frame(width: 190)
            Kart { toplanti }
            Kart { zamanlayici }.frame(width: 196)
        }
        .onAppear { hava.yenile(izinSor: true) }
    }

    @ViewBuilder private var havaDurumu: some View {
        if let h = hava.durum {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Image(systemName: HavaDurumu.ikon(h.kod, h.gunduz)).symbolRenderingMode(.multicolor).font(.system(size: 24))
                    Text("\(h.derece)°").font(.system(size: 26, weight: .semibold))
                    Spacer(minLength: 0)
                    Button { if !hava.izinli { hava.konumAyarlariniAc() } } label: {
                        HStack(spacing: 3) {
                            Image(systemName: hava.izinli ? "location.fill" : "location.slash.fill").font(.system(size: 8))
                            Text(hava.yer.ad).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .foregroundColor(.white.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .help(hava.izinli ? "Bilgisayarının konumu" : "Konum izni yok, son bilinen yer gösteriliyor. Açmak için tıkla.")
                }
                Text("\(HavaDurumu.ad(h.kod)), hissedilen \(h.hissedilen)°").font(.system(size: 11)).foregroundColor(soluk).lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    ForEach(h.saatler) { s in
                        VStack(spacing: 2) {
                            Text(s.id).font(.system(size: 10)).foregroundColor(soluk)
                            Image(systemName: s.ikon).symbolRenderingMode(.multicolor).font(.system(size: 11)).frame(height: 14)
                            Text("\(s.derece)°").font(.system(size: 11, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .help("Veri: Open-Meteo.com")
        } else {
            Text("Hava durumu alınıyor").font(.system(size: 12)).foregroundColor(soluk)
        }
    }

    @ViewBuilder private var toplanti: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Günün planı").font(.system(size: 11)).foregroundColor(soluk)
            if !takvim.liste.isEmpty {
                ForEach(Array(takvim.liste.enumerated()), id: \.offset) { i, t in
                    HStack(spacing: 7) {
                        Text(SaatTarih.saat(t.basla))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        Text(t.baslik).font(.system(size: 12)).lineLimit(1)
                    }
                    .foregroundColor(i == 0 ? .white : .white.opacity(0.75))
                }
                Spacer(minLength: 0)
                if let u = takvim.siradaki?.baglanti { Hap(ad: "Katıl", dolu: true) { NSWorkspace.shared.open(u) } }
            } else if takvim.izinli {
                Text("24 saat içinde etkinlik yok").font(.system(size: 13))
                Spacer(minLength: 0)
            } else {
                Text("Takvimini görmem için izin gerekiyor").font(.system(size: 13)).lineLimit(2)
                Spacer(minLength: 0)
                Hap(ad: takvim.reddedildi ? "Ayarları aç" : "İzin ver", dolu: true) { takvim.izinIste() }
            }
        }
    }

    @ViewBuilder private var zamanlayici: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Zamanlayıcı").font(.system(size: 11)).foregroundColor(soluk)
            if sayac.kurulu {
                TimelineView(.periodic(from: .now, by: 1)) { t in
                    Text(sureYaz(sayac.kalan(t.date)))
                        .font(.system(size: 30, weight: .semibold).monospacedDigit())
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Hap(ad: sayac.calisiyor ? "Duraklat" : "Sürdür", dolu: true) { sayac.duraklatVeyaSurdur() }
                    Hap(ad: "İptal") { sayac.iptal() }
                }
            } else {
                Text("Kaç dakika?").font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    ForEach([5, 15, 25, 45], id: \.self) { dk in
                        Hap(ad: "\(dk)") { sayac.baslat(dakika: dk) }
                    }
                }
            }
        }
    }
}

struct PanoListesi: View {
    @ObservedObject var pano: Pano

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Son kopyalananlar").font(.system(size: 11)).foregroundColor(soluk)
                Spacer()
                if !pano.ogeler.isEmpty {
                    Button("Temizle") { pano.ogeler.removeAll() }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundColor(soluk)
                }
            }
            ScrollView {
                VStack(spacing: 5) { ForEach(pano.ogeler) { oge($0) } }
            }
        }
        .padding(11)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))
    }

    private func oge(_ o: PanoOgesi) -> some View {
        Button {
            pano.kopyala(o)
            pano.kopyalanan = o.id
        } label: {
            HStack {
                switch o.icerik {
                case .metin(let m):
                    Text(m.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120).replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: 12)).lineLimit(1)
                case .gorsel(let g):
                    Image(nsImage: g).resizable().scaledToFit().frame(height: 40)
                }
                Spacer(minLength: 0)
                if pano.kopyalanan == o.id { Image(systemName: "checkmark").font(.system(size: 10)).foregroundColor(.green) }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 28)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.09)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Yeniden kopyala")
    }
}

struct NotSekmesi: View {
    @ObservedObject var notlar: Notlar
    var kapat: () -> Void
    @FocusState private var odak: Bool

    var body: some View {
        VStack(spacing: 8) {
            TextField("Not yaz, Enter'a bas", text: $notlar.taslak)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($odak)
                .onSubmit {
                    notlar.ekle(notlar.taslak)
                    notlar.taslak = ""
                    odak = true
                }
                .onExitCommand(perform: kapat)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.12)))
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(notlar.liste.enumerated()), id: \.offset) { i, n in
                        HStack {
                            Text(n).font(.system(size: 13)).lineLimit(1)
                            Spacer()
                            Button { notlar.sil(i) } label: {
                                Image(systemName: "xmark").font(.system(size: 10)).foregroundColor(soluk)
                                    .frame(width: 24, height: 24).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityLabel("Notu sil")
                        }
                        .padding(.leading, 12)
                    }
                }
            }
        }
        .onChange(of: notlar.odakIste) { _, _ in odak = true }
    }
}

struct AynaSekmesi: View {
    @ObservedObject var kamera: KameraIzni
    private var izin: AVAuthorizationStatus { kamera.hal }

    var body: some View {
        Group {
            if izin == .authorized {
                Kamera()
                    .frame(width: 216)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .frame(maxWidth: .infinity)
            } else {
                Kart {
                    VStack(spacing: 10) {
                        Text("Ayna için kamera izni gerekiyor").font(.system(size: 13))
                        Hap(ad: izin == .notDetermined ? "İzin ver" : "Ayarları aç", dolu: true, eylem: iste)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func iste() {
        if izin == .notDetermined {
            NSApp.activate(ignoringOtherApps: true)
            AVCaptureDevice.requestAccess(for: .video) { _ in
                Task { @MainActor in kamera.yenile() }
            }
        } else if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(u)
        }
    }
}
