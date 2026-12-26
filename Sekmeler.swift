import AppKit
import SwiftUI
import AVFoundation

private var soluk: Color { Stil.soluk }

struct Kart<Icerik: View>: View {
    @ViewBuilder var icerik: Icerik
    var body: some View {
        icerik
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .zemin()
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
                .background(Capsule().fill(dolu ? Color.white : Stil.dugme))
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
        HStack(spacing: Stil.bosluk) {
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
                    .help(hava.izinli ? L("Bilgisayarının konumu", "Your Mac's location") : L("Konum izni yok, son bilinen yer gösteriliyor. Açmak için tıkla.", "No location access, showing the last known place. Click to turn on."))
                }
                Text(hava.hata ? L("Yenilenemedi, \(hava.alindi.map(SaatTarih.saat) ?? "eski") verisi", "Not updated since \(hava.alindi.map(SaatTarih.saat) ?? "earlier")")
                     : L("\(HavaDurumu.ad(h.kod)), hissedilen \(h.hissedilen)°", "\(HavaDurumu.ad(h.kod)), feels like \(h.hissedilen)°")).font(.system(size: 11)).foregroundColor(hava.hata ? .orange : soluk).lineLimit(1)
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
            .help(L("Veri: Open-Meteo.com", "Data: Open-Meteo.com"))
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(hava.hata ? L("Hava durumu alınamadı", "Could not load the weather") : L("Hava durumu alınıyor", "Loading the weather")).font(.system(size: 12)).foregroundColor(soluk)
                if hava.hata { Hap(ad: L("Yeniden dene", "Try again")) { hava.yenidenDene() } }
            }
        }
    }

    /// The card has room for three lines above the Join button.
    private var sigan: Int { !takvim.tumGun.isEmpty && takvim.siradaki?.baglanti != nil ? 2 : 3 }

    @ViewBuilder private var toplanti: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Sıradaki 24 saat", "Next 24 hours")).font(.system(size: 11)).foregroundColor(soluk)
            if let t = takvim.tumGun.first {
                Text(L("Tüm gün: \(t)", "All day: \(t)") + (takvim.tumGun.count > 1 ? " +\(takvim.tumGun.count - 1)" : "")).font(.system(size: 11)).foregroundColor(soluk).lineLimit(1)
            }
            if !takvim.liste.isEmpty {
                ForEach(Array(takvim.liste.prefix(sigan).enumerated()), id: \.offset) { i, t in
                    HStack(spacing: 7) {
                        Text((Calendar.current.isDateInToday(t.basla) || t.basla < Date() ? "" : L("Yarın ", "Tomorrow ")) + SaatTarih.saat(t.basla))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        Text(t.baslik).font(.system(size: 12)).lineLimit(1)
                    }
                    .foregroundColor(i == 0 ? .white : .white.opacity(0.75))
                }
                Spacer(minLength: 0)
                if let u = takvim.siradaki?.baglanti { Hap(ad: L("Katıl", "Join"), dolu: true) { NSWorkspace.shared.open(u) } }
            } else if takvim.izinli {
                Text(L("24 saat içinde etkinlik yok", "No events in the next 24 hours")).font(.system(size: 13))
                Spacer(minLength: 0)
            } else {
                Text(L("Takvim izni gerekiyor", "Calendar access needed")).font(.system(size: 13)).lineLimit(2)
                Spacer(minLength: 0)
                Hap(ad: takvim.reddedildi ? L("Ayarları aç", "Open Settings") : L("İzin ver", "Allow"), dolu: true) { takvim.izinIste() }
            }
        }
    }

    @ViewBuilder private var zamanlayici: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L("Zamanlayıcı", "Timer")).font(.system(size: 11)).foregroundColor(soluk)
            if sayac.kurulu {
                TimelineView(.periodic(from: .now, by: 1)) { t in
                    Text(sureYaz(sayac.kalan(t.date)))
                        .font(.system(size: 30, weight: .semibold).monospacedDigit())
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Hap(ad: sayac.calisiyor ? L("Duraklat", "Pause") : L("Sürdür", "Resume"), dolu: true) { sayac.duraklatVeyaSurdur() }
                    Hap(ad: L("İptal", "Cancel")) { sayac.iptal() }
                }
            } else {
                Text(L("Kaç dakika?", "How many minutes?")).font(.system(size: 15, weight: .semibold))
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
                Text(L("Son kopyalananlar", "Recently copied")).font(.system(size: 11)).foregroundColor(soluk)
                Spacer()
                if !pano.ogeler.isEmpty {
                    Button { pano.temizle() } label: {
                        Text(pano.temizleOnay ? L("Emin misin?", "Are you sure?") : L("Temizle", "Clear")).font(.system(size: 11))
                            .foregroundColor(pano.temizleOnay ? .white : soluk)
                            .padding(.horizontal, 8).frame(height: 24)
                            .background(Capsule().fill(pano.temizleOnay ? Stil.uyari : Color.clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            ScrollView {
                VStack(spacing: 6) { ForEach(pano.ogeler) { oge($0) } }
            }
        }
        .padding(11)
        .frame(maxHeight: .infinity)
        .zemin()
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
            .zemin(Stil.icKose)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("Yeniden kopyala", "Copy again"))
    }
}

struct NotSekmesi: View {
    @ObservedObject var notlar: Notlar
    var kapat: () -> Void
    @FocusState private var odak: Bool

    var body: some View {
        Group {
            if let n = notlar.okunan { tamNot(n) } else { yazmaVeListe }
        }
        .onChange(of: notlar.odakIste) { _, _ in odak = true }
    }

    private func tamNot(_ n: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Hap(ad: L("Geri", "Back")) { notlar.okunan = nil }
                Spacer()
                Hap(ad: notlar.kopyalanan == n ? L("Kopyalandı", "Copied") : L("Kopyala", "Copy"), dolu: true) { notlar.kopyala(n) }
            }
            ScrollView {
                Text(n).font(.system(size: 13)).lineSpacing(2).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity)
        .zemin()
    }

    private var yazmaVeListe: some View {
        VStack(spacing: 8) {
            TextField(L("Not yaz, Enter'a bas", "Type a note, press Return"), text: $notlar.taslak)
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
                .zemin(Stil.icKose)
            ScrollView {
                VStack(spacing: 0) {
                    if notlar.silinen != nil {
                        HStack {
                            Text(L("Not silindi", "Note deleted")).font(.system(size: 12)).foregroundColor(soluk)
                            Spacer()
                            Hap(ad: L("Geri al", "Undo")) { notlar.geriAl() }
                        }
                        .padding(.leading, 12).padding(.bottom, 4)
                    } else if notlar.liste.isEmpty {
                        Text(L("Yazdığın notlar burada durur", "Your notes appear here")).font(.system(size: 12)).foregroundColor(soluk).padding(.top, 14)
                    }
                    ForEach(Array(notlar.liste.enumerated()), id: \.offset) { i, n in
                        HStack {
                            Button { notlar.okunan = n } label: {
                                Text(n.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 13)).lineLimit(1)
                                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help(L("Notun tamamını aç", "Open the full note"))
                            Button { notlar.kopyala(n) } label: {
                                Image(systemName: notlar.kopyalanan == n ? "checkmark" : "doc.on.doc").font(.system(size: 10))
                                    .foregroundColor(notlar.kopyalanan == n ? .green : soluk)
                                    .frame(width: 24, height: 24).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help(L("Kopyala", "Copy")).accessibilityLabel(L("Notu kopyala", "Copy note"))
                            Button { notlar.sil(i) } label: {
                                Image(systemName: "xmark").font(.system(size: 10)).foregroundColor(soluk)
                                    .frame(width: 24, height: 24).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityLabel(L("Notu sil", "Delete note"))
                        }
                        .padding(.leading, 12)
                    }
                }
            }
        }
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
                    .clipShape(RoundedRectangle(cornerRadius: Stil.kose, style: .continuous))
                    .frame(maxWidth: .infinity)
            } else {
                Kart {
                    VStack(spacing: 10) {
                        Text(L("Ayna için kamera izni gerekiyor", "The mirror needs camera access")).font(.system(size: 13))
                        Hap(ad: izin == .notDetermined ? L("İzin ver", "Allow") : L("Ayarları aç", "Open Settings"), dolu: true, eylem: iste)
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
