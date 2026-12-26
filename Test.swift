import AppKit
import SwiftUI

/// DynamicIsland --test <folder>: logic tests and a PNG of every screen in both languages.
@MainActor
enum Test {
    static func calistir(_ klasor: String) -> Int32 {
        var hata = 0
        Dil.turkce = true       // the expected strings are Turkish
        func bak(_ ad: String, _ dogru: Bool, _ ek: String = "") {
            print((dogru ? "GECTI " : "KALDI ") + ad + (ek.isEmpty ? "" : " (\(ek))"))
            if !dogru { hata += 1 }
        }

        bak("Meet bağlantısı", BaglantiBulucu.bul(["Katıl: https://meet.google.com/abc-defg-hij"])?.host == "meet.google.com")
        bak("Zoom alt alanı", BaglantiBulucu.bul([nil, "https://us02web.zoom.us/j/123?pwd=x"]) != nil)
        bak("Sahte alan reddi", BaglantiBulucu.bul(["https://zoom.us.ornek.com/j/1", "https://sahtezoom.us/j/1"]) == nil)
        bak("Süre yazımı", sureYaz(65) == "1:05" && sureYaz(3661) == "1:01:01")

        let s = Zamanlayici()
        var bitti = false
        s.bitti = { bitti = true }
        s.baslat(dakika: 5)
        bak("Zamanlayıcı başlar", s.calisiyor && s.kalan(Date()) > 298)
        s.duraklatVeyaSurdur()
        bak("Zamanlayıcı duraklar", !s.calisiyor && s.kurulu)
        s.duraklatVeyaSurdur()
        s.kontrol(Date().addingTimeInterval(301))
        bak("Zamanlayıcı biter", bitti && !s.kurulu)

        let p = Pano()
        for i in 0..<25 { p.ekle("metin \(i)") }
        p.ekle("metin 24")
        bak("Pano sınırı ve tekrar", p.ogeler.count == Pano.sinir)
        bak("Gizli pano atlanır", Pano.gizliMi(["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]))

        let ap = "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t74%; discharging; 3:06 remaining present: true\n -Örnek Buds3 pro (id=40244104)\t47%; discharging present: true\n -Fare (2) (id=9)\t100%; charged present: true\n"
        let ao = PilKaynaklari.aksesuarlar(ap)
        func cerceve(_ g: [UInt8]) -> [UInt8] {
            let c = SamsungMesaj.crc(g[...]), n = UInt16(g.count + 2)
            return [0xFD, UInt8(n & 255), UInt8(n >> 8)] + g + [UInt8(c & 255), UInt8(c >> 8), 0xDD]
        }
        bak("CRC", SamsungMesaj.crc(Array("123456789".utf8)[...]) == 0x31C3)
        let genis = cerceve([0x61, 1, 0, 70, 46, 1, 1, 0x11, 0, 9, 9]), kisa = cerceve([0x60, 1, 69, 45, 1, 1, 0x33, 88])
        var tb: [UInt8] = [7, 7] + genis + kisa.prefix(5)
        let ilkM = SamsungMesaj.ayir(&tb)
        tb += kisa.dropFirst(5)
        let ikiM = SamsungMesaj.ayir(&tb)
        bak("Galaxy Buds geniş durum", ilkM.count == 1 && SamsungMesaj.pil(ilkM[0].no, ilkM[0].icerik) == .init(sol: 70, sag: 46, kutu: nil))
        bak("Galaxy Buds bölünmüş mesaj", ikiM.count == 1 && SamsungMesaj.pil(ikiM[0].no, ikiM[0].icerik) == .init(sol: 69, sag: 45, kutu: 88))
        var bozuk = genis; bozuk[6] ^= 1
        bak("Bozuk mesaj atlanır", SamsungMesaj.ayir(&bozuk).isEmpty)
        bak("Aksesuar pilleri", ao == [.init(ad: "Örnek Buds3 pro", yuzde: 47), .init(ad: "Fare (2)", yuzde: 100, sarjda: true)], "\(ao)")
        let bi = PilKaynaklari.birlestir([Cihaz(ad: "Örnek Buds3 pro", yuzde: nil, ikon: "headphones"), Cihaz(ad: "Bilinmeyen", yuzde: nil, ikon: "x")], ao)
        bak("Piller birleşir", bi.map(\.yuzde) == [47, 100, nil] && bi[0].ikon == "headphones")
        let aj = #"{"SPBluetoothDataType":[{"device_connected":[{"AirPods":{"device_batteryLevelLeft":"80%","device_batteryLevelRight":"74%","device_batteryLevelCase":"20%"}}]}]}"#
        let ac = Cihazlar.coz(Data(aj.utf8)).first
        bak("AirPods sol, sağ, kutu", ac?.yuzde == 74 && ac?.parcalar.map(\.yuzde) == [80, 74, 20])

        bak("Spotify kimliği", SpotifyKapak.adres("spotify:track:4cOdK2wGLETKBW3PvgPWqT") != nil
            && SpotifyKapak.adres("spotify:local:a:b:1") == nil && SpotifyKapak.adres("spotify:ad:x") == nil)

        let alan = CGSize(width: 216, height: 134), video = CGSize(width: 1920, height: 1080)
        let uzak = CGRect(x: 0.6, y: 0.5, width: 0.12, height: 0.2)
        let k = Kadraj.cerceve(yuz: uzak, alan: alan, video: video)
        bak("Kadraj yüzü ortalar", abs(k.minX + uzak.midX * k.width - 108) < 1 && abs(k.minY + uzak.midY * k.height - 67) < 1)
        bak("Kadraj yüzü büyütür", abs(uzak.height * k.height / 134 - 0.5) < 0.02)
        let kose = Kadraj.cerceve(yuz: CGRect(x: 0, y: 0.8, width: 0.1, height: 0.18), alan: alan, video: video)
        bak("Kadraj köşede boşluk bırakmaz", kose.minX <= 0 && kose.minY <= 0 && kose.maxX >= 215.9 && kose.maxY >= 133.9)
        bak("Yüz yoksa geniş açı", Kadraj.cerceve(yuz: nil, alan: alan, video: video).height < 135)

        bak("En çok kullanan uygulama", Sistem.ilkSurec("  99.0 ps\n  34.6 Google Chrome Helper\n 1.0 x") == "Google Chrome Helper %35")
        bak("Disk hızı yazımı", Sistem.diskHizi(379_000_000, 4_200_000) == "O 379, Y 4,2 MB/sn" && Sistem.diskHizi(0, 90_000) == "O 0, Y 90 KB/sn")
        bak("Hız yazımı", Sistem.hiz(2_340_000) == "2,3 MB/sn" && Sistem.hiz(45_000) == "45 KB/sn" && Sistem.hiz(12) == "0 KB/sn")

        var g = DateComponents()
        (g.year, g.month, g.day, g.hour, g.minute) = (2026, 12, 21, 9, 5)
        let gun = Calendar(identifier: .gregorian).date(from: g)!
        bak("Saat ve tarih", SaatTarih.tarih(gun) == "21 Ara, Pzt" && SaatTarih.saat(gun) == "09:05", SaatTarih.tarih(gun))

        let sl = SurecOkuyucu.coz("  12   501  34.5 01:02:03   5:10.20 /usr/local/bin/python3 -m araç --gizli x\n 7 0 0.0 2-00:00:01 0:00.01 /sbin/launchd")
        bak("Süreç satırı", sl.count == 2 && sl[0].gecen == 3723 && abs(sl[0].cpuSn - 310.2) < 0.01 && sl[1].gecen == 172801)
        bak("Betik adı", SurecOkuyucu.ad(komut: "/a/python3 /b/kimodo_gen --x", yol: "/a/python3") == "kimodo_gen"
            && SurecOkuyucu.ad(komut: "/a/python3 -c gizli", yol: "/a/python3") == "python3")
        bak("Sistem süreçleri kapatılamaz", SurecOkuyucu.sistemMi("/System/Library/CoreServices/Finder.app/x") && !SurecOkuyucu.sistemMi("/Applications/A.app/x"))
        var ui = UzunIsler()
        _ = ui.guncelle([5], uygun: [5: .init(ad: "render", gecen: 700)])
        bak("Uzun iş bitişi", ui.guncelle([6], uygun: [:]).first?.ad == "render" && ui.guncelle([6], uygun: [:]).isEmpty)
        bak("Kısa iş sayılmaz", !UzunIsler.uygunMu(gecen: 60, cpuSn: 60) && !UzunIsler.uygunMu(gecen: 9000, cpuSn: 20))
        let cj = #"{"SPBluetoothDataType":[{"device_connected":[{"Fare":{"device_minorType":"Mouse","device_batteryLevelMain":"12%"}},{"Hoparlör":{"device_minorType":"Speaker"}}]}]}"#
        let cl = Cihazlar.coz(Data(cj.utf8))
        bak("Cihaz pilleri", cl.count == 2 && cl[0].yuzde == 12 && cl[1].yuzde == nil)
        bak("Renk kodu", Araclar.hex(NSColor(srgbRed: 200 / 255, green: 85 / 255, blue: 61 / 255, alpha: 1)) == "#C8553D" && Araclar.rgb("#C8553D") == (200, 85, 61))
        bak("İndirme adı", Indirmeler.temizAd(URL(fileURLWithPath: "/x/a.zip.crdownload")) == "a.zip")
        let an = Date()
        let arac = #"{"type":"user","cwd":"/a/proje","message":{"content":"x"}}"# + "\n" + #"{"type":"assistant","cwd":"/a/proje","timestamp":"2026-12-25T10:00:00Z","message":{"id":"m1","usage":{"input_tokens":10,"output_tokens":5},"content":[{"type":"tool_use"}]}}"#
        let co = ClaudeIzleyici.coz(Data(arac.utf8), dosya: "f", son: an.addingTimeInterval(-60), an: an)
        bak("Claude durumu", co?.proje == "proje" && co?.hal == .bekliyor)
        var gr: Set<String> = []
        bak("Claude token sayımı", ClaudeIzleyici.tokenler(Data((arac + "\n" + arac).utf8), sonra: "2026-12-25T09:00:00Z", gorulen: &gr) == 15)

        bak("Sayaç farkı", VeriKaydi.fark(100, 250) == 150 && VeriKaydi.fark(4_294_967_290, 10) == 16 && VeriKaydi.fark(2_000_000_000, 500) == 500)
        var vk = VeriKaydi(son: ["en0": .init(gelen: 1000, giden: 50)], acilis: 100)
        vk.isle(["en0": .init(gelen: 3000, giden: 70), "en5": .init(gelen: 900, giden: 900)], acilis: 101)
        bak("Sayaç toplar, yeni kartı baştan saymaz", vk.indirilen == 2000 && vk.yuklenen == 20)
        vk.isle(["en0": .init(gelen: 400, giden: 10)], acilis: 90_000)
        bak("Yeniden başlatınca toplam korunur", vk.indirilen == 2000 && vk.son["en0"]?.gelen == 400)
        bak("Boyut yazımı", VeriSayaci.boyut(1_240_000_000) == "1,24 GB" && VeriSayaci.boyut(86_400_000) == "86 MB" && VeriSayaci.boyut(2_340_000) == "2,3 MB")

        bak("GPU sahibi", SurecOkuyucu.gpuPid("pid 621, WindowServer") == 621 && SurecOkuyucu.gpuPid("x") == nil)
        let nt = SurecOkuyucu.ag(",bytes_in,bytes_out,\nClaude Helper.2459,9999,9999,\n,bytes_in,bytes_out,\nClaude Helper.2459,55,7,\nnode.v2.34,11,5,\n")
        bak("Ağ kullanımı son bölümden", nt.count == 2 && nt[2459]?.0 == 55 && nt[34]?.1 == 5)
        func ua(_ a: String, _ c: Double, _ w: Double) -> Uygulama_ { Uygulama_(id: a, ad: a, pidler: [1], yol: "", bellek: 0, cpu: c, gecen: 60, paket: true, watt: w) }
        let ul = [ua("a", 5, 0.02), ua("b", 90, 1.5), ua("c", 0, 0)]
        bak("Ölçüte göre sıralama", Olcut.cpu.sirala(ul).map(\.ad) == ["b", "a"] && Olcut.enerji.yazi(ul[0]) == "20 mW" && Olcut.enerji.yazi(ul[1]) == "1,5 W")
        bak("Pil sağlığı", PilAyar.saglikYazi(Data(#"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_cycle_count":217,"sppower_battery_health_maximum_capacity":"96%"}}]}"#.utf8)) == "Sağlık %96, 217 döngü")

        bak("Şehir adı", Yer.sehir(ulke: "TR", il: "İstanbul", yerlesim: "Beyoğlu") == "İstanbul"
            && Yer.sehir(ulke: "GB", il: "England", yerlesim: "London") == "London" && Yer.sehir(ulke: nil, il: nil, yerlesim: nil) == nil)
        bak("Konum yuvarlanır", Yer.yuvarla(41.012345) == 41.01 && Yer.varsayilan.havaAdresi.absoluteString.contains("latitude=41.01&longitude=28.98&"))

        let n = Notlar(kalici: false)
        n.ekle("  bir  "); n.ekle("   "); n.ekle("iki"); n.sil(0)
        bak("Notlar", n.liste == ["bir"])
        n.geriAl()
        bak("Not geri alınır", n.liste == ["iki", "bir"] && n.silinen == nil)
        p.temizle()
        bak("Pano temizleme sorar", p.temizleOnay && !p.ogeler.isEmpty)

        func tus(_ k: UInt16, _ h: String, _ m: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: 0, windowNumber: 0, context: nil,
                             characters: h, charactersIgnoringModifiers: h, isARepeat: false, keyCode: k)!
        }
        bak("Kısayol yazımı", Kisayol(tus(49, " ", [.control, .option]))?.yazi == "⌃⌥Boşluk" && Kisayol.varsayilan.yazi == "⌃⌥N")
        bak("Uygunsuz kısayol reddi", Kisayol(tus(8, "c", .command)) == nil && Kisayol(tus(8, "c", [.command, .shift])) == nil && Kisayol(tus(51, "\u{7F}", [.control, .option])) == nil)
        bak("Dar yerde AM/PM düşer", SaatTarih.sigdir("12:44\u{202F}PM", yer: 40) == "12:44" && SaatTarih.sigdir("12:44\u{202F}PM", yer: 200) == "12:44\u{202F}PM")
        bak("İzin hatası tanınır", Otomasyon.reddedildiMi("execution error: Not authorized to send Apple events to Spotify. (-1743)")
            && !Otomasyon.reddedildiMi("error (-1728)") && Otomasyon.hedef("tell application \"Spotify\" to playpause") == "Spotify")
        let ay = Ayarlar(kalici: false)
        ay.kisayolAta = { $0 == nil }
        ay.kisayolDegistir(Kisayol(kod: 1, degistirici: 0, tus: "S"))
        bak("Kullanımdaki kısayol alınmaz", ay.kisayol == .varsayilan && !ay.kisayolUyarisi.isEmpty)
        ay.kisayolDegistir(nil)
        bak("Kısayol kaldırılır", ay.kisayol == nil && ay.kisayolUyarisi.isEmpty)
        let dr = Durum(kaliciNot: false)
        let bir = URL(fileURLWithPath: "/a"), iki = URL(fileURLWithPath: "/b")
        dr.rafaEkle(bir); dr.rafaEkle(iki); dr.raftanCikar(bir)
        bak("Raftan tek dosya çıkar", dr.raf == [iki])
        dr.ayarlar.claudeSekmesi = false
        bak("Claude sekmesi gizlenir", dr.sekmeler.count == 6 && !dr.sekmeler.contains(.claude))

        Dil.turkce = false
        bak("İngilizce yazım", Y(80) == "80%" && SaatTarih.tarih(gun) == "Mon, Dec 21" && Sistem.hiz(2_340_000) == "2.3 MB/s"
            && VeriSayaci.boyut(1_240_000_000) == "1.24 GB" && Olcut.ag.ad == "Network", SaatTarih.saat(gun))
        for (dil, yer) in [(true, klasor), (false, klasor + "/en")] {
            Dil.turkce = dil
            try? FileManager.default.createDirectory(atPath: yer, withIntermediateDirectories: true)
            let d = Durum(kaliciNot: false)
            Ornek.acik = true
            d.centik = CGSize(width: 208, height: 38)       // the real notch of the 13 inch Air
            d.ornekDoldur()
            for (ad, kur) in ekranlar {
                kur(d)
                bak("Görüntü " + (dil ? "" : "en ") + ad, cek(d, yer + "/" + ad + ".png"))
            }
        }
        print(hata == 0 ? "SONUC: hepsi geçti" : "SONUC: \(hata) hata")
        return hata == 0 ? 0 : 1
    }

    private static let ekranlar: [(String, @MainActor (Durum) -> Void)] = [
        ("1-muzik", { $0.acik = true; $0.sekme = .muzik }),
        ("2-bugun", { $0.sekme = .bugun }),
        ("26-bugun-dolu", { d in
            d.takvim.tumGun = [L("Resmi tatil", "Public holiday"), "x"]
            d.takvim.liste.append(d.takvim.liste[1])
            d.hava.ornekEski(true)
        }),
        ("27-gosterge-acik", { d in
            d.hava.ornekEski(false)
            d.takvim.tumGun = []
            d.takvim.liste.removeLast()
            d.gosterge = Gosterge(ikon: "text.viewfinder", metin: L("Metin", "Text"), ek: L("Kopyalandı", "Copied"), renk: .green)
        }),
        ("3-raf", { $0.gosterge = nil; $0.sekme = .raf }),
        ("5-not", { $0.sekme = .not }),
        ("28-onaylar", { $0.notlar.sil(1); $0.pano.temizleOnay = true; $0.cikisOnay = true }),
        ("20-uzun-not", { $0.notlar.geriAl(); $0.pano.temizleOnay = false; $0.cikisOnay = false;  $0.notlar.okunan = L("Toplantıda konuşulacaklar: bahar koleksiyonunun teslim tarihleri, yeni tedarikçinin fiyat teklifi ve numune onayları. Ardından depo kapasitesini ve şubat ayı planını gözden geçir.", "To discuss in the meeting: delivery dates for the spring range, the quote from the new supplier and sample approvals. Then go over warehouse capacity and the plan for February.") }),
        ("21-ayarlar", { $0.notlar.okunan = nil; $0.sekme = .ayarlar }),
        ("22-kisayol-kaydi", { $0.ayarlar.kaydediyor = true; $0.ayarlar.uzerindeAc = false }),
        ("11-araclar", { $0.ayarlar.kaydediyor = false; $0.ayarlar.uzerindeAc = true; $0.sekme = .araclar }),
        ("12-uygulamalar", { d in
            let gb = 1_073_741_824.0
            d.surecler.liste = [
                Uygulama_(id: "a", ad: L("video-isleme", "video-render"), pidler: [], yol: "/bin/ls", bellek: 14.6 * gb, cpu: 98, gecen: 760, paket: false),
                Uygulama_(id: "/System/Applications/Calendar.app", ad: L("Takvim", "Calendar"), pidler: [], yol: "", bellek: 0.4 * gb, cpu: 1, gecen: 9000, paket: true)]
            d.surecler.olcut = .bellek
            d.surecler.hazir = true
            d.surecler.onay = "a"
            d.sistem.gorunum = .uygulamalar
            d.sekme = .sistem
        }),
        ("13-cihazlar", { d in
            d.cihazlar.liste = [
                Cihaz(ad: L("Kulaklık", "Earbuds"), yuzde: 46, ikon: "headphones", parcalar: [.init(ad: "Sol", yuzde: 78), .init(ad: "Sağ", yuzde: 46), .init(ad: "Kutu", yuzde: nil)], kulaklik: true),
                Cihaz(ad: L("Fare", "Mouse"), yuzde: 12, ikon: "computermouse.fill")]
            d.cihazlar.okundu = true
            d.sistem.gorunum = .cihazlar
        }),
        ("17-pil", { d in
            d.sekme = .pil
            let p = d.pilAyar
            (p.destekli, p.secenekler, p.sinir, p.sinirAcik, p.saglik) = (true, [80, 85, 90, 95, 100], 80, true, L("Sağlık %96, 120 döngü", "Health 96%, 120 cycles"))
            (d.pil, d.sarjda, d.doluyor) = (80, true, false)
        }),
        ("16-veri", { $0.veri.ornek(); $0.sekme = .sistem; $0.sistem.gorunum = .veri }),
        ("14-claude", { $0.sekme = .claude }),
        ("23-izin-yok", { Otomasyon.ortak.isle("Spotify", red: true); $0.sekme = .muzik; $0.ornekOynatici() }),
        ("24-kontrast", { Otomasyon.ortak.isle("Spotify", red: false); Stil.kontrastOrnek = true; $0.sekme = .araclar }),
        ("25-kapali-isaretler", { Stil.kontrastOrnek = nil; $0.acik = false; $0.araclar.ornekIsaret(true) }),
        ("6-kapali-muzik", { $0.araclar.ornekIsaret(false);  $0.acik = false; $0.sekme = .muzik }),
        ("10-kapali-saat", { $0.caliyor = false; $0.pil = 82; $0.sarjda = false; $0.doluyor = false }),
        ("29-kapali-prizde", { $0.sarjda = true; $0.pil = 80 }),
        ("18-kapali-sarjda", { $0.doluyor = true }),
        ("19-kapali-az", { $0.sarjda = false; $0.doluyor = false; $0.pil = 14 }),
        ("15-kapali-indirme", { $0.indirmeler.suan = .init(ad: "sunum-dosyasi.zip", oran: 0.64) }),
        ("7-kapali-sayac", { $0.sayac.baslat(dakika: 25) }),
        ("8-kapali-ses", { $0.gosterge = Gosterge(ikon: "speaker.wave.2.fill", oran: 0.6) }),
        ("9-kapali-kulaklik", { $0.gosterge = Gosterge(ikon: "airpods", metin: "AirPods", ek: Y(74)) })
    ]

    private static func cek(_ d: Durum, _ yol: String) -> Bool {
        let boy = NSRect(x: 0, y: 0, width: Ayar.acikBoyut.width + 40, height: d.acikBoyut.height + 20)
        let pencere = NSWindow(contentRect: boy, styleMask: .borderless, backing: .buffered, defer: false)
        pencere.isReleasedWhenClosed = false
        pencere.backgroundColor = NSColor(white: 0.55, alpha: 1)
        let v = NSHostingView(rootView: CentikGorunumu(d: d).background(Color(white: 0.55)))
        v.sizingOptions = []
        v.frame = boy
        pencere.contentView = v
        pencere.setFrameOrigin(NSPoint(x: -5000, y: -5000))
        pencere.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        defer { pencere.close() }
        guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        v.cacheDisplay(in: v.bounds, to: r)
        guard let veri = r.representation(using: .png, properties: [:]) else { return false }
        return (try? veri.write(to: URL(fileURLWithPath: yol))) != nil
    }
}
