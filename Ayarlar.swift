import AppKit
import SwiftUI
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Shared style

/// One place for corners, spacing and colors. Everything gets stronger when Increase Contrast is on.
enum Stil {
    static var kontrastOrnek: Bool?          // set only by the tests
    static var kontrast: Bool { kontrastOrnek ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

    static let kose: CGFloat = 14            // cards
    static let icKose: CGFloat = 9           // rows and fields inside a card
    static let bosluk: CGFloat = 8

    static var soluk: Color { .white.opacity(kontrast ? 0.88 : 0.6) }       // secondary text
    static var yuzey: Color { .white.opacity(kontrast ? 0.13 : 0.075) }     // cards
    static var dugme: Color { .white.opacity(kontrast ? 0.28 : 0.14) }      // buttons, selected tab
    static var iz: Color { .white.opacity(kontrast ? 0.38 : 0.18) }         // empty part of a bar
    static var cizgi: Color { .white.opacity(kontrast ? 0.45 : 0) }         // card border
    static let uyari = Color(red: 0.80, green: 0.17, blue: 0.16)            // confirm buttons, white text reads at 5:1
    static let etkin = Color(red: 0.95, green: 0.85, blue: 0.64)            // anything that is switched on
}

extension View {
    func zemin(_ kose: CGFloat = Stil.kose, _ renk: Color = Stil.yuzey) -> some View {
        background(RoundedRectangle(cornerRadius: kose, style: .continuous).fill(renk)
            .overlay(RoundedRectangle(cornerRadius: kose, style: .continuous).strokeBorder(Stil.cizgi)))
    }
}

/// Test renders use fixed data: no real devices, sessions, weather or battery in the pictures.
enum Ornek { static var acik = false }

// MARK: - Privacy permissions

/// Apps that macOS does not let this app control. Filled from AppleScript error -1743.
@MainActor
final class Otomasyon: ObservableObject {
    static let ortak = Otomasyon()
    @Published private(set) var reddedilen: Set<String> = []

    nonisolated static func hedef(_ kod: String) -> String? {
        let p = kod.components(separatedBy: "tell application \"")
        return p.count > 1 ? p[1].components(separatedBy: "\"").first : nil
    }
    nonisolated static func reddedildiMi(_ hata: String) -> Bool { hata.contains("-1743") }

    func isle(_ uygulama: String, red: Bool) {
        if red { reddedilen.insert(uygulama) } else if reddedilen.contains(uygulama) { reddedilen.remove(uygulama) }
    }

    static func ayarlariAc(_ bolum: String = "Privacy_Automation") {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(bolum)") { NSWorkspace.shared.open(u) }
    }
}

// MARK: - Global shortcut

struct Kisayol: Equatable {
    var kod: UInt32
    var degistirici: UInt32          // Carbon modifier bits
    var tus: String

    static let varsayilan = Kisayol(kod: UInt32(kVK_ANSI_N), degistirici: UInt32(controlKey | optionKey), tus: "N")

    var yazi: String {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { degistirici & UInt32($0.0) != 0 }.map(\.1).joined() + tus
    }

    /// Needs Control plus another modifier. Combinations without Control mostly belong to other apps.
    init?(_ e: NSEvent) {
        let b = e.modifierFlags
        var d = 0, n = 0
        for (f, c) in [(NSEvent.ModifierFlags.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)] where b.contains(f) {
            d |= c
            n += 1
        }
        guard n >= 2, d & controlKey != 0, let t = Self.tusAdi(e) else { return nil }
        self.init(kod: UInt32(e.keyCode), degistirici: UInt32(d), tus: t)
    }

    init(kod: UInt32, degistirici: UInt32, tus: String) {
        (self.kod, self.degistirici, self.tus) = (kod, degistirici, tus)
    }

    /// True when macOS itself uses the combination, for example for Mission Control or input sources.
    var sistemKullaniyor: Bool {
        var l: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&l) == noErr, let a = l?.takeRetainedValue() as? [[String: Any]] else { return false }
        return a.contains {
            $0[kHISymbolicHotKeyEnabled as String] as? Bool == true
                && $0[kHISymbolicHotKeyCode as String] as? Int == Int(kod)
                && $0[kHISymbolicHotKeyModifiers as String] as? Int == Int(degistirici)
        }
    }

    private static func tusAdi(_ e: NSEvent) -> String? {
        switch Int(e.keyCode) {
        case kVK_Space: return L("Boşluk", "Space")
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default:
            guard let k = e.characters(byApplyingModifiers: []), let u = k.unicodeScalars.first, u.value > 32, u.value != 127, u.value < 0xF700 else { return nil }
            return k.uppercased(with: Dil.yerel)
        }
    }
}

/// System-wide shortcut. Needs no permission and only ever sees its own key combination.
@MainActor
final class KisayolDinleyici {
    var basildi: (() -> Void)?
    private var kayit: EventHotKeyRef?
    private var isleyici: EventHandlerRef?

    @discardableResult
    func ata(_ k: Kisayol?) -> Bool {
        if let kayit { UnregisterEventHotKey(kayit) }
        kayit = nil
        guard let k else { return true }
        if isleyici == nil {
            var tur = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, ptr in
                guard let ptr else { return noErr }
                let ben = Unmanaged<KisayolDinleyici>.fromOpaque(ptr).takeUnretainedValue()
                Task { @MainActor in ben.basildi?() }
                return noErr
            }, 1, &tur, Unmanaged.passUnretained(self).toOpaque(), &isleyici)
        }
        let kimlik = EventHotKeyID(signature: OSType(0x434E544B), id: 1)     // "CNTK"
        return RegisterEventHotKey(k.kod, k.degistirici, kimlik, GetApplicationEventTarget(), 0, &kayit) == noErr
    }
}

// MARK: - Settings

@MainActor
final class Ayarlar: ObservableObject {
    @Published var uzerindeAc: Bool { didSet { yaz("uzerindeAc", uzerindeAc) } }
    @Published var gostergeler: Bool { didSet { yaz("gostergeler", gostergeler) } }
    @Published var bitisSesi: Bool { didSet { yaz("bitisSesi", bitisSesi) } }
    @Published var claudeSekmesi: Bool { didSet { yaz("claudeSekmesi", claudeSekmesi) } }
    @Published private(set) var kisayol: Kisayol?
    @Published var kaydediyor = false { didSet { if kaydediyor != oldValue { kayitDegisti?(kaydediyor) } } }
    @Published var kisayolUyarisi = ""
    @Published private(set) var giris = SMAppService.Status.notRegistered
    @Published private(set) var girisHatasi = false
    /// Registers the shortcut and says whether macOS accepted it.
    var kisayolAta: ((Kisayol?) -> Bool)?
    var kayitDegisti: ((Bool) -> Void)?
    private let kalici: Bool

    init(kalici: Bool = true) {
        self.kalici = kalici
        let u = UserDefaults.standard
        func oku(_ k: String) -> Bool { kalici ? (u.object(forKey: k) as? Bool ?? true) : true }
        uzerindeAc = oku("uzerindeAc")
        gostergeler = oku("gostergeler")
        bitisSesi = oku("bitisSesi")
        claudeSekmesi = oku("claudeSekmesi")
        kisayol = .varsayilan
        if kalici, let s = u.dictionary(forKey: "kisayol") {
            if let k = s["kod"] as? Int, let d = s["degistirici"] as? Int, let t = s["tus"] as? String {
                kisayol = Kisayol(kod: UInt32(k), degistirici: UInt32(d), tus: t)
            } else {
                kisayol = nil
            }
        }
    }

    private func yaz(_ k: String, _ v: Any) { if kalici { UserDefaults.standard.set(v, forKey: k) } }

    func kisayolDegistir(_ k: Kisayol?) {
        if k?.sistemKullaniyor == true {
            kisayolUyarisi = L("Bunu macOS kullanıyor", "Used by macOS")
            return
        }
        guard kisayolAta?(k) ?? true else {
            _ = kisayolAta?(kisayol)
            kisayolUyarisi = L("Bu kısayol kullanımda", "Already in use")
            return
        }
        kisayol = k
        kisayolUyarisi = ""
        yaz("kisayol", k.map { ["kod": Int($0.kod), "degistirici": Int($0.degistirici), "tus": $0.tus] as [String: Any] } ?? [:])
    }

    func bitisSesiCal() { if bitisSesi { NSSound(named: "Glass")?.play() } }

    // MARK: Open at login

    func girisOku() { giris = SMAppService.mainApp.status }

    /// macOS forgets the login item when the app is renamed or moved. Puts it back only if it was switched on here.
    func girisKoru() {
        girisOku()
        guard kalici, UserDefaults.standard.bool(forKey: "girisIstendi"), giris == .notRegistered || giris == .notFound else { return }
        do { try SMAppService.mainApp.register() } catch {
            girisHatasi = true
            Gunluk.yaz("giriş öğesi geri konamadı: \((error as NSError).code)")
        }
        girisOku()
    }

    @discardableResult
    func girisDegistir() -> Bool {
        let s = SMAppService.mainApp
        girisHatasi = false
        do {
            if s.status == .enabled { try s.unregister() } else { try s.register() }
        } catch {
            girisHatasi = true
            Gunluk.yaz("giriş öğesi: \((error as NSError).code)")
        }
        girisOku()
        if !girisHatasi || giris == .requiresApproval { yaz("girisIstendi", giris != .notRegistered && giris != .notFound) }
        if giris == .requiresApproval { girisHatasi = false; SMAppService.openSystemSettingsLoginItems() }
        return giris == .enabled
    }
}

struct AyarlarSekmesi: View {
    @ObservedObject var a: Ayarlar

    var body: some View {
        HStack(spacing: Stil.bosluk) {
            VStack(spacing: Stil.bosluk) {
                satir("power", L("Mac açılınca başlat", "Open at login"),
                      a.giris == .requiresApproval ? L("Sistem Ayarları'nda onay bekliyor", "Waiting for approval in System Settings")
                          : a.girisHatasi ? L("macOS kabul etmedi", "macOS refused") : nil,
                      a.giris == .enabled) { a.girisDegistir() }
                kisayolSatiri
                satir("cursorarrow.motionlines", L("Üstüne gelince aç", "Open on hover"),
                      a.uzerindeAc ? nil : L("Tıklayınca açılır", "Opens with a click"), a.uzerindeAc) { a.uzerindeAc.toggle() }
            }
            VStack(spacing: Stil.bosluk) {
                satir("speaker.wave.2.fill", L("Ses ve parlaklık göstergesi", "Volume and brightness"), nil, a.gostergeler) { a.gostergeler.toggle() }
                satir("bell.fill", L("Süre ve iş bitince ses çal", "Sound when a timer or job ends"), nil, a.bitisSesi) { a.bitisSesi.toggle() }
                satir("sparkles", L("Claude sekmesi", "Claude tab"), nil, a.claudeSekmesi) { a.claudeSekmesi.toggle() }
            }
        }
        .onAppear { a.girisOku() }
        .onDisappear { a.kaydediyor = false; a.kisayolUyarisi = "" }
    }

    private func satir(_ ikon: String, _ ad: String, _ alt: String?, _ acik: Bool, _ eylem: @escaping () -> Void) -> some View {
        Button(action: eylem) {
            govde(ikon, ad, alt) {
                Capsule().fill(acik ? Stil.etkin : Stil.iz).frame(width: 32, height: 19)
                    .overlay(alignment: acik ? .trailing : .leading) { Circle().fill(acik ? Color.black : .white).padding(2.5) }
            }
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.15), value: acik)
        .accessibilityLabel(ad)
        .accessibilityValue(acik ? L("Açık", "On") : L("Kapalı", "Off"))
    }

    private var kisayolSatiri: some View {
        Button { a.kisayolUyarisi = ""; a.kaydediyor.toggle() } label: {
            govde("keyboard", L("Klavye kısayolu", "Keyboard shortcut"), altYazi) {
                Text(a.kaydediyor ? L("Tuşlara bas", "Press keys") : a.kisayol?.yazi ?? L("Yok", "None"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(a.kaydediyor ? .black : .white)
                    .padding(.horizontal, 9).frame(height: 22)
                    .background(Capsule().fill(a.kaydediyor ? Stil.etkin : Stil.dugme))
            }
        }
        .buttonStyle(.plain)
        .help(L("Değiştirmek için tıkla", "Click to change"))
        .accessibilityLabel(L("Klavye kısayolu, \(a.kisayol?.yazi ?? "yok")", "Keyboard shortcut, \(a.kisayol?.yazi ?? "none")"))
    }

    private var altYazi: String? {
        if !a.kisayolUyarisi.isEmpty { return a.kisayolUyarisi }
        return a.kaydediyor ? L("Sil: ⌫, vazgeç: esc", "⌫ to remove, esc to cancel") : nil
    }

    private func govde<S: View>(_ ikon: String, _ ad: String, _ alt: String?, @ViewBuilder sag: () -> S) -> some View {
        HStack(spacing: 9) {
            Image(systemName: ikon).font(.system(size: 12)).frame(width: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(ad).font(.system(size: 12, weight: .medium))
                if let alt { Text(alt).font(.system(size: 10)).foregroundColor(Stil.soluk) }
            }
            .lineLimit(1)
            Spacer(minLength: 6)
            sag()
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .zemin()
        .contentShape(Rectangle())
    }
}
