import AppKit
import EventKit
import AVFoundation

/// DynamicIsland --canli <folder>: tests with the real window and real services. Only the pointer position is faked.
@MainActor
enum CanliTest {
    private static var hata = 0

    private static func bak(_ ad: String, _ dogru: Bool, _ ek: String = "") {
        print((dogru ? "GECTI " : "KALDI ") + ad + (ek.isEmpty ? "" : " (\(ek))"))
        if !dogru { hata += 1 }
    }

    private static func bekle(_ sn: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(sn * 1_000_000_000))
    }

    private static func ses(_ kod: String) async -> String {
        await withCheckedContinuation { c in
            Betik.calistir(kod) { c.resume(returning: $0) }
        }
    }

    static func calistir(_ u: Uygulama, _ klasor: String) async {
        let d = u.durum
        let p = u.panel!
        let ekran = u.ekran!
        let disari = NSPoint(x: ekran.frame.midX, y: ekran.frame.midY)
        let iceri = NSPoint(x: ekran.frame.midX, y: ekran.frame.maxY - 5)
        u.fareKonumu = { disari }
        u.fareyiDegerlendir()
        await bekle(1.5)

        bak("Çentik bulundu", ekran.safeAreaInsets.top > 0,
            "çentik \(Int(d.centik.width))x\(Int(d.centik.height)), ekran \(Int(ekran.frame.width))x\(Int(ekran.frame.height))")
        bak("Pencere görünür, menü çubuğunun üstünde", p.isVisible && p.level.rawValue > NSWindow.Level.mainMenu.rawValue)
        for _ in 0..<12 where p.frame != u.cerceve(acik: false) { await bekle(0.25) }
        bak("Kapalı boyut", !d.acik && p.frame == u.cerceve(acik: false), "pencere \(p.frame), beklenen \(u.cerceve(acik: false))")

        u.fareKonumu = { iceri }
        u.fareyiDegerlendir()
        await bekle(1)
        bak("Fare gelince açılır", d.acik && p.frame.size == Ayar.acikBoyut)
        bak("Ekranın üst ortasında", abs(p.frame.midX - ekran.frame.midX) < 1 && p.frame.maxY == ekran.frame.maxY)
        cek(p, klasor + "/canli-acik.png")
        print("BILGI kapalı kanat: \(d.kanat), \(d.saatYazi) | \(d.tarihYazi)")
        bak("Pil okunur", d.pil > 0, "%\(d.pil), \(d.sarjda ? "şarjda" : "pilde")")

        u.fareKonumu = { disari }
        u.fareyiDegerlendir()
        await bekle(1)
        bak("Fare gidince kapanır", !d.acik && p.frame == u.cerceve(acik: false))

        d.hedefte = true
        d.suruklemeDegisti?(true)
        await bekle(0.8)
        bak("Dosya sürüklenince raf açılır", d.acik && d.sekme == .raf)
        d.hedefte = false
        d.suruklemeDegisti?(false)
        await bekle(1.5)
        bak("Sürükleme bitince kapanır", !d.acik)

        u.fareKonumu = { iceri }
        u.fareyiDegerlendir()
        d.sekme = .not
        await bekle(0.6)
        d.klavyeIste?()
        let eskiTaslak = d.notlar.taslak
        d.notlar.taslak = "deneme"
        await bekle(0.8)
        bak("Not alanı klavyeyi alır", p.isKeyWindow && p.firstResponder is NSTextView)
        u.fareKonumu = { disari }
        u.fareyiDegerlendir()
        await bekle(0.6)
        bak("Yazarken kapanmaz", d.acik)
        d.kapatIste?()
        await bekle(1)
        bak("Esc klavyeyi geri verir", !d.acik && !p.isKeyWindow)
        d.notlar.taslak = eskiTaslak
        d.sekme = .muzik

        func tus(_ k: UInt16, _ h: String, _ m: NSEvent.ModifierFlags = []) -> Bool {
            u.tusIsle(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: 0, windowNumber: p.windowNumber,
                                       context: nil, characters: h, charactersIgnoringModifiers: h, isARepeat: false, keyCode: k)!)
        }
        bak("Kısayol kaydı", u.kisayolKayitli, d.ayarlar.kisayol?.yazi ?? "yok")
        u.kisayolBasildi()
        await bekle(1)
        u.fareyiDegerlendir()
        await bekle(0.6)
        bak("Kısayolla açılır, fare dışarıdayken açık kalır", d.acik && p.isKeyWindow)
        bak("⌘3 rafa gider", tus(20, "3", .command) && d.sekme == .raf)
        bak("Sağ ok nota gider", tus(124, "") && d.sekme == .not)
        await bekle(0.6)
        bak("Klavyeyle gelince not alanı odaklanır", p.firstResponder is NSTextView)
        bak("Boş not alanı okları tutmaz", tus(124, "") && d.sekme == .araclar)
        bak("⌘, ayarları açar", tus(43, ",", .command) && d.sekme == .ayarlar)
        await bekle(0.5)
        d.ayarlar.kaydediyor = true
        bak("Kayıtta geçersiz tuş uyarır", tus(8, "c", .command) && d.ayarlar.kaydediyor && !d.ayarlar.kisayolUyarisi.isEmpty)
        bak("Kayıttan vazgeçilir", tus(53, "") && !d.ayarlar.kaydediyor && d.acik && d.ayarlar.kisayolUyarisi.isEmpty)
        bak("macOS kısayolu ayırt edilir", !Kisayol.varsayilan.sistemKullaniyor)
        await bekle(0.3)
        cek(p, klasor + "/canli-ayarlar.png")
        bak("Esc kapatır", tus(53, "") && !d.acik)
        await bekle(1)
        bak("Klavye önceki uygulamaya döner", !p.isKeyWindow)
        u.kisayolBasildi()
        await bekle(0.8)
        u.fareKonumu = { iceri }
        _ = tus(53, "")
        await bekle(1.2)
        u.fareyiDegerlendir()
        await bekle(0.5)
        bak("Esc sonrası fare üstündeyken geri açılmaz", !d.acik)
        u.fareKonumu = { disari }
        await bekle(0.5)
        u.fareKonumu = { iceri }
        u.fareyiDegerlendir()
        await bekle(0.8)
        bak("Fare çıkıp gelince yine açılır", d.acik && !p.isKeyWindow && !d.klavyede)
        u.kisayolBasildi()
        await bekle(0.4)
        bak("Fareyle açıkken kısayol klavyeyi alır", d.acik && p.isKeyWindow && d.klavyede)
        u.kisayolBasildi()
        await bekle(0.8)
        bak("İkinci basış kapatır", !d.acik && !d.klavyede)
        u.fareKonumu = { disari }
        await bekle(0.6)
        let uz = d.ayarlar.uzerindeAc
        d.ayarlar.uzerindeAc = false
        u.fareKonumu = { iceri }
        u.fareyiDegerlendir()
        await bekle(0.6)
        let kapaliKaldi = !d.acik
        d.acIste?()
        await bekle(0.8)
        bak("Üstüne gelince açma kapatılabilir, tıklama açar", kapaliKaldi && d.acik)
        d.ayarlar.uzerindeAc = uz
        u.fareKonumu = { disari }
        u.fareyiDegerlendir()
        await bekle(1)
        d.ayarlar.girisOku()
        let ilkGiris = d.ayarlar.giris
        if ilkGiris == .enabled || ilkGiris == .notRegistered || ilkGiris == .notFound {
            d.ayarlar.girisDegistir()
            let ara = d.ayarlar.giris
            if (ara == .enabled) != (ilkGiris == .enabled) { d.ayarlar.girisDegistir() }
            bak("Mac açılınca başlat açılıp kapanır", (ara == .enabled) != (ilkGiris == .enabled) && (d.ayarlar.giris == .enabled) == (ilkGiris == .enabled),
                "ilk \(ilkGiris.rawValue), ara \(ara.rawValue), son \(d.ayarlar.giris.rawValue)")
        } else { print("ATLANDI Mac açılınca başlat (durum \(ilkGiris.rawValue))") }

        if Oynatici.spotify.acikMi {
            bak("Açık Spotify'dan bilgi gelir", !d.parca.isEmpty && d.sureSn > 0, d.kapak == nil ? "kapak yok" : "kapak geldi")
            u.fareKonumu = { iceri }
            u.fareyiDegerlendir()
            await bekle(1)
            cek(p, klasor + "/canli-spotify.png")
            u.fareKonumu = { disari }
            u.fareyiDegerlendir()
            await bekle(1)
        }
        // Same notification Spotify sends, with a real track ID. Does not affect playback.
        d.guncelle(.spotify, ad: "Kapak testi", kisi: "Dinamik Ada", hal: "Paused",
                   kimlik: "spotify:track:4cOdK2wGLETKBW3PvgPWqT", sure: 213, konum: 60)
        for _ in 0..<20 where d.kapak == nil { await bekle(0.5) }
        bak("Spotify kapağı iner", d.kapak != nil, d.kapak.map { "\(Int($0.size.width))x\(Int($0.size.height))" } ?? "yok")
        u.fareKonumu = { iceri }
        u.fareyiDegerlendir()
        await bekle(1)
        cek(p, klasor + "/canli-kapak.png")
        u.fareKonumu = { disari }
        u.fareyiDegerlendir()
        await bekle(1)

        u.fareKonumu = { iceri }
        d.sekme = .sistem
        u.fareyiDegerlendir()
        await bekle(6)
        let s = d.sistem
        bak("İşlemci", s.cpu.map { $0 >= 0 && $0 <= 100 } ?? false, "%\(Int(s.cpu ?? -1)), \(s.enCok)")
        bak("Bellek", s.ram > 1e9 && s.ram < Sistem.ramToplam, "\(Sistem.ondalik(s.ram / 1_073_741_824)) GB, baskı \(s.ramBaski)")
        bak("Ekran kartı", s.gpu != nil && s.gpuBellek != nil, "%\(Int(s.gpu ?? -1)), \(Sistem.ondalik((s.gpuBellek ?? 0) / 1_073_741_824)) GB")
        bak("Çip sıcaklığı", s.sicaklik != nil, "\(s.sicaklik ?? -1), pil \(s.pilSicaklik ?? -1)")
        bak("Enerji", s.watt != nil || s.prizde, "\(s.watt ?? -1) W, \(s.prizde ? "prizde" : "pilde")")
        bak("Disk", s.diskBos > 0 && s.okuma != nil, "\(Int(s.diskBos / 1e9)) GB boş, okuma \(Sistem.hiz(s.okuma)), yazma \(Sistem.hiz(s.yazma))")
        bak("Ağ", s.indirme != nil, "iniş \(Sistem.hiz(s.indirme)), çıkış \(Sistem.hiz(s.yukleme))")
        cek(p, klasor + "/canli-sistem.png")
        d.sekme = .muzik
        u.fareKonumu = { disari }
        u.fareyiDegerlendir()
        await bekle(1)

        d.hava.yenile()
        d.cihazlar.oku()
        d.claude.oku()
        d.surecler.olc(liste: true)
        await bekle(6)
        bak("Hava durumu gelir", d.hava.durum != nil, d.hava.durum.map { "\($0.derece)°, \(HavaDurumu.ad($0.kod)), \($0.saatler.count) saat" } ?? "yok")
        for o in Olcut.allCases {
            d.surecler.olcut = o
            for _ in 0..<3 { d.surecler.olc(liste: true); await bekle(2.2) }
            let l = d.surecler.sirali
            bak("Kim yiyor: " + o.ad, d.surecler.hazir && (o == .disk || !l.isEmpty), l.prefix(3).map { "\($0.ad) \(o.yazi($0))" }.joined(separator: ", "))
        }
        let ps = PilServisi()
        if ps.destekli, ps.acik, let ilk = ps.sinir, ilk < 100 {
            let gecici = ilk == 85 ? 90 : 85
            let oldu = ps.sinirYaz(gecici)
            let geri = ps.sinirYaz(ilk)
            bak("Şarj sınırı değişir ve geri alınır", oldu && geri && ps.sinir == ilk && ps.acik, "%\(ilk), seçenekler \(ps.secenekler)")
        } else { print("ATLANDI Şarj sınırı (kapalı ya da desteklenmiyor)") }
        u.fareKonumu = { iceri }
        d.surecler.olcut = .cpu
        d.sistem.gorunum = .uygulamalar
        d.sekme = .sistem
        u.fareyiDegerlendir()
        await bekle(5)
        bak("Panel uzar", p.frame.height == 350 && p.frame.maxY == ekran.frame.maxY)
        cek(p, klasor + "/canli-kimyiyor.png")
        d.sekme = .pil
        await bekle(4)
        bak("Panel kısalır", p.frame.size == Ayar.acikBoyut, "\(p.frame.size)")
        cek(p, klasor + "/canli-pil.png")
        d.sistem.gorunum = .ozet
        d.sekme = .muzik
        u.fareKonumu = { disari }
        u.fareyiDegerlendir()
        await bekle(1)
        bak("Cihazlar okunur", d.cihazlar.okundu, d.cihazlar.liste.map { "\($0.ad): \($0.yuzde.map { "%\($0)" } ?? "bilinmiyor") \($0.parcalar.map { "\($0.ad) \($0.yuzde ?? -1)" })" }.joined(separator: ", "))
        u.fareKonumu = { iceri }
        print("BILGI Bluetooth izni: \(d.cihazlar.bleIzni == .allowedAlways ? "var" : "yok")")
        d.sistem.gorunum = .cihazlar
        d.sekme = .sistem
        u.fareyiDegerlendir()
        await bekle(2)
        cek(p, klasor + "/canli-cihazlar.png")
        d.sistem.gorunum = .ozet
        d.sekme = .muzik
        u.fareKonumu = { disari }
        u.fareyiDegerlendir()
        await bekle(1)
        bak("Claude kayıtları okunur", d.claude.okundu, "\(d.claude.oturumlar.count) oturum")
        let vs = VeriSayaci(anahtar: nil)
        vs.baslatVeyaDuraklat()
        if let (g, _) = try? await URLSession.shared.data(from: URL(string: "https://speed.cloudflare.com/__down?bytes=5000000")!) {
            await bekle(1.5)
            vs.olc()
            bak("İnternet sayacı", vs.kayit.indirilen >= Double(g.count) * 0.98, "\(VeriSayaci.boyut(Double(g.count))) indirildi, sayaç \(VeriSayaci.boyut(vs.kayit.indirilen))")
        } else { print("ATLANDI İnternet sayacı (indirme yapılamadı)") }
        vs.baslatVeyaDuraklat()
        let durak = vs.kayit.toplam
        vs.olc()
        bak("Sayaç duraklar", vs.kayit.toplam == durak && !vs.kayit.calisiyor)
        vs.sifirla()
        bak("Sıfırlama onay ister", vs.kayit.toplam == durak && vs.sifirlaOnay)
        vs.sifirla()
        bak("Sayaç sıfırlanır", vs.kayit.toplam == 0 && vs.kayit.baslangic == nil)
        d.araclar.uyanikDegistir()
        bak("Uyanık tut açılır", d.araclar.uyanik)
        d.araclar.uyanikDegistir()
        bak("Uyanık tut kapanır", !d.araclar.uyanik)
        let resim = NSImage(size: NSSize(width: 420, height: 90), flipped: false) { r in
            NSColor.white.setFill(); r.fill()
            ("Çentik deneme 42" as NSString).draw(at: NSPoint(x: 20, y: 25), withAttributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black])
            return true
        }
        let okunan = resim.cgImage(forProposedRect: nil, context: nil, hints: nil).map(Araclar.metin) ?? ""
        bak("Görselden metin okunur", okunan.contains("42") && okunan.lowercased().contains("deneme"), okunan)
        let indirmeKlasoru = FileManager.default.temporaryDirectory.appendingPathComponent("dynamic-island-indirme-\(getpid())")
        try? FileManager.default.createDirectory(at: indirmeKlasoru, withIntermediateDirectories: true)
        let di = Indirmeler()
        var inen = ""
        di.bitti = { inen = $0 }
        di.basla(indirmeKlasoru)
        await bekle(0.5)
        let ip = Progress(totalUnitCount: 100)
        ip.kind = .file
        ip.fileOperationKind = .downloading
        ip.fileURL = indirmeKlasoru.appendingPathComponent("deneme.zip.crdownload")
        ip.publish()
        ip.completedUnitCount = 40
        await bekle(1.5)
        di.olc()
        bak("İndirme yüzdesi", di.suan?.ad == "deneme.zip" && abs((di.suan?.oran ?? 0) - 0.4) < 0.02, "\(di.suan?.oran ?? -1), ad: \(di.suan?.ad ?? "yok")")
        ip.completedUnitCount = 100
        await bekle(0.6)
        ip.unpublish()
        await bekle(1)
        bak("İndirme bitişi", inen == "deneme.zip" && di.suan == nil, "ad: \(inen), kalan: \(di.suan?.oran ?? -1)")
        try? FileManager.default.removeItem(at: indirmeKlasoru)

        let eski = Int(await ses("output volume of (get volume settings)"))
        if let eski {
            _ = await ses("set volume output volume \(eski >= 50 ? eski - 7 : eski + 7)")
            await bekle(0.4)
            let g = d.gosterge
            cek(p, klasor + "/canli-ses.png")
            _ = await ses("set volume output volume \(eski)")
            bak("Ses göstergesi", g?.oran != nil)
            await bekle(2.2)
            bak("Gösterge kendiliğinden kapanır", d.gosterge == nil)
        } else {
            print("ATLANDI Ses göstergesi (bu çıkışın ses ayarı yok)")
        }

        bak("Parlaklık okunur", d.parlaklik.okunan != nil, d.parlaklik.okunan.map { "%\(Int($0 * 100))" } ?? "yok")
        let dosya = URL(fileURLWithPath: "/etc/hosts")
        bak("AirDrop kullanılabilir", NSSharingService(named: .sendViaAirDrop)?.canPerform(withItems: [dosya]) == true)
        print("BILGI takvim izni: \(EKEventStore.authorizationStatus(for: .event) == .fullAccess ? "var" : "yok")")
        print("BILGI konum izni: \(d.hava.izinli ? "var" : "yok"), hava yeri: \(d.hava.yer.ad)")
        print("BILGI kamera izni: \(AVCaptureDevice.authorizationStatus(for: .video) == .authorized ? "var" : "yok")")
        print("BILGI kamera: \(AVCaptureDevice.default(for: .video)?.localizedName ?? "bulunamadı")")
        if let k = AVCaptureDevice.default(for: .video) {
            print("BILGI Center Stage: \(KameraKatmani.centerStageBicimi(k) == nil ? "desteklenmiyor" : "destekleniyor")")
        }
        print(hata == 0 ? "SONUC: hepsi geçti" : "SONUC: \(hata) hata")
        exit(hata == 0 ? 0 : 1)
    }

    private static func cek(_ p: NSPanel, _ yol: String) {
        guard let v = p.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: r)
        try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: yol))
    }
}
