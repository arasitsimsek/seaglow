import AppKit
import SwiftUI
import EventKit
import AVFoundation
import Vision
import CoreAudio
import AudioToolbox

// MARK: - Calendar

struct Toplanti: Equatable {
    var baslik: String
    var basla: Date
    var bitis: Date
    var baglanti: URL?
}

enum BaglantiBulucu {
    static let alanlar = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com"]

    /// First real meeting link in the texts. Only https and known domains.
    static func bul(_ metinler: [String?]) -> URL? {
        guard let bulucu = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        else { return nil }
        for metin in metinler.compactMap({ $0 }) {
            let aralik = NSRange(metin.startIndex..., in: metin)
            for sonuc in bulucu.matches(in: metin, options: [], range: aralik) {
                guard let url = sonuc.url, url.scheme == "https", let alan = url.host?.lowercased()
                else { continue }
                if alanlar.contains(where: { alan == $0 || alan.hasSuffix("." + $0) }) { return url }
            }
        }
        return nil
    }
}

@MainActor
final class Takvim: ObservableObject {
    @Published var izinli = false
    @Published var reddedildi = false
    @Published var siradaki: Toplanti?
    @Published var liste: [Toplanti] = []
    @Published var tumGun: [String] = []       // all-day events that cover today
    private let depo = EKEventStore()

    func basla() {
        NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.yenile() } }
        yenile()
    }

    func izinIste() {
        if reddedildi {
            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                NSWorkspace.shared.open(u)
            }
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        depo.requestFullAccessToEvents { [weak self] _, _ in
            Task { @MainActor in
                self?.depo.reset()
                self?.yenile()
            }
        }
    }

    func yenile() {
        let hal = EKEventStore.authorizationStatus(for: .event)
        izinli = hal == .fullAccess
        reddedildi = hal == .denied || hal == .restricted
        guard izinli else { siradaki = nil; liste = []; tumGun = []; return }
        let an = Date()
        let sorgu = depo.predicateForEvents(withStart: an, end: an.addingTimeInterval(24 * 3600), calendars: nil)
        let hepsi = depo.events(matching: sorgu)
        tumGun = hepsi.filter { $0.isAllDay && $0.status != .canceled && $0.startDate <= an && $0.endDate > an }.map { $0.title ?? L("Adsız", "Untitled") }
        let olay = hepsi
            .filter { e in
                !e.isAllDay && e.status != .canceled && e.endDate > an
                    && !(e.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined }
            }
            .sorted { $0.startDate < $1.startDate }
        // Prefer the first meeting that has not started over one that is about to end.
        let secilen = olay.first { $0.startDate > an.addingTimeInterval(-600) } ?? olay.first
        func cevir(_ e: EKEvent) -> Toplanti {
            Toplanti(baslik: e.title ?? L("Adsız", "Untitled"), basla: e.startDate, bitis: e.endDate,
                     baglanti: BaglantiBulucu.bul([e.url?.absoluteString, e.location, e.notes]))
        }
        siradaki = secilen.map(cevir)
        liste = olay.filter { $0.startDate >= secilen?.startDate ?? an }.prefix(3).map(cevir)
    }
}

// MARK: - Timer

@MainActor
final class Zamanlayici: ObservableObject {
    @Published private(set) var bitis: Date?
    @Published private(set) var duraklatilan: Double?
    private(set) var toplam: Double = 0
    var bitti: (() -> Void)?

    var kurulu: Bool { bitis != nil || duraklatilan != nil }
    var calisiyor: Bool { bitis != nil }

    func kalan(_ an: Date) -> Double {
        if let b = bitis { return max(0, b.timeIntervalSince(an)) }
        return duraklatilan ?? 0
    }

    func baslat(dakika: Int) {
        toplam = Double(dakika * 60)
        duraklatilan = nil
        bitis = Date().addingTimeInterval(toplam)
    }

    func duraklatVeyaSurdur() {
        if bitis != nil {
            duraklatilan = kalan(Date())
            bitis = nil
        } else if let k = duraklatilan {
            bitis = Date().addingTimeInterval(k)
            duraklatilan = nil
        }
    }

    func iptal() { bitis = nil; duraklatilan = nil }

    func kontrol(_ an: Date) {
        guard let b = bitis, an >= b else { return }
        iptal()
        bitti?()
    }
}

// MARK: - Clipboard

struct PanoOgesi: Identifiable {
    enum Icerik { case metin(String), gorsel(NSImage) }
    let id = UUID()
    let icerik: Icerik
}

/// Kept in memory only, never written to disk.
@MainActor
final class Pano: ObservableObject {
    @Published var ogeler: [PanoOgesi] = []
    @Published var kopyalanan: UUID?
    @Published var temizleOnay = false
    static let sinir = 20
    private var sayac = NSPasteboard.general.changeCount

    // "Do not record" markers set by password managers (nspasteboard.org).
    static let gizliTurler: Set<String> = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"
    ]

    static func gizliMi(_ turler: [String]) -> Bool { !gizliTurler.isDisjoint(with: turler) }

    func kontrol() {
        let p = NSPasteboard.general
        guard p.changeCount != sayac else { return }
        sayac = p.changeCount
        guard !Self.gizliMi((p.types ?? []).map(\.rawValue)) else { return }
        if let m = p.string(forType: .string) {
            ekle(m)
        } else if p.canReadObject(forClasses: [NSImage.self], options: nil), let g = NSImage(pasteboard: p) {
            ogeler.insert(PanoOgesi(icerik: .gorsel(g)), at: 0)
            kirp()
        }
    }

    func ekle(_ m: String) {
        guard !m.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        ogeler.removeAll { if case .metin(let eski) = $0.icerik { return eski == m } else { return false } }
        ogeler.insert(PanoOgesi(icerik: .metin(m)), at: 0)
        kirp()
    }

    private func kirp() {
        if ogeler.count > Self.sinir { ogeler.removeLast(ogeler.count - Self.sinir) }
    }

    func temizle() {
        guard temizleOnay else {
            temizleOnay = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.temizleOnay = false }
            return
        }
        temizleOnay = false
        ogeler.removeAll()
    }

    func kopyala(_ o: PanoOgesi) {
        let p = NSPasteboard.general
        p.clearContents()
        switch o.icerik {
        case .metin(let m): p.setString(m, forType: .string)
        case .gorsel(let g): p.writeObjects([g])
        }
        sayac = p.changeCount
    }
}

// MARK: - Notes

@MainActor
final class Notlar: ObservableObject {
    @Published var taslak = ""
    @Published var odakIste = 0
    @Published var okunan: String?          // the note that is open in full
    @Published var kopyalanan: String?
    @Published var liste: [String] {
        didSet { if kalici { UserDefaults.standard.set(liste, forKey: "notlar") } }
    }
    private let kalici: Bool

    init(kalici: Bool = true) {
        self.kalici = kalici
        liste = kalici ? (UserDefaults.standard.stringArray(forKey: "notlar") ?? []) : []
    }

    /// The last deleted note, can be restored for a few seconds.
    @Published var silinen: (yer: Int, not: String)?

    func geriAl() {
        guard let s = silinen else { return }
        silinen = nil
        liste.insert(s.not, at: min(s.yer, liste.count))
    }

    func kopyala(_ n: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(n, forType: .string)
        kopyalanan = n
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if self?.kopyalanan == n { self?.kopyalanan = nil }
        }
    }

    func ekle(_ m: String) {
        let t = m.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { liste.insert(t, at: 0) }
    }

    func sil(_ i: Int) {
        guard liste.indices.contains(i) else { return }
        let n = liste.remove(at: i)
        silinen = (i, n)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            if self?.silinen?.not == n { self?.silinen = nil }
        }
    }
}

// MARK: - Sound and headphones

@MainActor
final class SesIzleyici {
    var sesDegisti: ((Double, Bool) -> Void)?
    var kulaklikBaglandi: ((String) -> Void)?

    private var cihaz = AudioObjectID(kAudioObjectUnknown)
    private var dinleyici: AudioObjectPropertyListenerBlock?
    private var sonSes: Double = -1
    private var sonSessiz = false

    private static func adres(_ s: AudioObjectPropertySelector,
                              _ k: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: k, mElement: kAudioObjectPropertyElementMain)
    }

    private static func oku<T>(_ id: AudioObjectID, _ a: AudioObjectPropertyAddress, _ ilk: T) -> T? {
        var a = a
        var deger = ilk
        var boy = UInt32(MemoryLayout<T>.size)
        let hata = withUnsafeMutablePointer(to: &deger) {
            AudioObjectGetPropertyData(id, &a, 0, nil, &boy, $0)
        }
        return hata == noErr ? deger : nil
    }

    private var sesAdresi: AudioObjectPropertyAddress {
        Self.adres(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    }
    private var sessizAdresi: AudioObjectPropertyAddress {
        Self.adres(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
    }

    func basla() {
        var a = Self.adres(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main) { [weak self] _, _ in
            Task { @MainActor in self?.cihazaGec(ilk: false) }
        }
        cihazaGec(ilk: true)
    }

    private func cihazaGec(ilk: Bool) {
        let sistem = AudioObjectID(kAudioObjectSystemObject)
        guard let yeni = Self.oku(sistem, Self.adres(kAudioHardwarePropertyDefaultOutputDevice),
                                  AudioObjectID(kAudioObjectUnknown)), yeni != cihaz else { return }
        if let d = dinleyici {
            for var a in [sesAdresi, sessizAdresi] {
                AudioObjectRemovePropertyListenerBlock(cihaz, &a, .main, d)
            }
        }
        cihaz = yeni
        let d: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.sesOku(goster: true) }
        }
        dinleyici = d
        for var a in [sesAdresi, sessizAdresi] {
            AudioObjectAddPropertyListenerBlock(yeni, &a, .main, d)
        }
        sesOku(goster: false)

        let tasima = Self.oku(yeni, Self.adres(kAudioDevicePropertyTransportType), UInt32(0)) ?? 0
        let bluetooth = tasima == kAudioDeviceTransportTypeBluetooth || tasima == kAudioDeviceTransportTypeBluetoothLE
        if !ilk, bluetooth {
            let ham: Unmanaged<CFString>? = nil
            let ad: Unmanaged<CFString>? = Self.oku(yeni, Self.adres(kAudioObjectPropertyName), ham) ?? nil
            kulaklikBaglandi?(ad.map { $0.takeRetainedValue() as String } ?? L("Kulaklık", "Headphones"))
        }
    }

    private func sesOku(goster: Bool) {
        guard let s = Self.oku(cihaz, sesAdresi, Float32(0)) else { return }
        let sessiz = (Self.oku(cihaz, sessizAdresi, UInt32(0)) ?? 0) != 0
        let ses = Double(s)
        let degisti = abs(ses - sonSes) > 0.004 || sessiz != sonSessiz
        sonSes = ses
        sonSessiz = sessiz
        if goster, degisti { sesDegisti?(ses, sessiz) }
    }
}

// MARK: - Brightness

/// Apple has no public API for this. If it is missing, the indicator simply stays off.
@MainActor
final class ParlaklikIzleyici {
    var degisti: ((Double) -> Void)?
    private typealias Oku = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private var oku: Oku?
    private var son: Float = -1
    private var saat: Timer?

    func basla() {
        guard let k = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let s = dlsym(k, "DisplayServicesGetBrightness") else { return }
        oku = unsafeBitCast(s, to: Oku.self)
        saat = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.kontrol() }
        }
    }

    /// Brightness of the built-in display, nil if it cannot be read.
    var okunan: Double? {
        var kimlikler = [CGDirectDisplayID](repeating: 0, count: 8)
        var adet: UInt32 = 0
        guard let oku, CGGetOnlineDisplayList(8, &kimlikler, &adet) == .success,
              let ekran = kimlikler.prefix(Int(adet)).first(where: { CGDisplayIsBuiltin($0) != 0 })
        else { return nil }
        var v: Float = 0
        return oku(ekran, &v) == 0 ? Double(v) : nil
    }

    private func kontrol() {
        guard let v = okunan.map(Float.init) else { return }
        // Slow changes from ambient light should not trigger the indicator.
        if son >= 0, abs(v - son) > 0.03 { degisti?(Double(v)) }
        son = v
    }
}

// MARK: - Camera

@MainActor
final class KameraIzni: ObservableObject {
    @Published var hal = AVCaptureDevice.authorizationStatus(for: .video)
    func yenile() { hal = AVCaptureDevice.authorizationStatus(for: .video) }
}

/// Crop that centers the face in the mirror. The origin is the bottom left corner.
enum Kadraj {
    static let yuzOrani: CGFloat = 0.5      // share of the mirror height taken by the face
    static let enYakin: CGFloat = 2.6

    /// Frame of the video layer inside the mirror. `yuz` (face) is in the 0-1 range, nil if there is none.
    static func cerceve(yuz: CGRect?, alan: CGSize, video: CGSize) -> CGRect {
        guard alan.width > 0, alan.height > 0, video.width > 0, video.height > 0 else {
            return CGRect(origin: .zero, size: alan)
        }
        let doldur = max(alan.width / video.width, alan.height / video.height)
        let taban = CGSize(width: video.width * doldur, height: video.height * doldur)
        var yakinlik: CGFloat = 1
        var merkez = CGPoint(x: 0.5, y: 0.5)
        if let y = yuz, y.height > 0 {
            yakinlik = min(max(alan.height * yuzOrani / (taban.height * y.height), 1), enYakin)
            merkez = CGPoint(x: y.midX, y: y.midY)
        }
        let w = taban.width * yakinlik, h = taban.height * yakinlik
        // Center the face but leave no gap at the edges.
        let x = min(0, max(alan.width - w, alan.width / 2 - merkez.x * w))
        let y = min(0, max(alan.height - h, alan.height / 2 - merkez.y * h))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Small movements should not shift the framing.
    static func belirgin(_ a: CGRect?, _ b: CGRect?) -> Bool {
        guard let a, let b else { return (a == nil) != (b == nil) }
        return abs(a.midX - b.midX) > 0.03 || abs(a.midY - b.midY) > 0.03 || abs(a.height - b.height) > 0.04
    }
}

/// Processes frames on the Mac. Nothing is stored or sent.
final class YuzBulucu: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var bulundu: ((CGRect?) -> Void)?
    private var son: CFTimeInterval = 0
    private var kayip = 0

    func captureOutput(_ o: AVCaptureOutput, didOutput b: CMSampleBuffer, from c: AVCaptureConnection) {
        let an = CACurrentMediaTime()
        guard an - son > 0.15, let kare = CMSampleBufferGetImageBuffer(b) else { return }
        son = an
        let istek = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cvPixelBuffer: kare, orientation: .up).perform([istek])
        let yuz = istek.results?.map(\.boundingBox).max { $0.width * $0.height < $1.width * $1.height }
        if var y = yuz {
            kayip = 0
            // The mirror image is flipped, so x is flipped too.
            if !c.isVideoMirrored { y.origin.x = 1 - y.maxX }
            bulundu?(y)
        } else {
            kayip += 1
            if kayip == 10 { bulundu?(nil) }     // back to wide after about 1.5 seconds without a face
        }
    }
}

final class KameraKatmani: NSView {
    private let oturum = AVCaptureSession()
    private let sira = DispatchQueue(label: "centik.kamera")
    private let yuzSirasi = DispatchQueue(label: "centik.yuz")
    private let bulucu = YuzBulucu()
    private let onizleme: AVCaptureVideoPreviewLayer
    private var video = CGSize(width: 16, height: 9)
    private var yuz: CGRect?

    override init(frame: NSRect) {
        onizleme = AVCaptureVideoPreviewLayer(session: oturum)
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.black.cgColor
        onizleme.videoGravity = .resizeAspectFill
        layer?.addSublayer(onizleme)
        bulucu.bulundu = { [weak self] y in
            DispatchQueue.main.async { self?.kadrajla(y) }
        }
    }

    required init?(coder: NSCoder) { fatalError("kullanılmıyor") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        onizleme.frame = Kadraj.cerceve(yuz: yuz, alan: bounds.size, video: video)
        CATransaction.commit()
    }

    private func kadrajla(_ yeni: CGRect?) {
        guard Kadraj.belirgin(yuz, yeni) else { return }
        yuz = yeni
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.45)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        onizleme.frame = Kadraj.cerceve(yuz: yeni, alan: bounds.size, video: video)
        CATransaction.commit()
    }

    /// The best format that supports Center Stage (closest to 1080p).
    static func centerStageBicimi(_ c: AVCaptureDevice) -> AVCaptureDevice.Format? {
        c.formats.filter(\.isCenterStageSupported).min {
            func fark(_ f: AVCaptureDevice.Format) -> Int32 {
                abs(CMVideoFormatDescriptionGetDimensions(f.formatDescription).width - 1920)
            }
            return fark($0) < fark($1)
        }
    }

    func baslat() {
        let o = oturum, b = bulucu, ys = yuzSirasi, katman = onizleme
        sira.async { [weak self] in
            guard let c = AVCaptureDevice.default(for: .video) else { return Gunluk.yaz("kamera bulunamadı") }
            if o.inputs.isEmpty {
                guard let g = try? AVCaptureDeviceInput(device: c), o.canAddInput(g) else {
                    return Gunluk.yaz("kamera açılamadı")
                }
                o.beginConfiguration()
                o.addInput(g)
                let cikis = AVCaptureVideoDataOutput()
                cikis.alwaysDiscardsLateVideoFrames = true
                cikis.setSampleBufferDelegate(b, queue: ys)
                if o.canAddOutput(cikis) { o.addOutput(cikis) }
                o.commitConfiguration()
            }
            // Keep the lock until the session starts, so it does not revert the format.
            let bicim = Self.centerStageBicimi(c)
            let kilitli = bicim != nil && (try? c.lockForConfiguration()) != nil
            if kilitli, let bicim {
                c.activeFormat = bicim
                AVCaptureDevice.centerStageControlMode = .cooperative
                AVCaptureDevice.isCenterStageEnabled = true
            }
            o.startRunning()
            if kilitli { c.unlockForConfiguration() }
            let olcu = CMVideoFormatDescriptionGetDimensions(c.activeFormat.formatDescription)
            DispatchQueue.main.async {
                if let bag = katman.connection, bag.isVideoMirroringSupported {
                    bag.automaticallyAdjustsVideoMirroring = false
                    bag.isVideoMirrored = true
                }
                self?.video = CGSize(width: Int(olcu.width), height: Int(olcu.height))
                self?.needsLayout = true
            }
        }
    }

    func durdur() {
        let o = oturum
        bulucu.bulundu = nil
        sira.async { o.stopRunning() }
    }
}

struct Kamera: NSViewRepresentable {
    func makeNSView(context: Context) -> KameraKatmani {
        let v = KameraKatmani(frame: .zero)
        v.baslat()
        return v
    }
    func updateNSView(_ v: KameraKatmani, context: Context) {}
    static func dismantleNSView(_ v: KameraKatmani, coordinator: ()) { v.durdur() }
}
