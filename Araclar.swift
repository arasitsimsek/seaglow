import AppKit
import SwiftUI
import CoreAudio
import IOKit.pwr_mgt
import Vision

@MainActor
final class Araclar: ObservableObject {
    @Published var uyanik = false
    @Published var mikrofonKapali = false
    @Published var renkler: [String]
    @Published var kestirmeler: [String]?       // nil: liste kapalı
    var goster: ((Gosterge, Double) -> Void)?
    var paneliKapat: (() -> Void)?
    private var guc: IOPMAssertionID = 0
    private let kalici: Bool

    init(kalici: Bool = true) {
        self.kalici = kalici
        renkler = kalici ? (UserDefaults.standard.stringArray(forKey: "renkler") ?? []) : []
    }

    // MARK: Uyanık tut

    func uyanikDegistir() {
        if uyanik {
            IOPMAssertionRelease(guc)
            uyanik = false
        } else {
            uyanik = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn), "Çentik: uyanık tut" as CFString, &guc) == kIOReturnSuccess
        }
    }

    // MARK: Karanlık mod ve kilit

    func karanlikDegistir() {
        Betik.calistir("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode") { _ in }
    }

    private typealias Kilit = @convention(c) () -> Int32

    func kilitle() {
        paneliKapat?()
        if let k = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY), let s = dlsym(k, "SACLockScreenImmediate") {
            _ = unsafeBitCast(s, to: Kilit.self)()
        } else {
            DispatchQueue.global().async { _ = komutCiktisi("/usr/bin/pmset", ["displaysleepnow"]) }
        }
    }

    // MARK: Mikrofon

    private var mikrofon: AudioObjectID? {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioObjectID(0), boy = UInt32(4)
        let r = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &boy, &id)
        return r == noErr && id != 0 ? id : nil
    }
    private var sessizAdres: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeInput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    func mikrofonOku() {
        guard let m = mikrofon else { return }
        var a = sessizAdres, v = UInt32(0), boy = UInt32(4)
        if AudioObjectGetPropertyData(m, &a, 0, nil, &boy, &v) == noErr { mikrofonKapali = v != 0 }
    }

    func mikrofonDegistir() {
        mikrofonOku()
        guard let m = mikrofon else { return }
        var a = sessizAdres, v: UInt32 = mikrofonKapali ? 0 : 1
        if AudioObjectSetPropertyData(m, &a, 0, nil, 4, &v) == noErr {
            mikrofonOku()
        } else {
            goster?(Gosterge(ikon: "mic.slash.fill", metin: "Mikrofon", ek: "Olmuyor", renk: .red), 2.5)
        }
    }

    // MARK: Ekran

    func ekranAlintisi() {
        paneliKapat?()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.6) {
            _ = komutCiktisi("/usr/sbin/screencapture", ["-ic"])
        }
    }

    func metinAl() {
        paneliKapat?()
        let dosya = FileManager.default.temporaryDirectory.appendingPathComponent("centik-\(UUID().uuidString).png")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.6) { [weak self] in
            _ = komutCiktisi("/usr/sbin/screencapture", ["-i", dosya.path])
            defer { try? FileManager.default.removeItem(at: dosya) }
            guard let g = NSImage(contentsOf: dosya)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let metin = Self.metin(g)
            Task { @MainActor in
                if metin.isEmpty {
                    self?.goster?(Gosterge(ikon: "text.viewfinder", metin: "Metin", ek: "Yok", renk: .orange), 2.5)
                } else {
                    Self.panoya(metin)
                    self?.goster?(Gosterge(ikon: "text.viewfinder", metin: "Metin", ek: "Kopyalandı", renk: .green), 2.5)
                }
            }
        }
    }

    nonisolated static func metin(_ g: CGImage) -> String {
        let i = VNRecognizeTextRequest()
        i.recognitionLevel = .accurate
        i.usesLanguageCorrection = true
        let var_ = (try? i.supportedRecognitionLanguages()) ?? []
        i.recognitionLanguages = ["tr-TR", "en-US"].filter { var_.contains($0) }
        try? VNImageRequestHandler(cgImage: g).perform([i])
        return (i.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    static func panoya(_ m: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(m, forType: .string)
    }

    // MARK: Renk

    nonisolated static func hex(_ c: NSColor) -> String? {
        guard let s = c.usingColorSpace(.sRGB) else { return nil }
        func b(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", b(s.redComponent), b(s.greenComponent), b(s.blueComponent))
    }

    nonisolated static func rgb(_ h: String) -> (Int, Int, Int) {
        let n = Int(h.dropFirst(), radix: 16) ?? 0
        return (n >> 16 & 255, n >> 8 & 255, n & 255)
    }

    func renkEkle(_ h: String) {
        renkler = Array(([h] + renkler.filter { $0 != h }).prefix(4))
        if kalici { UserDefaults.standard.set(renkler, forKey: "renkler") }
    }

    func renkSec() {
        paneliKapat?()
        NSColorSampler().show { [weak self] c in
            guard let c, let h = Self.hex(c) else { return }
            Task { @MainActor in
                self?.renkEkle(h)
                Self.panoya(h)
                self?.goster?(Gosterge(ikon: "eyedropper", metin: h, ek: "Kopyalandı", renk: .green), 2.5)
            }
        }
    }

    // MARK: Kestirmeler

    func kestirmeleriAc() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let v = komutCiktisi("/usr/bin/shortcuts", ["list"]) ?? Data()
            let l = String(decoding: v, as: UTF8.self).split(separator: "\n").map(String.init)
            Task { @MainActor in self?.kestirmeler = l }
        }
    }

    func kestirmeCalistir(_ ad: String) {
        DispatchQueue.global(qos: .userInitiated).async { _ = komutCiktisi("/usr/bin/shortcuts", ["run", ad]) }
        goster?(Gosterge(ikon: "bolt.fill", metin: ad, ek: "Başladı", renk: .green), 2)
    }
}

// MARK: - Araçlar sekmesi

struct AraclarSekmesi: View {
    @ObservedObject var a: Araclar
    var ayna: () -> Void

    var body: some View {
        if let k = a.kestirmeler { kestirme(k) } else {
            HStack(spacing: 8) {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        kutu("cup.and.saucer.fill", "Uyanık tut", a.uyanik) { a.uyanikDegistir() }
                        kutu("moon.fill", "Karanlık mod") { a.karanlikDegistir() }
                        kutu("rectangle.dashed", "Ekran alıntısı") { a.ekranAlintisi() }
                        kutu("camera.fill", "Ayna", eylem: ayna)
                    }
                    HStack(spacing: 8) {
                        kutu("mic.slash.fill", a.mikrofonKapali ? "Mikrofon kapalı" : "Mikrofonu kapat", a.mikrofonKapali) { a.mikrofonDegistir() }
                        kutu("text.viewfinder", "Metin al") { a.metinAl() }
                        kutu("lock.fill", "Ekranı kilitle") { a.kilitle() }
                        kutu("bolt.fill", "Kestirmeler") { a.kestirmeleriAc() }
                    }
                }
                renk.frame(width: 156)
            }
            .onAppear { a.mikrofonOku() }
        }
    }

    private func kutu(_ ikon: String, _ ad: String, _ acik: Bool = false, eylem: @escaping () -> Void) -> some View {
        Button(action: eylem) {
            VStack(spacing: 5) {
                Image(systemName: ikon).font(.system(size: 16)).frame(height: 20)
                Text(ad).font(.system(size: 11)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundColor(acik ? .black : .white)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(acik ? Color(red: 0.95, green: 0.85, blue: 0.64) : Color.white.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var renk: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Renk seçici").font(.system(size: 11)).foregroundColor(.white.opacity(0.6))
                Spacer()
                Button { a.renkSec() } label: {
                    Image(systemName: "eyedropper").font(.system(size: 13)).frame(width: 24, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Ekrandan renk seç")
            }
            if let ilk = a.renkler.first {
                HStack(spacing: 6) {
                    ForEach(a.renkler, id: \.self) { h in
                        let (r, g, b) = Araclar.rgb(h)
                        Button { Araclar.panoya(h); a.renkEkle(h) } label: {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.2)))
                                .frame(width: 27, height: 27)
                        }
                        .buttonStyle(.plain).help("Kopyala: \(h)").accessibilityLabel("\(h) kopyala")
                    }
                }
                let (r, g, b) = Araclar.rgb(ilk)
                Text(ilk).font(.system(size: 15, weight: .semibold).monospacedDigit())
                Text("\(r), \(g), \(b)").font(.system(size: 11)).foregroundColor(.white.opacity(0.6))
            } else {
                Spacer(minLength: 0)
                Hap(ad: "Renk seç", dolu: true) { a.renkSec() }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.08)))
    }

    private func kestirme(_ k: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(k.isEmpty ? "Kestirmeler uygulamasında kestirmen yok" : "Hangisini çalıştırayım?")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Hap(ad: "Geri") { a.kestirmeler = nil }
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(k, id: \.self) { ad in
                        Button { a.kestirmeCalistir(ad) } label: {
                            Text(ad).font(.system(size: 12)).lineLimit(1).padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.1)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - Sistem sekmesinin üç görünümü

struct SistemKapsayici: View {
    @ObservedObject var s: Sistem
    @ObservedObject var surecler: Surecler
    @ObservedObject var cihazlar: Cihazlar
    @ObservedObject var veri: VeriSayaci

    var body: some View {
        HStack(spacing: 8) {
            VStack(spacing: 6) {
                sec("gauge.with.dots.needle.50percent", "Özet", .ozet)
                sec("list.bullet", "Uygulamalar", .uygulamalar)
                sec("headphones", "Cihazlar", .cihazlar)
                sec("arrow.up.arrow.down", "İnternet sayacı", .veri)
            }
            switch s.gorunum {
            case .ozet: SistemSekmesi(s: s, veri: veri) { o in
                surecler.olcut = o
                s.gorunum = .uygulamalar
            }
            case .veri: VeriSayaciGorunumu(v: veri, s: s)
            case .uygulamalar: uygulamalar.onAppear { surecler.olc(liste: true) }
            case .cihazlar: cihaz.onAppear { cihazlar.oku() }
            }
        }
    }

    private func sec(_ ikon: String, _ ad: String, _ g: Sistem.Gorunum) -> some View {
        Button { s.gorunum = g } label: {
            Image(systemName: ikon).font(.system(size: 12, weight: .semibold))
                .frame(width: 30).frame(maxHeight: .infinity)
                .foregroundColor(.white.opacity(s.gorunum == g ? 1 : 0.5))
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(s.gorunum == g ? 0.18 : 0.05)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(ad).accessibilityLabel(ad)
    }

    private var uygulamalar: some View {
        let l = surecler.sirali
        let tavan = surecler.olcut == .bellek ? Sistem.ramToplam : max(l.first.map(surecler.olcut.deger) ?? 1, 0.0001)
        return VStack(spacing: 8) {
            HStack(spacing: 5) {
                ForEach(Olcut.allCases, id: \.self) { o in
                    Hap(ad: o.rawValue, dolu: surecler.olcut == o) {
                        surecler.olcut = o
                        surecler.olc(liste: true)
                    }
                }
                Spacer()
                Text(aciklama).font(.system(size: 10)).foregroundColor(.white.opacity(0.6))
            }
            ScrollView {
                VStack(spacing: 0) {
                    if !surecler.hazir || l.isEmpty { bos(surecler.hazir ? "Şu an kullanan yok" : "Ölçülüyor") }
                    else { ForEach(l) { satir($0, tavan) } }
                }
                .padding(.horizontal, 12)
            }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))
        }
    }

    private var aciklama: String {
        switch surecler.olcut {
        case .cpu: return "%100 = bir çekirdek"
        case .bellek: return "Toplam \(Int(Sistem.ramToplam / 1_073_741_824)) GB"
        case .enerji: return "İşlemcinin çektiği güç"
        default: return "Son birkaç saniye"
        }
    }

    private func satir(_ u: Uygulama_, _ tavan: Double) -> some View {
        let o = surecler.olcut, oran = o.deger(u) / tavan
        return HStack(spacing: 10) {
            simge(u).resizable().frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(u.ad).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(o.alt(u)).font(.system(size: 10).monospacedDigit()).foregroundColor(.white.opacity(0.6)).lineLimit(1)
            }
            .frame(width: 214, alignment: .leading)
            cubuk(oran, uyar: o == .bellek && oran > 0.5)
            Text(o.yazi(u)).font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundColor(o == .bellek && oran > 0.5 ? .orange : .white).lineLimit(1)
                .frame(width: 78, alignment: .trailing)
            if u.kapatilir {
                Button { surecler.kapat(u) } label: {
                    Text(surecler.onay == u.id ? "Emin misin?" : "Kapat")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 82, height: 24)
                        .background(Capsule().fill(surecler.onay == u.id ? Color.red : Color.white.opacity(0.14)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).accessibilityLabel("\(u.ad) uygulamasını kapat")
            } else {
                Text("Sistem").font(.system(size: 11)).foregroundColor(.white.opacity(0.45)).frame(width: 82)
            }
        }
        .frame(height: 41)
    }

    private func simge(_ u: Uygulama_) -> Image {
        Image(nsImage: NSWorkspace.shared.icon(forFile: u.paket ? u.id : u.yol))
    }

    private func cubuk(_ o: Double, uyar: Bool) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16))
                Capsule().fill(uyar ? Color.orange : Color.purple).frame(width: g.size.width * CGFloat(min(max(o, 0), 1)))
            }
            .frame(height: 5).frame(maxHeight: .infinity)
        }
    }

    private var cihaz: some View {
        ScrollView {
            VStack(spacing: 0) {
                if cihazlar.liste.isEmpty { bos(cihazlar.okundu ? "Bağlı Bluetooth cihazı yok" : "Cihazlar okunuyor") }
                ForEach(cihazlar.liste) { c in
                    HStack(spacing: 12) {
                        Image(systemName: c.ikon).font(.system(size: 17)).frame(width: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.ad).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            if c.parcalar.contains(where: { $0.ad == "Kutu" && $0.yuzde == nil }) {
                                Text("Kutu pili, kulaklık kutudayken gelir").font(.system(size: 10)).foregroundColor(.white.opacity(0.6))
                            }
                        }
                        Spacer()
                        if c.sarjda { Image(systemName: "bolt.fill").font(.system(size: 11)).foregroundColor(.green) }
                        if !c.parcalar.isEmpty {
                            ForEach(c.parcalar, id: \.ad) { p in
                                VStack(spacing: 1) {
                                    Text(p.ad).font(.system(size: 10)).foregroundColor(.white.opacity(0.6))
                                    yuzde(p.yuzde)
                                }
                                .frame(width: 50)
                                .accessibilityElement(children: .combine)
                            }
                        } else {
                            if cihazlar.bleIzni != .allowedAlways, c.yuzde == nil || (c.kulaklik && !c.apple) {
                                Hap(ad: cihazlar.bleIzni == .denied ? "Ayarları aç" : c.yuzde == nil ? "Bluetooth izni ver" : "Sol, sağ ve kutuyu göster") {
                                    cihazlar.bleBaslat()
                                }
                            }
                            if c.yuzde == nil {
                                Text("Pil bilgisi gelmedi").font(.system(size: 12)).foregroundColor(.white.opacity(0.6))
                            } else {
                                yuzde(c.yuzde)
                            }
                        }
                    }
                    .frame(height: 46)
                }
            }
            .padding(.horizontal, 14)
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))
    }

    private func yuzde(_ y: Int?) -> some View {
        Text(y.map { "%\($0)" } ?? "-")
            .font(.system(size: 15, weight: .semibold).monospacedDigit())
            .foregroundColor(y.map { $0 <= 20 ? .red : .green } ?? .white.opacity(0.5))
    }

    private func bos(_ m: String) -> some View {
        Text(m).font(.system(size: 13)).foregroundColor(.white.opacity(0.6)).frame(maxWidth: .infinity).padding(.top, 50)
    }
}

// MARK: - Claude sekmesi

struct ClaudeSekmesi: View {
    @ObservedObject var c: ClaudeIzleyici

    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 0) {
                if c.oturumlar.isEmpty {
                    Text(c.okundu ? "Son 24 saatte Claude Code oturumu yok" : "Oturumlar okunuyor")
                        .font(.system(size: 13)).foregroundColor(.white.opacity(0.6)).frame(maxHeight: .infinity)
                }
                ForEach(c.oturumlar) { o in
                    HStack(spacing: 11) {
                        Circle().fill(renk(o.hal)).frame(width: 8, height: 8)
                        Text(o.proje).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Spacer()
                        Text(yazi(o)).font(.system(size: 12)).foregroundColor(renk(o.hal))
                    }
                    .frame(maxHeight: .infinity)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.07)))
            VStack(alignment: .leading, spacing: 4) {
                Text("Son 5 saat").font(.system(size: 11)).foregroundColor(.white.opacity(0.6))
                Text(ClaudeIzleyici.kisa(c.token)).font(.system(size: 26, weight: .semibold).monospacedDigit())
                Text("token, bu Mac'te").font(.system(size: 12)).foregroundColor(.white.opacity(0.6))
                Spacer(minLength: 0)
                Text("B: bin, M: milyon").font(.system(size: 10)).foregroundColor(.white.opacity(0.5))
            }
            .padding(14)
            .frame(width: 170, alignment: .leading).frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.07)))
        }
        .onAppear { c.oku() }
    }

    private func renk(_ h: ClaudeOturumu.Hal) -> Color {
        switch h {
        case .calisiyor: return Color(red: 0.55, green: 0.73, blue: 1)
        case .bekliyor: return .orange
        case .bitti: return .green
        }
    }

    private func yazi(_ o: ClaudeOturumu) -> String {
        let s = sureKisa(Date().timeIntervalSince(o.sonHareket))
        switch o.hal {
        case .calisiyor: return "Çalışıyor"
        case .bekliyor: return "Onay bekliyor olabilir, \(s)"
        case .bitti: return "Bitti, \(s) önce"
        }
    }
}
