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
    @Published var kestirmeler: [String]?       // nil: list is closed
    var goster: ((Gosterge, Double) -> Void)?
    var paneliKapat: (() -> Void)?
    private var guc: IOPMAssertionID = 0
    private let kalici: Bool

    init(kalici: Bool = true) {
        self.kalici = kalici
        renkler = kalici ? (UserDefaults.standard.stringArray(forKey: "renkler") ?? []) : []
    }

    func ornekIsaret(_ v: Bool) { uyanik = v; mikrofonKapali = v }

    // MARK: Keep awake

    func uyanikDegistir() {
        if uyanik {
            IOPMAssertionRelease(guc)
            uyanik = false
        } else {
            uyanik = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn), L("Dinamik Ada: uyanık tut", "Dynamic Island: keep awake") as CFString, &guc) == kIOReturnSuccess
        }
    }

    // MARK: Dark mode and lock

    func karanlikDegistir() {
        Betik.calistir("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode") { [weak self] _ in
            guard Otomasyon.ortak.reddedilen.contains("System Events") else { return }
            self?.goster?(Gosterge(ikon: "moon.fill", metin: L("Karanlık mod", "Dark mode"), ek: L("İzin yok", "No access"), renk: .red), 4)
            Otomasyon.ayarlariAc()
        }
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

    // MARK: Microphone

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
        if AudioObjectGetPropertyData(m, &a, 0, nil, &boy, &v) == noErr, mikrofonKapali != (v != 0) { mikrofonKapali = v != 0 }
    }

    func mikrofonDegistir() {
        mikrofonOku()
        guard let m = mikrofon else { return }
        var a = sessizAdres, v: UInt32 = mikrofonKapali ? 0 : 1
        if AudioObjectSetPropertyData(m, &a, 0, nil, 4, &v) == noErr {
            mikrofonOku()
        } else {
            goster?(Gosterge(ikon: "mic.slash.fill", metin: L("Mikrofon", "Microphone"), ek: L("Kapatılamadı", "Failed"), renk: .red), 2.5)
        }
    }

    // MARK: Screen

    func ekranAlintisi() {
        guard ekranIzniVar() else { return }
        paneliKapat?()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.6) {
            _ = komutCiktisi("/usr/sbin/screencapture", ["-ic"])
        }
    }

    private var ekranIzniSoruldu = false

    /// Without Screen Recording access macOS returns only the wallpaper, so ask before the selection starts.
    /// A new permission can stay invisible to a running app, so the second try goes ahead anyway.
    private func ekranIzniVar() -> Bool {
        if ekranIzniSoruldu || CGPreflightScreenCaptureAccess() { return true }
        ekranIzniSoruldu = true
        izinYok()
        CGRequestScreenCaptureAccess()
        return false
    }

    private func izinYok() {
        goster?(Gosterge(ikon: "rectangle.dashed", metin: L("Ekran kaydı", "Screen access"), ek: L("İzin yok", "No access"), renk: .red), 4)
    }

    func metinAl() {
        guard ekranIzniVar() else { return }
        paneliKapat?()
        let dosya = FileManager.default.temporaryDirectory.appendingPathComponent("dynamic-island-\(UUID().uuidString).png")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.6) { [weak self] in
            _ = komutCiktisi("/usr/sbin/screencapture", ["-i", dosya.path])
            defer { try? FileManager.default.removeItem(at: dosya) }
            guard let g = NSImage(contentsOf: dosya)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let metin = Self.metin(g)
            Task { @MainActor in
                if metin.isEmpty, !CGPreflightScreenCaptureAccess() { self?.izinYok(); return }
                if metin.isEmpty {
                    self?.goster?(Gosterge(ikon: "text.viewfinder", metin: L("Metin", "Text"), ek: L("Yok", "None"), renk: .orange), 2.5)
                } else {
                    Self.panoya(metin)
                    self?.goster?(Gosterge(ikon: "text.viewfinder", metin: L("Metin", "Text"), ek: L("Kopyalandı", "Copied"), renk: .green), 2.5)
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

    // MARK: Color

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
                self?.goster?(Gosterge(ikon: "eyedropper", metin: h, ek: L("Kopyalandı", "Copied"), renk: .green), 2.5)
            }
        }
    }

    // MARK: Shortcuts

    func kestirmeleriAc() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let v = komutCiktisi("/usr/bin/shortcuts", ["list"]) ?? Data()
            let l = String(decoding: v, as: UTF8.self).split(separator: "\n").map(String.init)
            Task { @MainActor in self?.kestirmeler = l }
        }
    }

    func kestirmeCalistir(_ ad: String) {
        DispatchQueue.global(qos: .userInitiated).async { _ = komutCiktisi("/usr/bin/shortcuts", ["run", ad]) }
        goster?(Gosterge(ikon: "bolt.fill", metin: ad, ek: L("Başladı", "Started"), renk: .green), 2)
    }
}

// MARK: - Tools tab

struct AraclarSekmesi: View {
    @ObservedObject var a: Araclar
    var ayna: () -> Void

    var body: some View {
        if let k = a.kestirmeler { kestirme(k) } else {
            HStack(spacing: 8) {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        kutu("cup.and.saucer.fill", L("Uyanık tut", "Keep awake"), a.uyanik) { a.uyanikDegistir() }
                        kutu("moon.fill", L("Karanlık mod", "Dark mode")) { a.karanlikDegistir() }
                        kutu("rectangle.dashed", L("Ekran alıntısı", "Screenshot")) { a.ekranAlintisi() }
                        kutu("camera.fill", L("Ayna", "Mirror"), eylem: ayna)
                    }
                    HStack(spacing: 8) {
                        kutu(a.mikrofonKapali ? "mic.slash.fill" : "mic.fill", a.mikrofonKapali ? L("Mikrofon kapalı", "Mic is off") : L("Mikrofonu kapat", "Mute mic"), a.mikrofonKapali) { a.mikrofonDegistir() }
                        kutu("text.viewfinder", L("Metin al", "Grab text")) { a.metinAl() }
                        kutu("lock.fill", L("Ekranı kilitle", "Lock screen")) { a.kilitle() }
                        kutu("bolt.fill", L("Kestirmeler", "Shortcuts")) { a.kestirmeleriAc() }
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
            .zemin(Stil.kose, acik ? Stil.etkin : Stil.yuzey)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ad)
        .accessibilityAddTraits(acik ? .isSelected : [])
    }

    private var renk: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(L("Renk seçici", "Color picker")).font(.system(size: 11)).foregroundColor(Stil.soluk)
                Spacer()
                Button { a.renkSec() } label: {
                    Image(systemName: "eyedropper").font(.system(size: 13)).frame(width: 24, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(L("Ekrandan renk seç", "Pick a color from the screen"))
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
                        .buttonStyle(.plain).help(L("Kopyala: \(h)", "Copy \(h)")).accessibilityLabel(L("\(h) kopyala", "Copy \(h)"))
                    }
                }
                let (r, g, b) = Araclar.rgb(ilk)
                Text(ilk).font(.system(size: 15, weight: .semibold).monospacedDigit())
                Text("\(r), \(g), \(b)").font(.system(size: 11)).foregroundColor(Stil.soluk)
            } else {
                Spacer(minLength: 0)
                Hap(ad: L("Renk seç", "Pick color"), dolu: true) { a.renkSec() }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .zemin()
    }

    private func kestirme(_ k: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(k.isEmpty ? L("Kestirmeler uygulamasında kestirmen yok", "You have no shortcuts yet") : L("Hangisini çalıştırayım?", "Which one should run?"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Hap(ad: L("Geri", "Back")) { a.kestirmeler = nil }
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(k, id: \.self) { ad in
                        Button { a.kestirmeCalistir(ad) } label: {
                            Text(ad).font(.system(size: 12)).lineLimit(1).padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                                .zemin(Stil.icKose)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - The views of the System tab

struct SistemKapsayici: View {
    @ObservedObject var s: Sistem
    @ObservedObject var surecler: Surecler
    @ObservedObject var cihazlar: Cihazlar
    @ObservedObject var veri: VeriSayaci

    var body: some View {
        HStack(spacing: 8) {
            VStack(spacing: 6) {
                sec("gauge.with.dots.needle.50percent", L("Özet", "Overview"), .ozet)
                sec("list.bullet", L("Uygulamalar", "Apps"), .uygulamalar)
                sec("headphones", L("Cihazlar", "Devices"), .cihazlar)
                sec("arrow.up.arrow.down", L("İnternet sayacı", "Data counter"), .veri)
            }
            .frame(maxHeight: .infinity, alignment: .top)      // keeps the buttons in place when the panel grows or shrinks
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
                .frame(width: 30, height: 30)
                .foregroundColor(s.gorunum == g ? .white : Stil.soluk)
                .zemin(Stil.icKose, s.gorunum == g ? Stil.dugme : Stil.yuzey)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(ad).accessibilityLabel(ad)
        .accessibilityAddTraits(s.gorunum == g ? .isSelected : [])
    }

    private var uygulamalar: some View {
        let l = surecler.sirali
        let tavan = surecler.olcut == .bellek ? Sistem.ramToplam : max(l.first.map(surecler.olcut.deger) ?? 1, 0.0001)
        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Olcut.allCases, id: \.self) { o in
                    Hap(ad: o.ad, dolu: surecler.olcut == o) {
                        surecler.olcut = o
                        surecler.olc(liste: true)
                    }
                }
                Spacer()
                Text(aciklama).font(.system(size: 10)).foregroundColor(Stil.soluk)
            }
            ScrollView {
                VStack(spacing: 0) {
                    if !surecler.hazir || l.isEmpty { bos(surecler.hazir ? L("Şu an kullanan yok", "Nothing is using it right now") : L("Ölçülüyor", "Measuring")) }
                    else { ForEach(l) { satir($0, tavan) } }
                }
                .padding(.horizontal, 12)
            }
            .zemin()
        }
    }

    private var aciklama: String {
        switch surecler.olcut {
        case .cpu: return L("%100 = bir çekirdek", "100% = one core")
        case .bellek: return L("Toplam \(Int(Sistem.ramToplam / 1_073_741_824)) GB", "\(Int(Sistem.ramToplam / 1_073_741_824)) GB total")
        case .enerji: return L("İşlemcinin çektiği güç", "Processor power")
        default: return L("Son birkaç saniye", "Last few seconds")
        }
    }

    private func satir(_ u: Uygulama_, _ tavan: Double) -> some View {
        let o = surecler.olcut, oran = o.deger(u) / tavan
        return HStack(spacing: 10) {
            simge(u).resizable().frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(u.ad).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(o.alt(u)).font(.system(size: 10).monospacedDigit()).foregroundColor(Stil.soluk).lineLimit(1)
            }
            .frame(width: 214, alignment: .leading)
            cubuk(oran, uyar: o == .bellek && oran > 0.5)
            Text(o.yazi(u)).font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundColor(o == .bellek && oran > 0.5 ? .orange : .white).lineLimit(1)
                .frame(width: 78, alignment: .trailing)
            if u.kapatilir {
                Button { surecler.kapat(u) } label: {
                    Text(surecler.onay == u.id ? L("Emin misin?", "Are you sure?") : L("Kapat", "Quit"))
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 82, height: 24)
                        .background(Capsule().fill(surecler.onay == u.id ? Stil.uyari : Stil.dugme))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).accessibilityLabel(surecler.onay == u.id ? L("\(u.ad) kapatılsın, onayla", "Confirm quitting \(u.ad)")
                                                                       : L("\(u.ad) uygulamasını kapat", "Quit \(u.ad)"))
            } else {
                Text(L("Sistem", "System")).font(.system(size: 11)).foregroundColor(Stil.soluk).frame(width: 82)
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
                Capsule().fill(Stil.iz)
                Capsule().fill(uyar ? Color.orange : Color.purple).frame(width: g.size.width * CGFloat(min(max(o, 0), 1)))
            }
            .frame(height: 5).frame(maxHeight: .infinity)
        }
    }

    private var cihaz: some View {
        ScrollView {
            VStack(spacing: 0) {
                if cihazlar.liste.isEmpty { bos(cihazlar.okundu ? L("Bağlı Bluetooth cihazı yok", "No Bluetooth devices connected") : L("Cihazlar okunuyor", "Reading devices")) }
                ForEach(cihazlar.liste) { c in
                    HStack(spacing: 12) {
                        Image(systemName: c.ikon).font(.system(size: 17)).frame(width: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.ad).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            if c.parcalar.contains(where: { $0.ad == "Kutu" && $0.yuzde == nil }) {
                                Text(L("Kutu pili, kulaklık kutudayken gelir", "Case level shows when the buds are in it")).font(.system(size: 10)).foregroundColor(Stil.soluk)
                            }
                        }
                        Spacer()
                        if c.sarjda { Image(systemName: "bolt.fill").font(.system(size: 11)).foregroundColor(.green) }
                        if !c.parcalar.isEmpty {
                            ForEach(c.parcalar, id: \.ad) { p in
                                VStack(spacing: 1) {
                                    Text(p.ad == "Sol" ? L("Sol", "Left") : p.ad == "Sağ" ? L("Sağ", "Right") : L("Kutu", "Case")).font(.system(size: 10)).foregroundColor(Stil.soluk)
                                    yuzde(p.yuzde)
                                }
                                .frame(width: 50)
                                .accessibilityElement(children: .combine)
                            }
                        } else {
                            if cihazlar.bleIzni != .allowedAlways, c.yuzde == nil || (c.kulaklik && !c.apple) {
                                Hap(ad: cihazlar.bleIzni == .denied ? L("Ayarları aç", "Open Settings") : c.yuzde == nil ? L("Bluetooth izni ver", "Allow Bluetooth") : L("Sol, sağ ve kutuyu göster", "Show left, right and case")) {
                                    cihazlar.bleBaslat()
                                }
                            }
                            if c.yuzde == nil {
                                Text(L("Pil bilgisi gelmedi", "No battery info")).font(.system(size: 12)).foregroundColor(Stil.soluk)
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
        .zemin()
    }

    private func yuzde(_ y: Int?) -> some View {
        Text(y.map { Y($0) } ?? "-")
            .font(.system(size: 15, weight: .semibold).monospacedDigit())
            .foregroundColor(y.map { $0 <= 20 ? .red : .green } ?? Stil.soluk)
    }

    private func bos(_ m: String) -> some View {
        Text(m).font(.system(size: 13)).foregroundColor(Stil.soluk).frame(maxWidth: .infinity).padding(.top, 50)
    }
}

// MARK: - Claude tab

struct ClaudeSekmesi: View {
    @ObservedObject var c: ClaudeIzleyici

    var body: some View {
        HStack(spacing: Stil.bosluk) {
            VStack(spacing: 0) {
                if c.oturumlar.isEmpty {
                    Text(c.okundu ? L("Son 24 saatte Claude Code oturumu yok", "No Claude Code sessions in the last 24 hours") : L("Oturumlar okunuyor", "Reading sessions"))
                        .font(.system(size: 13)).foregroundColor(Stil.soluk).frame(maxHeight: .infinity)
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
            .zemin()
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Son 5 saat", "Last 5 hours")).font(.system(size: 11)).foregroundColor(Stil.soluk)
                Text(ClaudeIzleyici.kisa(c.token)).font(.system(size: 22, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                Text(L("token, bu Mac'te", "tokens on this Mac")).font(.system(size: 12)).foregroundColor(Stil.soluk)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(width: 170, alignment: .leading).frame(maxHeight: .infinity)
            .zemin()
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
        case .calisiyor: return L("Çalışıyor", "Working")
        case .bekliyor: return L("Onay bekliyor olabilir, \(s)", "May need approval, \(s)")
        case .bitti: return L("Bitti, \(s) önce", "Done, \(s) ago")
        }
    }
}
