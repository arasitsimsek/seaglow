import AppKit
import SwiftUI
import IOKit.ps
import Combine
import UniformTypeIdentifiers

// MARK: - Settings

enum Ayar {
    static var azHareket: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// A short fade instead of a spring when Reduce Motion is on.
    static var hareket: Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? .easeOut(duration: 0.15) : .spring(response: sure, dampingFraction: 0.8)
    }
    static let acikBoyut = CGSize(width: 700, height: 204)
    static let sure: Double = 0.42          // open and close animation, in seconds
}

// MARK: - State

enum Sekme { case muzik, bugun, raf, not, araclar, ayna, sistem, claude, pil, ayarlar }

/// Short-lived indicator for sound, brightness, charging and headphones.
struct Gosterge: Equatable {
    var ikon: String
    var metin = ""
    var ek = ""
    var oran: Double?
    var renk = Color.white
}

/// What the closed notch shows. The order is the priority.
enum Canli: Equatable {
    case gosterge, toplanti, sayac, indirme, muzik, bos

    /// Width on each side of the notch. nil when the clock and date are shown: measured from the date.
    var kanat: CGFloat? {
        switch self {
        case .gosterge: return 104
        case .toplanti, .sayac, .indirme, .muzik, .bos: return nil
        }
    }
}

enum Oynatici: String, CaseIterable {
    case spotify = "Spotify"
    case music = "Music"

    var bundleID: String {
        switch self {
        case .spotify: return "com.spotify.client"
        case .music: return "com.apple.Music"
        }
    }

    var bildirim: Notification.Name {
        switch self {
        case .spotify: return Notification.Name("com.spotify.client.PlaybackStateChanged")
        case .music: return Notification.Name("com.apple.Music.playerInfo")
        }
    }

    var acikMi: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }
}

@MainActor
final class Durum: ObservableObject {
    @Published var acik = false
    @Published var parca = ""
    @Published var sanatci = ""
    @Published var caliyor = false
    @Published var pil = 0
    @Published var sarjda = false
    @Published var centik = CGSize(width: 190, height: 32)
    @Published var sekme = Sekme.muzik
    @Published var kapak: NSImage?
    @Published var vurgu = Color(red: 0.62, green: 0.64, blue: 0.70)
    @Published var sureSn: Double = 0
    @Published var raf: [URL] = []
    @Published var hedefte = false
    @Published private var konumSn: Double = 0
    @Published private var konumAni = Date()

    @Published var gosterge: Gosterge?
    @Published var simdi = Date()

    let takvim = Takvim()
    let sayac = Zamanlayici()
    let pano = Pano()
    let kamera = KameraIzni()
    let sistem = Sistem()
    let surecler = Surecler()
    let indirmeler = Indirmeler()
    let cihazlar = Cihazlar()
    let hava = Hava()
    let veri: VeriSayaci
    let pilAyar = PilAyar()
    let ayarlar: Ayarlar
    /// False when neither Spotify nor Music is open.
    @Published private(set) var oynaticiVar = true

    /// Tabs in the order of Command-1, Command-2 and so on.
    var sekmeler: [Sekme] {
        [.muzik, .bugun, .raf, .not, .araclar, .sistem] + (ayarlar.claudeSekmesi ? [.claude] : [])
    }

    /// The player that macOS does not let this app control.
    var izinsizOynatici: String? {
        let red = Otomasyon.ortak.reddedilen
        if let o = oynatici { return red.contains(o.rawValue) ? o.rawValue : nil }
        return Oynatici.allCases.first { red.contains($0.rawValue) && $0.acikMi }?.rawValue
    }

    private func oynaticiyaBak() {
        let var_ = Oynatici.allCases.contains { $0.acikMi }
        if var_ != oynaticiVar { oynaticiVar = var_ }
    }
    @Published var doluyor = false
    @Published var cikisOnay = false
    /// The panel has the keyboard. Shortcut hints are shown only then, because the keys do nothing otherwise.
    @Published var klavyede = false

    /// Guards against a stray click: the first press asks, the second quits.
    func cikis() {
        guard !cikisOnay else { return NSApp.terminate(nil) }
        cikisOnay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.cikisOnay = false }
    }
    @Published var pilKalan: Int?

    /// The app list needs a taller panel.
    var acikBoyut: CGSize {
        var b = Ayar.acikBoyut
        if sekme == .sistem, sistem.gorunum == .uygulamalar { b.height = 350 }
        return b
    }
    let claude = ClaudeIzleyici()
    let araclar: Araclar
    let notlar: Notlar
    private let ses = SesIzleyici()
    let parlaklik = ParlaklikIzleyici()
    private var abonelik = Set<AnyCancellable>()
    private var gostergeKapat: DispatchWorkItem?
    private var pilOkundu = false

    var suruklemeDegisti: ((Bool) -> Void)?
    var klavyeIste: (() -> Void)?
    var kapatIste: (() -> Void)?
    var acIste: (() -> Void)?

    init(kaliciNot: Bool = true) {
        notlar = Notlar(kalici: kaliciNot)
        araclar = Araclar(kalici: kaliciNot)
        ayarlar = Ayarlar(kalici: kaliciNot)
        veri = VeriSayaci(anahtar: kaliciNot ? "veriSayaci" : nil)
        pilAyar.$dusukGuc.removeDuplicates().sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &abonelik)
        sistem.$gorunum.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &abonelik)
        ayarlar.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &abonelik)
        araclar.$uyanik.merge(with: araclar.$mikrofonKapali).sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &abonelik)
        Otomasyon.ortak.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &abonelik)
        takvim.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &abonelik)
        indirmeler.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &abonelik)
        sayac.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &abonelik)
    }

    /// Seconds left if the meeting starts within 5 minutes.
    var toplantiyaKalan: Double? {
        guard let t = takvim.siradaki else { return nil }
        let k = t.basla.timeIntervalSince(simdi)
        return k > 0 && k <= 300 ? k : nil
    }

    @Published private(set) var saatYazi = SaatTarih.saat(Date())
    @Published private(set) var tarihYazi = SaatTarih.tarih(Date())

    /// The width follows the short date.
    var kanat: CGFloat {
        if canli == .gosterge, gosterge?.metin.isEmpty == false { return 124 }   // room for the name
        return canli.kanat ?? SaatTarih.genislik(tarihYazi) + PilRozeti.genislik + 5 + 24
    }

    /// Drops AM/PM when the cover and the marks leave no room, so that the notch never has to grow.
    var kapaliSaat: String {
        let n = [araclar.uyanik, araclar.mikrofonKapali].filter { $0 }.count
        return SaatTarih.sigdir(saatYazi, yer: kanat - 12 - (caliyor ? 28 : 0) - 6 - CGFloat(n) * 17)
    }

    private func saatiYenile(_ an: Date) {
        let s = SaatTarih.saat(an), t = SaatTarih.tarih(an)
        if s != saatYazi { saatYazi = s }
        if t != tarihYazi { tarihYazi = t }
    }

    var canli: Canli {
        if gosterge != nil { return .gosterge }
        if toplantiyaKalan != nil { return .toplanti }
        if sayac.kurulu { return .sayac }
        if indirmeler.suan != nil { return .indirme }
        return caliyor ? .muzik : .bos
    }

    func goster(_ g: Gosterge, saniye: Double) {
        gostergeKapat?.cancel()
        gosterge = g
        let k = DispatchWorkItem { [weak self] in self?.gosterge = nil }
        gostergeKapat = k
        DispatchQueue.main.asyncAfter(deadline: .now() + saniye, execute: k)
    }

    private func servisleriBaslat() {
        takvim.basla()
        pilAyar.basla()
        indirmeler.bitti = { [weak self] ad in
            self?.goster(Gosterge(ikon: "checkmark.circle.fill", metin: ad, ek: L("İndi", "Done"), renk: .green), saniye: 4)
        }
        indirmeler.basla()
        surecler.bitti = { [weak self] i in
            self?.ayarlar.bitisSesiCal()
            self?.goster(Gosterge(ikon: "checkmark.circle.fill", metin: i.ad, ek: sureKisa(i.gecen), renk: .green), saniye: 10)
        }
        cihazlar.azaldi = { [weak self] c in
            self?.goster(Gosterge(ikon: c.ikon, metin: c.ad, ek: Y(c.yuzde ?? 0), renk: .red), saniye: 6)
        }
        cihazlar.oku()
        araclar.goster = { [weak self] g, s in self?.goster(g, saniye: s) }
        araclar.paneliKapat = { [weak self] in self?.kapatIste?() }
        sayac.bitti = { [weak self] in
            self?.ayarlar.bitisSesiCal()
            self?.goster(Gosterge(ikon: "timer", metin: L("Süre", "Timer"), ek: L("Doldu", "Done"), renk: .orange), saniye: 6)
        }
        ses.sesDegisti = { [weak self] v, sessiz in
            guard self?.ayarlar.gostergeler == true else { return }
            let ikon = sessiz || v == 0 ? "speaker.slash.fill" : (v < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill")
            self?.goster(Gosterge(ikon: ikon, oran: sessiz ? 0 : v), saniye: 1.5)
        }
        ses.kulaklikBaglandi = { [weak self] ad in
            self?.goster(Gosterge(ikon: "headphones", metin: ad, ek: L("Bağlı", "Connected")), saniye: 3)
            // Headphones report their battery a few seconds after connecting.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                self?.cihazlar.oku { l in
                    guard let y = l.first(where: { PilKaynaklari.ayni($0.ad, ad) })?.yuzde else { return }
                    self?.goster(Gosterge(ikon: "headphones", metin: ad, ek: Y(y), renk: y <= 20 ? .red : .green), saniye: 4)
                }
            }
        }
        ses.basla()
        parlaklik.degisti = { [weak self] v in
            guard self?.ayarlar.gostergeler == true else { return }
            self?.goster(Gosterge(ikon: "sun.max.fill", oran: v), saniye: 1.5)
        }
        parlaklik.basla()

        // macOS notifies as soon as the charger is plugged in or out.
        let ben = Unmanaged.passUnretained(self).toOpaque()
        if let kaynak = IOPSNotificationCreateRunLoopSource({ ptr in
            guard let ptr else { return }
            let d = Unmanaged<Durum>.fromOpaque(ptr).takeUnretainedValue()
            Task { @MainActor in d.pilOku() }
        }, ben)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), kaynak, .defaultMode)
        }
    }

    private var tik = 0
    private func saniyelik() {
        tik += 1
        let an = Date()
        saatiYenile(an)
        pano.kontrol()
        indirmeler.olc()
        veri.olc()
        if tik % 2 == 0 { araclar.mikrofonOku() }
        if acik, sekme == .muzik { oynaticiyaBak() }
        if acik, sekme == .sistem { sistem.olc() }
        let liste = acik && sekme == .sistem && sistem.gorunum == .uygulamalar
        if tik % 10 == 0 || (liste && (tik % 3 == 0 || !surecler.hazir)) { surecler.olc(liste: liste) }
        let cihazAcik = acik && sekme == .sistem && sistem.gorunum == .cihazlar
        if tik % 300 == 0 || (cihazAcik && tik % 10 == 0) { cihazlar.oku() }
        if acik, sekme == .claude, tik % 5 == 0 { claude.oku() }
        sayac.kontrol(an)
        if tik % 30 == 0 { takvim.yenile() }
        if tik % 30 == 0, acik, sekme == .bugun { hava.yenile() }
        let yakin = takvim.siradaki.map { abs($0.basla.timeIntervalSince(an)) < 330 } ?? false
        if sayac.calisiyor || yakin { simdi = an }
    }

    func airDrop() {
        guard !raf.isEmpty, let s = NSSharingService(named: .sendViaAirDrop), s.canPerform(withItems: raf) else {
            goster(Gosterge(ikon: "xmark.circle.fill", metin: "AirDrop", ek: L("Kapalı", "Off"), renk: .red), saniye: 2)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        s.perform(withItems: raf)
    }

    func ornekOynatici() { oynatici = .spotify }

    func ornekDoldur() {
        parca = L("Gece vapuru", "Night ferry"); sanatci = L("Örnek sanatçı", "Sample artist"); caliyor = true
        sureSn = 221; konumSn = 84; konumAni = Date(); pil = 82
        vurgu = Color(red: 0.95, green: 0.64, blue: 0.49)
        raf = [URL(fileURLWithPath: "/System/Applications/Calendar.app"), URL(fileURLWithPath: "/etc/hosts")]
        let b = Date().addingTimeInterval(1800)
        takvim.izinli = true
        takvim.siradaki = Toplanti(baslik: L("Haftalık toplantı", "Weekly meeting"), basla: b, bitis: b.addingTimeInterval(1800),
                                   baglanti: URL(string: "https://meet.google.com/"))
        pano.ekle(L("Kopyalanan uzun bir metin örneği, kartta birkaç satıra yayılır.", "A longer piece of copied text, shortened to fit the row."))
        pano.ekle("0212 000 00 00")
        hava.ornekYer()
        surecler.dondur = true
        hava.durum = HavaDurumu(derece: 9, hissedilen: 6, kod: 61, gunduz: false, saatler: [
            .init(id: "23", derece: 8, ikon: "cloud.rain.fill"), .init(id: "00", derece: 8, ikon: "cloud.rain.fill"),
            .init(id: "01", derece: 7, ikon: "cloud.fill"), .init(id: "02", derece: 6, ikon: "moon.stars.fill")])
        takvim.liste = [takvim.siradaki!,
                        Toplanti(baslik: L("Tedarikçi görüşmesi", "Supplier call"), basla: b.addingTimeInterval(7200), bitis: b.addingTimeInterval(9000))]
        ["#86A873", "#2F4858", "#E8C07D", "#C8553D"].forEach(araclar.renkEkle)
        claude.okundu = true
        claude.token = 1_240_000
        claude.oturumlar = [
            .init(id: "1", proje: L("ornek-ajan", "sample-agent"), hal: .bekliyor, sonHareket: Date().addingTimeInterval(-130)),
            .init(id: "2", proje: "dynamic-island", hal: .calisiyor, sonHareket: Date()),
            .init(id: "3", proje: L("web-sitesi", "website"), hal: .bitti, sonHareket: Date().addingTimeInterval(-900))]
        notlar.ekle(L("Kargo iadesini unutma", "Return the parcel"))
        notlar.ekle(L("Akşam lens temizleme bezi al", "Buy a lens cloth tonight"))
    }

    private var oynatici: Oynatici?
    private var zamanlayici: Timer?

    func basla() {
        for o in Oynatici.allCases {
            DistributedNotificationCenter.default().addObserver(
                forName: o.bildirim, object: nil, queue: .main
            ) { [weak self] n in
                let b = n.userInfo ?? [:]
                func sayi(_ k: String) -> Double? {
                    (b[k] as? NSNumber)?.doubleValue ?? (b[k] as? String).flatMap(Double.init)
                }
                let ad = b["Name"] as? String ?? ""
                let kisi = b["Artist"] as? String ?? ""
                let hal = b["Player State"] as? String ?? ""
                let kimlik = b["Track ID"] as? String ?? ""
                let sure = (sayi("Duration") ?? sayi("Total Time")).map { $0 / 1000 }
                let konum = sayi("Playback Position")
                Task { @MainActor in
                    self?.guncelle(o, ad: ad, kisi: kisi, hal: hal, kimlik: kimlik, sure: sure, konum: konum)
                }
            }
        }
        pilOku()
        servisleriBaslat()
        zamanlayici = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.saniyelik() }
        }
        ilkParcayiSor()
    }

    private var kapakParcasi = ""     // the track whose cover is loaded

    func guncelle(_ o: Oynatici, ad: String, kisi: String, hal: String,
                  kimlik: String = "", sure: Double? = nil, konum: Double? = nil) {
        let caliyorMu = hal.lowercased() == "playing"
        // A paused player must not overwrite the one that is playing.
        if !caliyorMu, caliyor, let aktif = oynatici, aktif != o { return }
        oynatici = o
        caliyor = caliyorMu
        if hal.lowercased() == "stopped" {
            parca = ""
            sanatci = ""
            kapak = nil
            kapakParcasi = ""
            sureSn = 0
        } else if !ad.isEmpty {
            parca = ad
            sanatci = kisi
            if let sure { sureSn = sure }
            if let konum { konumSn = konum; konumAni = Date() }
            if anahtar != kapakParcasi {
                kapak = nil      // never show the previous cover for a new track
                if o == .spotify { spotifyKapagi(kimlik) }
            }
            ayrintiSor(o)
        }
    }

    // MARK: Position, duration and cover

    func konum(_ an: Date) -> Double {
        let gecen = caliyor ? an.timeIntervalSince(konumAni) : 0
        return min(max(konumSn + gecen, 0), max(sureSn, 0))
    }

    func konumaGit(_ oran: Double) {
        guard !muzikKilitli, let o = oynatici, sureSn > 0 else { return }
        let sn = Int(sureSn * min(max(oran, 0), 1))
        konumSn = Double(sn)
        konumAni = Date()
        Betik.calistir("tell application \"\(o.rawValue)\" to set player position to \(sn)") { _ in }
    }

    func yenile() {
        pilOku()
        oynaticiyaBak()
        if !Otomasyon.ortak.reddedilen.isEmpty { ilkParcayiSor() }      // access may have been granted meanwhile
        if let o = oynatici, o.acikMi, !parca.isEmpty { ayrintiSor(o) }
    }

    private func ayrintiSor(_ o: Oynatici) {
        let gecici = FileManager.default.temporaryDirectory.appendingPathComponent("dynamic-island-kapak").path
        let kod: String
        switch o {
        case .spotify:
            kod = """
            tell application "Spotify"
                set p to player position
                set u to duration of current track
                set k to artwork url of current track
            end tell
            return ((round p) as string) & linefeed & ((round (u / 1000)) as string) & linefeed & k
            """
        case .music:
            kod = """
            tell application "Music"
                set p to player position
                set u to duration of current track
                set k to ""
                try
                    set v to raw data of artwork 1 of current track
                    set k to "\(gecici)"
                end try
            end tell
            if k is not "" then
                set f to open for access (POSIX file k) with write permission
                set eof f to 0
                write v to f
                close access f
            end if
            return ((round p) as string) & linefeed & ((round u) as string) & linefeed & k
            """
        }
        let istenen = parca
        Betik.calistir(kod) { [weak self] cikti in
            guard let self, self.parca == istenen else { return }
            let satir = cikti.components(separatedBy: "\n")
            guard satir.count >= 2 else { return }
            self.konumSn = Double(satir[0]) ?? 0
            self.konumAni = Date()
            self.sureSn = Double(satir[1]) ?? 0
            self.kapakYukle(satir.count > 2 ? satir[2] : "", parca: istenen)
        }
    }

    private var anahtar: String { parca + "\n" + sanatci }

    /// Needs no permission: Spotify's public preview service.
    private func spotifyKapagi(_ kimlik: String) {
        guard let adres = SpotifyKapak.adres(kimlik) else { return }
        let istenen = anahtar
        Task { @MainActor in
            do {
                var (veri, yanit) = try await URLSession.shared.data(from: adres)
                if SpotifyKapak.resim(veri) == nil {      // the service may be temporarily unavailable
                    try await Task.sleep(nanoseconds: 3_000_000_000)
                    guard self.anahtar == istenen, self.kapak == nil else { return }
                    (veri, yanit) = try await URLSession.shared.data(from: adres)
                }
                guard let resim = SpotifyKapak.resim(veri) else { return Gunluk.yaz("kapak: önizleme yanıtında resim yok, HTTP \((yanit as? HTTPURLResponse)?.statusCode ?? 0)") }
                let (g, _) = try await URLSession.shared.data(from: resim)
                if self.anahtar == istenen, self.kapak == nil { self.kapakAta(NSImage(data: g)) }
            } catch {
                Gunluk.yaz("kapak: önizleme servisi hatası \((error as NSError).code)")
            }
        }
    }

    private func kapakYukle(_ yer: String, parca istenen: String) {
        guard !yer.isEmpty, kapakParcasi != anahtar else { return }
        if yer.hasPrefix("http"), let url = URL(string: yer.replacingOccurrences(of: "http://", with: "https://")) {
            Task { @MainActor in
                guard let (veri, _) = try? await URLSession.shared.data(from: url),
                      self.parca == istenen else { return }
                self.kapakAta(NSImage(data: veri))
            }
        } else if let veri = FileManager.default.contents(atPath: yer) {
            kapakAta(NSImage(data: veri))
        }
    }

    private func kapakAta(_ g: NSImage?) {
        guard let g else { return }
        kapak = g
        kapakParcasi = anahtar
        if let renk = Self.ortalamaRenk(g) { vurgu = renk }
    }

    /// Brightens the average color of the cover until it reads on black.
    private static func ortalamaRenk(_ g: NSImage) -> Color? {
        guard let cg = g.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        c.interpolationQuality = .medium
        c.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let ham = c.data else { return nil }
        let b = ham.bindMemory(to: UInt8.self, capacity: 4)
        let n = NSColor(deviceRed: CGFloat(b[0]) / 255, green: CGFloat(b[1]) / 255,
                        blue: CGFloat(b[2]) / 255, alpha: 1)
        let doygun = n.saturationComponent < 0.08 ? n.saturationComponent
                                                  : min(n.saturationComponent * 1.4, 0.75)
        return Color(hue: Double(n.hueComponent), saturation: Double(doygun),
                     brightness: Double(max(n.brightnessComponent, 0.85)))
    }

    // MARK: Shelf

    func rafaEkle(_ url: URL) {
        if !raf.contains(url) { raf.append(url) }
    }

    /// Only the shelf entry goes away, the file stays where it is.
    func raftanCikar(_ url: URL) { raf.removeAll { $0 == url } }

    private func ilkParcayiSor() {
        for o in Oynatici.allCases where o.acikMi {
            let kod = """
            tell application "\(o.rawValue)"
                return (player state as string) & linefeed & (name of current track) & linefeed & (artist of current track) & linefeed & (id of current track)
            end tell
            """
            Betik.calistir(kod) { [weak self] cikti in
                let satir = cikti.components(separatedBy: "\n")
                guard satir.count >= 3 else { return }
                self?.guncelle(o, ad: satir[1], kisi: satir[2], hal: satir[0], kimlik: satir.count > 3 ? satir[3] : "")
            }
        }
    }

    var muzikKilitli: Bool { !oynaticiVar || izinsizOynatici != nil }

    func oynatDuraklat() { if !muzikKilitli { komut("playpause") } }

    func komut(_ k: String) {
        guard let hedef = oynatici ?? Oynatici.allCases.first(where: { $0.acikMi }) else { return }
        Betik.calistir("tell application \"\(hedef.rawValue)\" to \(k)") { _ in }
    }

    func pilOku() {
        guard !Ornek.acik else { return }
        let bilgi = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let liste = IOPSCopyPowerSourcesList(bilgi).takeRetainedValue() as [CFTypeRef]
        for kaynak in liste {
            guard let d = IOPSGetPowerSourceDescription(bilgi, kaynak)?
                .takeUnretainedValue() as? [String: Any] else { continue }
            pil = d["Current Capacity"] as? Int ?? pil
            let yeni = (d["Power Source State"] as? String) == "AC Power"
            if pilOkundu, yeni != sarjda {
                goster(Gosterge(ikon: yeni ? "powerplug.fill" : "battery.50", metin: yeni ? L("Prizde", "Plugged in") : L("Pilde", "On battery"),
                                ek: Y(pil), renk: yeni ? .green : .white), saniye: 2.5)
            }
            sarjda = yeni
            doluyor = d["Is Charging"] as? Bool ?? false
            let dk = d[doluyor ? "Time to Full Charge" : "Time to Empty"] as? Int ?? 0
            pilKalan = dk > 0 && (doluyor || !yeni) ? dk : nil
            sistem.kalanDakika = pilKalan        // same time on both screens
            pilOkundu = true
        }
    }
}

// MARK: - Clock and date

enum SaatTarih {
    private static func bicim(_ dil: Locale, _ sablon: String, serbest: Bool = false) -> DateFormatter {
        let f = DateFormatter()
        f.locale = dil
        if serbest { f.setLocalizedDateFormatFromTemplate(sablon) } else { f.dateFormat = sablon }
        return f
    }
    private static let tr = Locale(identifier: "tr_TR")
    private static let trSaat = bicim(tr, "HH:mm"), trTarih = bicim(tr, "d MMM, EEE")
    // Outside Turkish, the time follows the Mac's 12 or 24 hour setting.
    private static let enSaat = bicim(.current, "jmm", serbest: true)
    private static let enTarih = bicim(Locale(identifier: "en_US"), "EEE, MMM d")

    static func saat(_ d: Date) -> String { (Dil.turkce ? trSaat : enSaat).string(from: d) }
    static func tarih(_ d: Date) -> String { (Dil.turkce ? trTarih : enTarih).string(from: d) }
    static func sigdir(_ s: String, yer: CGFloat) -> String {
        guard genislik(s) > yer else { return s }
        return s.split(whereSeparator: \.isWhitespace).first { $0.contains(where: \.isNumber) }.map(String.init) ?? s
    }
    static func genislik(_ m: String) -> CGFloat {
        (m as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)])
            .width.rounded(.up)
    }
}

// MARK: - Spotify cover and log

enum SpotifyKapak {
    /// Preview address from "spotify:track:ID". nil for local files and ads.
    static func adres(_ kimlik: String) -> URL? {
        let p = kimlik.components(separatedBy: ":")
        guard p.count == 3, p[0] == "spotify", ["track", "episode"].contains(p[1]), !p[2].isEmpty,
              p[2].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return URL(string: "https://open.spotify.com/oembed?url=https://open.spotify.com/\(p[1])/\(p[2])")
    }

    static func resim(_ json: Data) -> URL? {
        let s = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any]
        guard let y = s?["thumbnail_url"] as? String, let u = URL(string: y), u.scheme == "https" else { return nil }
        return u
    }
}

/// Errors only, no track names: ~/Library/Logs/DynamicIsland.log
enum Gunluk {
    static func yaz(_ m: String) {
        let yol = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DynamicIsland.log")
        let satir = Data("\(Date().formatted(date: .abbreviated, time: .standard)) \(m)\n".utf8)
        if let h = try? FileHandle(forWritingTo: yol) {
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: satir)
            try? h.close()
        } else {
            try? satir.write(to: yol)
        }
    }
}

// MARK: - AppleScript

enum Betik {
    static func calistir(_ kod: String, bitince: @escaping @MainActor (String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", kod]
            let boru = Pipe()
            p.standardOutput = boru
            let hataBorusu = Pipe()
            p.standardError = hataBorusu
            do { try p.run() } catch { return }
            let veri = boru.fileHandleForReading.readDataToEndOfFile()
            let hata = hataBorusu.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            if p.terminationStatus != 0 {
                Gunluk.yaz("betik: " + String(decoding: hata, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            let metin = String(decoding: veri, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let red = p.terminationStatus != 0 && Otomasyon.reddedildiMi(String(decoding: hata, as: UTF8.self))
            Task { @MainActor in
                if let u = Otomasyon.hedef(kod) { Otomasyon.ortak.isle(u, red: red) }
                bitince(metin)
            }
        }
    }
}

// MARK: - Views

/// Notch shape: the top corners flare out to the screen edge, the bottom ones are rounded.
struct CentikSekli: Shape {
    var ust: CGFloat
    var alt: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ust, alt) }
        set { ust = newValue.first; alt = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let sol = r.minX + ust
        let sag = r.maxX - ust
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: sol, y: r.minY + ust), control: CGPoint(x: sol, y: r.minY))
        p.addLine(to: CGPoint(x: sol, y: r.maxY - alt))
        p.addQuadCurve(to: CGPoint(x: sol + alt, y: r.maxY), control: CGPoint(x: sol, y: r.maxY))
        p.addLine(to: CGPoint(x: sag - alt, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: sag, y: r.maxY - alt), control: CGPoint(x: sag, y: r.maxY))
        p.addLine(to: CGPoint(x: sag, y: r.minY + ust))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: sag, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct SesCubuklari: View {
    var caliyor: Bool
    var renk: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !caliyor || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) { t in
            let an = t.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.5) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule()
                        .fill(renk)
                        .frame(width: 3, height: yukseklik(i, an))
                }
            }
            .frame(height: 16)
        }
    }

    private func yukseklik(_ i: Int, _ an: Double) -> CGFloat {
        guard caliyor else { return 3 }
        let hiz = [5.1, 7.3, 6.2, 8.4][i]
        let dalga = (sin(an * hiz + Double(i) * 1.7) + sin(an * hiz * 0.53)) / 4 + 0.5
        return 4 + 12 * CGFloat(dalga)
    }
}

struct Kapak: View {
    @ObservedObject var d: Durum
    var boy: CGFloat

    var body: some View {
        Group {
            if let g = d.kapak {
                Image(nsImage: g).resizable().scaledToFill()
            } else {
                ZStack {
                    Color(white: 0.16)
                    Image(systemName: "music.note")
                        .font(.system(size: boy * 0.36, weight: .medium))
                        .foregroundColor(Stil.soluk)
                }
            }
        }
        .frame(width: boy, height: boy)
        .clipShape(RoundedRectangle(cornerRadius: boy * 0.17, style: .continuous))
    }
}

/// Percentage with a small battery. Green while charging, yellow in Low Power Mode, red when low.
struct PilRozeti: View {
    var yuzde: Int
    var sarjda: Bool
    var doluyor: Bool
    var dusukGuc: Bool
    static let genislik: CGFloat = 37
    private static let en: CGFloat = 15.6, boy: CGFloat = 8.4

    private var renk: Color {
        if doluyor { return .green }
        if yuzde <= 20 { return Color(red: 1, green: 0.35, blue: 0.32) }
        return dusukGuc ? .yellow : .white
    }

    var body: some View {
        HStack(spacing: 3) {
            Text("\(yuzde)")
                .font(.system(size: yuzde >= 100 ? 9.5 : 11, weight: .semibold).monospacedDigit())
                .foregroundColor(renk)
                .fixedSize()
            HStack(spacing: 1) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(renk.opacity(0.35))
                    Rectangle().fill(renk).frame(width: Self.en * CGFloat(min(max(yuzde, 0), 100)) / 100)
                    if sarjda {
                        // A bolt only while the battery really fills, a plug while it waits at the charge limit.
                        Image(systemName: doluyor ? "bolt.fill" : "powerplug.fill").font(.system(size: 6.5, weight: .black)).foregroundColor(.black)
                            .frame(width: Self.en)
                    }
                }
                .frame(width: Self.en, height: Self.boy)
                .clipShape(RoundedRectangle(cornerRadius: 2.7, style: .continuous))
                Capsule().fill(renk.opacity(0.6)).frame(width: 1, height: 3)
            }
        }
        .frame(width: Self.genislik, alignment: .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Pil yüzde \(yuzde)", "Battery \(yuzde) percent") + (doluyor ? L(", şarj oluyor", ", charging") : sarjda ? L(", prizde", ", plugged in") : "") + (dusukGuc ? L(", düşük güç", ", low power") : ""))
    }
}

struct CentikGorunumu: View {
    @ObservedObject var d: Durum

    private var sekil: CentikSekli {
        d.acik ? CentikSekli(ust: 14, alt: 30) : CentikSekli(ust: 6, alt: 11)
    }

    private var boyut: CGSize {
        if d.acik { return d.acikBoyut }
        return CGSize(width: d.centik.width + d.kanat * 2, height: d.centik.height)
    }

    var body: some View {
        ZStack(alignment: .top) {
            sekil.fill(Color.black)
            if d.acik {
                acikIcerik.transition(Ayar.azHareket ? .opacity : .opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
            } else {
                kapaliIcerik.contentShape(Rectangle()).onTapGesture { d.acIste?() }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint(L("Paneli açar", "Opens the panel"))
                    .accessibilityAction { d.acIste?() }
                    .transition(.opacity)
            }
        }
        .frame(width: boyut.width, height: boyut.height)
        .clipShape(sekil)
        .contentShape(sekil)
        .onDrop(of: [UTType.fileURL], isTargeted: $d.hedefte) { gelenler in
            for g in gelenler {
                _ = g.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in d.rafaEkle(url) }
                }
            }
            return true
        }
        .onChange(of: d.hedefte) { _, yeni in d.suruklemeDegisti?(yeni) }
        .foregroundColor(.white)
        .animation(Ayar.hareket, value: d.acik)
        .animation(Ayar.hareket, value: d.acikBoyut.height)
        .animation(.easeInOut(duration: 0.3), value: d.canli)
        .animation(.easeInOut(duration: 0.2), value: d.sekme)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }

    // Closed: one piece on each side of the notch
    private var kapaliIcerik: some View {
        HStack(spacing: 0) {
            switch d.canli {
            case .gosterge:
                if let g = d.gosterge {
                    HStack(spacing: 6) {
                        Image(systemName: g.ikon).foregroundColor(g.renk)
                        Text(g.metin).lineLimit(1).truncationMode(.middle)
                    }
                    .frame(width: d.kanat - 21, alignment: .leading)
                    Spacer(minLength: d.centik.width)
                    if let o = g.oran {
                        ZStack(alignment: .leading) {
                            Capsule().fill(Stil.iz)
                            Capsule().fill(Color.white).frame(width: 62 * CGFloat(min(max(o, 0), 1)))
                        }
                        .frame(width: 62, height: 5)
                    } else {
                        Text(g.ek).foregroundColor(g.renk).lineLimit(1).frame(maxWidth: d.kanat - 21, alignment: .trailing)
                    }
                }
            case .toplanti:
                sureli("calendar", sureYaz(d.toplantiyaKalan ?? 0), .orange)
            case .sayac:
                sureli(d.sayac.calisiyor ? "timer" : "pause.fill", sureYaz(d.sayac.kalan(max(d.simdi, Date()))), .orange)
            case .indirme:
                sureli("arrow.down.circle.fill", Y(Int((d.indirmeler.suan?.oran ?? 0) * 100)), .cyan)
            case .muzik, .bos:
                if d.caliyor { Kapak(d: d, boy: 21).padding(.trailing, 7) }
                Text(d.kapaliSaat).fixedSize()
                isaretler
                Spacer(minLength: d.centik.width)
                Text(d.tarihYazi).fixedSize()
                PilRozeti(yuzde: d.pil, sarjda: d.sarjda, doluyor: d.doluyor, dusukGuc: d.pilAyar.dusukGuc).padding(.leading, 5)
            }
        }
        .font(.system(size: 12, weight: .semibold).monospacedDigit())
        .padding(.horizontal, d.canli.kanat == nil ? 12 : 15)
        .frame(height: d.centik.height)
    }

    /// Small marks next to the clock while the Mac is kept awake or the microphone is muted.
    private var isaretler: some View {
        HStack(spacing: 4) {
            if d.araclar.uyanik {
                Image(systemName: "cup.and.saucer.fill").foregroundColor(Stil.etkin).accessibilityLabel(L("Uyanık tutuluyor", "Kept awake"))
            }
            if d.araclar.mikrofonKapali {
                Image(systemName: "mic.slash.fill").foregroundColor(.red).accessibilityLabel(L("Mikrofon kapalı", "Mic is off"))
            }
        }
        .font(.system(size: 9.5, weight: .semibold))
        .fixedSize()
        .padding(.leading, 6)
    }

    /// During a running task the clock and battery stay, the task replaces the date.
    @ViewBuilder private func sureli(_ ikon: String, _ yazi: String, _ renk: Color) -> some View {
        if d.caliyor { Kapak(d: d, boy: 21).padding(.trailing, 7) }
        Text(d.kapaliSaat).fixedSize()
        isaretler
        Spacer(minLength: d.centik.width)
        Image(systemName: ikon).symbolRenderingMode(.monochrome).foregroundStyle(renk).padding(.trailing, 5)
        Text(yazi).foregroundColor(renk).fixedSize()
        PilRozeti(yuzde: d.pil, sarjda: d.sarjda, doluyor: d.doluyor, dusukGuc: d.pilAyar.dusukGuc).padding(.leading, 5)
    }

    private var acikIcerik: some View {
        VStack(spacing: 0) {
            ustSerit.frame(height: max(d.centik.height, 32))
            Group {
                switch d.sekme {
                case .muzik: muzik
                case .raf: rafGorunumu
                case .sistem: SistemKapsayici(s: d.sistem, surecler: d.surecler, cihazlar: d.cihazlar, veri: d.veri).onAppear { d.sistem.olc() }
                case .bugun: BugunSekmesi(takvim: d.takvim, sayac: d.sayac, hava: d.hava)
                case .not:
                    HStack(spacing: Stil.bosluk) {
                        NotSekmesi(notlar: d.notlar) { d.kapatIste?() }
                        PanoListesi(pano: d.pano).frame(width: 250)
                    }
                case .araclar: AraclarSekmesi(a: d.araclar) { d.sekme = .ayna }
                case .pil:
                    PilSekmesi(d: d, p: d.pilAyar) {
                        d.surecler.olcut = .enerji
                        d.sistem.gorunum = .uygulamalar
                        d.sekme = .sistem
                    }
                case .claude: ClaudeSekmesi(c: d.claude)
                case .ayarlar: AyarlarSekmesi(a: d.ayarlar)
                case .ayna: AynaSekmesi(kamera: d.kamera)
                }
            }
            .frame(maxHeight: .infinity)
            .padding(.bottom, 18)
            .padding(.top, 8)
        }
        .padding(.horizontal, 30)
        .frame(width: d.acikBoyut.width, height: d.acikBoyut.height)
    }

    // The middle is empty because it sits behind the real notch.
    private var ustSerit: some View {
        HStack(spacing: 2) {
            ForEach(Array(d.sekmeler.enumerated()), id: \.element) { i, s in sekmeDugmesi(s, i + 1) }
            Spacer()
            if let g = d.gosterge {
                // Results are visible with the panel open too, such as "Copied" or "Failed".
                HStack(spacing: 6) {
                    Image(systemName: g.ikon).foregroundColor(g.renk)
                    if !g.metin.isEmpty { Text(g.metin).lineLimit(1).truncationMode(.middle) }
                    Text(g.oran.map { Y(Int(($0 * 100).rounded())) } ?? g.ek).foregroundColor(g.renk).fixedSize()
                }
                .frame(maxWidth: 146, alignment: .trailing)
                .padding(.trailing, 8)
            } else {
            TimelineView(.everyMinute) { t in
                Text(SaatTarih.saat(t.date))
            }
            Button { d.sekme = .pil } label: {
                HStack(spacing: 4) {
                    Text(Y(d.pil)).foregroundColor(d.sekme == .pil ? .white : Stil.soluk)
                    Image(systemName: d.doluyor ? "bolt.fill" : d.sarjda ? "powerplug.fill" : pilSimgesi)
                        .foregroundColor(d.doluyor ? .green : (d.pil <= 20 ? .red : Stil.soluk))
                }
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Capsule().fill(d.sekme == .pil ? Stil.dugme : .clear))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain).help(L("Pil", "Battery")).accessibilityLabel(L("Pil, yüzde \(d.pil)", "Battery, \(d.pil) percent"))
            }
            Button { d.sekme = .ayarlar } label: {
                Image(systemName: "gearshape.fill")
                    .foregroundColor(d.sekme == .ayarlar ? .white : Stil.soluk)
                    .frame(width: 28, height: 22)
                    .background(Capsule().fill(d.sekme == .ayarlar ? Stil.dugme : .clear))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain).help(L("Ayarlar", "Settings") + (d.klavyede ? "  ⌘," : "")).accessibilityLabel(L("Ayarlar", "Settings"))
            Button { d.cikis() } label: {
                Group {
                    if d.cikisOnay { Text(L("Çık?", "Quit?")).foregroundColor(.white) }
                    else { Image(systemName: "power").foregroundColor(Stil.soluk) }
                }
                .frame(width: d.cikisOnay ? 40 : 26, height: 22)
                .background(Capsule().fill(d.cikisOnay ? Stil.uyari : Color.clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Dinamik Ada'dan çık", "Quit Dynamic Island"))
            .accessibilityLabel(d.cikisOnay ? L("Çıkmayı onayla", "Confirm quit") : L("Dinamik Ada'dan çık", "Quit Dynamic Island"))
        }
        .font(.system(size: 12, weight: .medium).monospacedDigit())
    }

    private var pilSimgesi: String {
        switch d.pil {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }

    private func tanim(_ s: Sekme) -> (String, String) {
        switch s {
        case .bugun: return ("calendar", L("Bugün", "Today"))
        case .raf: return ("tray.fill", L("Dosya rafı", "File shelf"))
        case .not: return ("square.and.pencil", L("Notlar ve pano", "Notes and clipboard"))
        case .araclar: return ("wrench.and.screwdriver.fill", L("Araçlar", "Tools"))
        case .sistem: return ("gauge.with.dots.needle.50percent", L("Sistem", "System"))
        case .claude: return ("sparkles", L("Claude oturumları", "Claude sessions"))
        default: return ("music.note", L("Müzik", "Music"))
        }
    }

    private func sekmeDugmesi(_ s: Sekme, _ sira: Int) -> some View {
        let (ikon, ad) = tanim(s)
        let secili = d.sekme == s || (s == .araclar && d.sekme == .ayna)
        return Button {
            d.sekme = s
        } label: {
            Image(systemName: ikon)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 28, height: 22)
                .background(Capsule().fill(secili ? Stil.dugme : .clear))
                .foregroundColor(secili ? .white : Stil.soluk)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ad)
        .accessibilityAddTraits(secili ? .isSelected : [])
        .help(d.klavyede ? "\(ad)  ⌘\(sira)" : ad)
    }

    private var muzik: some View {
        HStack(spacing: 20) {
            Kapak(d: d, boy: 108)
                .background(
                    Circle().fill(d.vurgu).blur(radius: 34).opacity(d.caliyor ? 0.5 : 0.15)
                )
                .scaleEffect(d.caliyor ? 1 : 0.94)
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.parca.isEmpty ? L("Çalan bir şey yok", "Nothing playing") : d.parca)
                            .font(.system(size: 16, weight: .semibold))
                        if let o = d.izinsizOynatici {
                            HStack(spacing: 8) {
                                Text(L("\(o) kontrol izni kapalı", "No permission to control \(o)")).font(.system(size: 12)).foregroundColor(.orange)
                                Hap(ad: L("Ayarları aç", "Open Settings")) { Otomasyon.ayarlariAc() }
                            }
                        } else {
                        Text(d.parca.isEmpty ? L("Spotify veya Apple Music'te bir şey aç", "Play something in Spotify or Apple Music") : d.sanatci)
                            .font(.system(size: 13))
                            .foregroundColor(Stil.soluk)
                        }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 10)
                    SesCubuklari(caliyor: d.caliyor, renk: d.vurgu)
                }
                ilerleme
                HStack(spacing: 26) {
                    dugme("backward.fill", 17, L("Önceki", "Previous")) { d.komut("previous track") }
                    dugme(d.caliyor ? "pause.fill" : "play.fill", 24, L("Oynat veya duraklat", "Play or pause")) {
                        d.oynatDuraklat()
                    }
                    dugme("forward.fill", 17, L("Sonraki", "Next")) { d.komut("next track") }
                }
                .frame(maxWidth: .infinity)
                .disabled(d.muzikKilitli)
                .opacity(d.muzikKilitli ? 0.35 : 1)
            }
        }
    }

    private var ilerleme: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            let k = d.konum(t.date)
            HStack(spacing: 8) {
                Text(saat(k))
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Stil.iz)
                        Capsule().fill(d.vurgu)
                            .frame(width: d.sureSn > 0 ? g.size.width * CGFloat(k / d.sureSn) : 0)
                    }
                    .frame(height: 5)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { yer in
                        d.konumaGit(Double(yer.x / max(g.size.width, 1)))
                    }
                    .accessibilityElement()
                    .accessibilityLabel(L("Şarkı konumu", "Track position"))
                    .accessibilityValue("\(saat(k)) / \(saat(d.sureSn))")
                    .accessibilityAdjustableAction { yon in
                        guard d.sureSn > 0 else { return }
                        d.konumaGit((k + (yon == .increment ? 10 : -10)) / d.sureSn)
                    }
                }
                .frame(height: 14)
                Text(saat(d.sureSn))
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundColor(Stil.soluk)
        }
    }

    private func saat(_ sn: Double) -> String {
        let t = Int(sn)
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    private var rafGorunumu: some View {
        ZStack {
            Color.clear.zemin(Stil.kose, d.hedefte ? Stil.dugme : Stil.yuzey)
            if d.raf.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 22))
                    Text(L("Dosyaları buraya bırak", "Drop files here")).font(.system(size: 13))
                }
                .foregroundColor(Stil.soluk)
            } else {
                HStack(spacing: 0) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(d.raf, id: \.self) { rafOgesi($0) }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)      // room for the remove button above the icon
                    }
                    VStack(spacing: 8) {
                        Hap(ad: "AirDrop", dolu: true) { d.airDrop() }
                        Hap(ad: L("Temizle", "Clear")) { d.raf.removeAll() }
                    }
                    .padding(.horizontal, 14)
                }
            }
        }
    }

    private func rafOgesi(_ url: URL) -> some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 52, height: 52)
            Text(url.lastPathComponent)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(width: 78)
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(object: url as NSURL) }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .overlay(alignment: .topTrailing) {
            Button { d.raftanCikar(url) } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundColor(.white)
                    .frame(width: 17, height: 17)
                    .background(Circle().fill(Color(white: 0.28)))
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(L("Raftan çıkar", "Remove from shelf"))
            .accessibilityLabel(L("\(url.lastPathComponent) dosyasını raftan çıkar", "Remove \(url.lastPathComponent) from shelf"))
            .offset(x: -2, y: -5)
        }
        .contextMenu {
            Button(L("Aç", "Open")) { NSWorkspace.shared.open(url) }
            Button(L("Finder'da göster", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button(L("Raftan çıkar", "Remove from shelf")) { d.raftanCikar(url) }
        }
    }

    private func dugme(_ ikon: String, _ boy: CGFloat, _ ad: String,
                       _ eylem: @escaping () -> Void) -> some View {
        Button(action: eylem) {
            Image(systemName: ikon)
                .font(.system(size: boy))
                .frame(width: 34, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ad)
    }
}

// MARK: - Window

final class CentikPaneli: NSPanel {
    // Must be able to take the keyboard for notes.
    override var canBecomeKey: Bool { true }
    // Stops macOS from pushing the window below the menu bar.
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

final class IlkTiklamaHost: NSHostingView<CentikGorunumu> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class FareAlani: NSView {
    var degisti: (() -> Void)?
    private var alan: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let alan { removeTrackingArea(alan) }
        let yeni = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil)
        addTrackingArea(yeni)
        alan = yeni
    }

    override func mouseEntered(with event: NSEvent) { degisti?() }
    override func mouseExited(with event: NSEvent) { degisti?() }
}

// MARK: - App

@MainActor
final class Uygulama: NSObject, NSApplicationDelegate {
    let durum = Durum()
    private(set) var panel: CentikPaneli!
    var fareKonumu: () -> NSPoint = { NSEvent.mouseLocation }
    private var kapatma: DispatchWorkItem?
    private var bekleyen: DispatchWorkItem?
    private var izleme: AnyCancellable?
    let kisayol = KisayolDinleyici()
    private(set) var kisayolKayitli = false
    /// Opened from the keyboard: stays open until esc, the shortcut or a click elsewhere.
    private var sabit = false
    /// Closed by hand with the pointer still on the notch: hovering must not reopen it until the pointer has left.
    private var cikisBekle = false

    func applicationDidFinishLaunching(_ n: Notification) {
        panel = CentikPaneli(contentRect: .zero,
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.becomesKeyOnlyIfNeeded = true
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        let alan = FareAlani()
        let host = IlkTiklamaHost(rootView: CentikGorunumu(d: durum))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        host.frame = alan.bounds
        alan.addSubview(host)
        alan.degisti = { [weak self] in self?.fareyiDegerlendir() }
        panel.contentView = alan
        durum.klavyeIste = { [weak self] in 
            self?.panel.makeKey()
            self?.durum.notlar.odakIste += 1
        }
        durum.kapatIste = { [weak self] in self?.kapat() }
        durum.acIste = { [weak self] in
            guard let self, !self.durum.acik else { return }
            self.ac()
        }
        let ayarlar = durum.ayarlar
        kisayol.basildi = { [weak self] in self?.kisayolBasildi() }
        ayarlar.kisayolAta = { [weak self] k in self?.kisayol.ata(k) ?? false }
        ayarlar.kayitDegisti = { [weak self] acik in
            guard let self else { return }
            // Let go of the old shortcut, otherwise pressing it again would not reach the recorder.
            self.kisayol.ata(acik ? nil : ayarlar.kisayol)
            if acik { self.panel.makeKey() }
        }
        kisayolKayitli = kisayol.ata(ayarlar.kisayol)
        if !kisayolKayitli { ayarlar.kisayolUyarisi = L("Bu kısayol kullanımda", "Already in use") }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let islendi = MainActor.assumeIsolated { self?.tusIsle(e) ?? false }
            return islendi ? nil : e
        }
        // The window grows or shrinks when the closed content changes.
        izleme = durum.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.pencereyiAyarla()
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.panel.isKeyWindow else { return }
                self.durum.klavyede = false
                self.sabit = false
                self.durum.ayarlar.kaydediyor = false
                self.fareyiDegerlendir()
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.durum.klavyede = self?.panel.isKeyWindow ?? false } }
        durum.suruklemeDegisti = { [weak self] uzerinde in self?.surukleme(uzerinde) }

        NotificationCenter.default.addObserver(
            self, selector: #selector(ekranDegisti),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        ekranDegisti()
        panel.orderFrontRegardless()
        durum.basla()
        let arg = CommandLine.arguments
        if let i = arg.firstIndex(of: "--canli"), arg.count > i + 1 {
            setvbuf(stdout, nil, _IONBF, 0)
            Task { await CanliTest.calistir(self, arg[i + 1]) }
        } else {
            durum.ayarlar.girisKoru()
        }
    }

    var ekran: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
    }

    func cerceve(acik: Bool) -> NSRect {
        guard let e = ekran else { return .zero }
        let b = acik ? durum.acikBoyut
                     : CGSize(width: durum.centik.width + durum.kanat * 2, height: durum.centik.height)
        return NSRect(x: (e.frame.midX - b.width / 2).rounded(), y: e.frame.maxY - b.height,
                      width: b.width, height: b.height)
    }

    @objc private func ekranDegisti() {
        guard let e = ekran else { return }
        if e.safeAreaInsets.top > 0,
           let sol = e.auxiliaryTopLeftArea, let sag = e.auxiliaryTopRightArea {
            durum.centik = CGSize(width: (e.frame.width - sol.width - sag.width).rounded(.up),
                                  height: e.safeAreaInsets.top.rounded(.up))
        }
        panel.setFrame(cerceve(acik: durum.acik), display: true)
    }

    func fareyiDegerlendir() {
        let icinde = cerceve(acik: durum.acik)
            .insetBy(dx: -1, dy: -1)
            .contains(fareKonumu())
        bekleyen?.cancel()
        bekleyen = nil
        guard icinde != durum.acik else { return }
        if icinde, cikisBekle { return }
        if icinde, !durum.ayarlar.uzerindeAc { return }
        if !icinde, sabit || durum.ayarlar.kaydediyor { return }
        if !icinde, (panel.isKeyWindow && durum.sekme == .not && !durum.notlar.taslak.isEmpty) || durum.hedefte { return }   // writing a note or dragging a file
        // Do not open on the way to a menu, do not close on a small slip.
        let is_ = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.bekleyen = nil
            guard self.cerceve(acik: self.durum.acik).insetBy(dx: -1, dy: -1).contains(self.fareKonumu()) == icinde,
                  icinde != self.durum.acik else { return }
            if icinde { self.ac() } else { self.kapat() }
        }
        bekleyen = is_
        DispatchQueue.main.asyncAfter(deadline: .now() + (icinde ? 0.12 : 0.25), execute: is_)
    }

    private func surukleme(_ uzerinde: Bool) {
        if uzerinde {
            durum.sekme = .raf
            if !durum.acik { ac() }
        } else {
            // The drop target can vanish briefly while the window grows, so wait a little.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, !self.durum.hedefte else { return }
                self.fareyiDegerlendir()
            }
        }
    }

    private func cikisiIzle() {
        guard cikisBekle else { return }
        guard cerceve(acik: false).insetBy(dx: -1, dy: -1).contains(fareKonumu()) else { return cikisBekle = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.cikisiIzle() }
    }

    private func ac() {
        cikisBekle = false
        durum.acik = true
        pencereyiAyarla()
        durum.yenile()
    }

    // MARK: Keyboard

    func kisayolBasildi() {
        if durum.acik, panel.isKeyWindow { return kapat() }
        // Already open under the pointer: take the keyboard instead of closing.
        sabit = true
        if !durum.acik { ac() }
        panel.makeKey()
        if durum.sekme == .not { notaOdaklan() }
    }

    private func sekmeyeGit(_ s: Sekme) {
        durum.sekme = s
        if s == .not { notaOdaklan() }
    }

    private func notaOdaklan() {
        // The text field must be on screen before it can take the focus.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.durum.notlar.odakIste += 1 }
    }

    /// Returns true when the key was used here and must not go any further.
    func tusIsle(_ e: NSEvent) -> Bool {
        guard durum.acik, panel.isKeyWindow else { return false }
        let a = durum.ayarlar
        let basili = e.modifierFlags.intersection([.command, .control, .option, .shift])
        if a.kaydediyor {
            if e.keyCode == 53 {
                a.kaydediyor = false
                a.kisayolUyarisi = ""
            } else if e.keyCode == 51, basili.isEmpty {
                a.kaydediyor = false
                a.kisayolDegistir(nil)
            } else if let k = Kisayol(e) {
                a.kaydediyor = false
                a.kisayolDegistir(k)
            } else {
                a.kisayolUyarisi = L("⌃⌥ ya da ⌃⌘ ile dene", "Try it with ⌃⌥ or ⌃⌘")
            }
            return true
        }
        let yazan = panel.firstResponder as? NSTextView
        if e.keyCode == 53 {
            if durum.sekme == .not, durum.notlar.okunan != nil { durum.notlar.okunan = nil } else { kapat() }
            return true
        }
        let harf = e.charactersIgnoringModifiers?.lowercased() ?? ""
        if basili == .command {
            if let n = Int(harf), durum.sekmeler.indices.contains(n - 1) { sekmeyeGit(durum.sekmeler[n - 1]); return true }
            if harf == "," { durum.sekme = .ayarlar; return true }
            // There is no menu bar menu, so the text field would not know these on its own.
            let islem: [String: Selector] = ["v": #selector(NSText.paste(_:)), "c": #selector(NSText.copy(_:)),
                                             "x": #selector(NSText.cut(_:)), "a": #selector(NSText.selectAll(_:))]
            if let yazan, let s = islem[harf] { return yazan.tryToPerform(s, with: nil) }
        }
        if basili.isEmpty, yazan == nil, e.keyCode == 49, durum.sekme == .muzik {
            if !e.isARepeat { durum.oynatDuraklat() }
            return true
        }
        // An empty note field must not trap the arrow keys.
        if basili.isEmpty, yazan == nil || yazan?.string.isEmpty == true, e.keyCode == 123 || e.keyCode == 124 {
            let l = durum.sekmeler, yon = e.keyCode == 124 ? 1 : -1
            let i = l.firstIndex(of: durum.sekme == .ayna ? .araclar : durum.sekme)
            sekmeyeGit(l[((i ?? (yon > 0 ? -1 : 0)) + yon + l.count) % l.count])
            return true
        }
        return false
    }

    private func kapat() {
        durum.acik = false
        sabit = false
        if !cikisBekle {
            cikisBekle = true
            cikisiIzle()
        }
        durum.ayarlar.kaydediyor = false
        durum.notlar.okunan = nil
        if durum.sekme == .ayarlar || !durum.ayarlar.claudeSekmesi && durum.sekme == .claude { durum.sekme = .muzik }
        if durum.sekme == .ayna { durum.sekme = .araclar }   // the camera must not start by itself
        if panel.isKeyWindow {
            // Give the keyboard back to the previous app.
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        pencereyiAyarla()
    }

    /// Grows at once, shrinks after the animation.
    private func pencereyiAyarla() {
        let hedef = cerceve(acik: durum.acik)
        if hedef.width >= panel.frame.width, hedef.height >= panel.frame.height {
            kapatma?.cancel()
            kapatma = nil
            if hedef != panel.frame { panel.setFrame(hedef, display: true) }
        } else if kapatma == nil {
            let sonra = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.kapatma = nil
                self.panel.setFrame(self.cerceve(acik: self.durum.acik), display: true)
            }
            kapatma = sonra
            DispatchQueue.main.asyncAfter(deadline: .now() + Ayar.sure + 0.15, execute: sonra)
        }
    }
}

@main
@MainActor
enum Baslat {
    static let temsilci = Uygulama()

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let arg = CommandLine.arguments
        if let i = arg.firstIndex(of: "--test"), arg.count > i + 1 { exit(Test.calistir(arg[i + 1])) }
        app.delegate = temsilci
        app.run()
    }
}
