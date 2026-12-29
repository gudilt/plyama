import SwiftUI
import CoreAudio

/// Куда сейчас идёт звук, если это не динамики мака: провод, наушники без заряда или колонка.
final class Plug: ObservableObject {
    static let shared = Plug()
    enum Kind: Equatable { case wire, head, speaker }
    struct Out: Equatable { var kind: Kind, name: String }
    /// Что мак знает об устройстве.
    struct Facts { var transport: UInt32 = 0, source: UInt32 = 0, terminal: UInt32 = 0, uid = "", name = "" }
    @Published private(set) var out: Out?
    private(set) var uid = ""
    private(set) var wireless = false      // звук идёт по блютузу

    private init() {
        var o = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListener(AudioObjectID(kAudioObjectSystemObject), &o, { _, _, _, _ in DispatchQueue.main.async { Plug.shared.look() }; return 0 }, nil)
        look()
    }
    func look() {
        var f = Self.facts()
        #if DEBUG
        if let e = ProcessInfo.processInfo.environment["MONOBROW_OUT"] { let blue = e.hasPrefix("bt:"); f = Facts(transport: blue ? kAudioDeviceTransportTypeBluetooth : kAudioDeviceTransportTypeUSB, uid: e, name: blue ? String(e.dropFirst(3)) : e) }
        #endif
        let o = f.flatMap(Self.sort); wireless = f.map { Self.blue($0.transport) } ?? false; uid = f?.uid ?? ""
        if o != out { out = o }
    }

    static func blue(_ t: UInt32) -> Bool { t == kAudioDeviceTransportTypeBluetooth || t == kAudioDeviceTransportTypeBluetoothLE }
    /// Решает, что это. nil: свои динамики мака, монитор или что-то программное.
    static func sort(_ f: Facts) -> Out? {
        let low = f.name.lowercased()
        func has(_ w: [String]) -> Bool { w.contains { low.contains($0) } }
        let head = has(["head", "buds", "pods", "beats", "earphone", "науш", "гарнитур"]), wired = head || [0x68647068 /* hdph */, 0x0302, 0x0402].contains(f.terminal)
        switch f.transport {
        case kAudioDeviceTransportTypeBuiltIn: return f.source == 0x6864706E /* hdpn */ || f.uid.contains("Headphone") ? Out(kind: .wire, name: "По проводу") : nil
        case kAudioDeviceTransportTypeUSB: return Out(kind: wired ? .wire : .speaker, name: f.name)
        // По блютузу мак и колонки называет наушниками, поэтому тут только имя, а тип потом уточняет Buds.
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return Out(kind: head ? .head : .speaker, name: f.name)
        case kAudioDeviceTransportTypeAirPlay: return Out(kind: .speaker, name: f.name)
        default: return nil
        }
    }

    private static func address(_ s: UInt32, _ scope: UInt32 = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress { .init(mSelector: s, mScope: scope, mElement: 0) }
    private static func number(_ o: AudioObjectID, _ s: UInt32, _ scope: UInt32 = kAudioObjectPropertyScopeGlobal) -> UInt32 {
        var a = address(s, scope), v: UInt32 = 0, n: UInt32 = 4; return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == 0 ? v : 0
    }
    private static func text(_ o: AudioObjectID, _ s: UInt32) -> String {
        var a = address(s), v: Unmanaged<CFString>?, n = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(o, &a, 0, nil, &n, $0) } == 0 ? (v?.takeRetainedValue() as String? ?? "") : ""
    }
    static func facts() -> Facts? {
        let d = number(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice); guard d != 0 else { return nil }
        var a = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput), n: UInt32 = 0, s: [AudioObjectID] = []
        if AudioObjectGetPropertyDataSize(d, &a, 0, nil, &n) == 0, n >= 4 { s = .init(repeating: 0, count: Int(n) / 4); AudioObjectGetPropertyData(d, &a, 0, nil, &n, &s) }
        return Facts(transport: number(d, kAudioDevicePropertyTransportType), source: number(d, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput),
                     terminal: s.first.map { number($0, kAudioStreamPropertyTerminalType) } ?? 0, uid: text(d, kAudioDevicePropertyDeviceUID), name: text(d, kAudioObjectPropertyName))
    }
}

struct PlugView: View {
    let out: Plug.Out
    var body: some View {
        VStack(spacing: 3) {
            Group { switch out.kind { case .wire: WireDoodle(); case .head: BudsDoodle(pair: false); case .speaker: SpeakerDoodle() } }.frame(width: 69, height: 54)
            Scrawl(text: out.name, size: 11.5, weight: .semibold).foregroundStyle(.white.opacity(0.75))
        }
        .frame(width: 84)
        .accessibilityElement(children: .ignore).accessibilityLabel(out.name)
    }
}

/// Затычки на проводе: провод запутался, как всегда.
struct WireDoodle: View {
    private let skin = Color(white: 0.56), dark = Color(white: 0.16)
    var body: some View {
        Canvas { ctx, box in
            var c = ctx; c.scaleBy(x: box.width / 46, y: box.width / 46)
            func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
            func cord(_ a: CGPoint, _ k1: CGPoint, _ k2: CGPoint, _ b: CGPoint, _ w: Double, _ col: Color) { var q = Path(); q.move(to: a); q.addCurve(to: b, control1: k1, control2: k2); c.stroke(q, with: .color(col), style: StrokeStyle(lineWidth: w, lineCap: .round)) }
            func oval(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ col: Color, _ s: Double) { c.fill(wonky(Path(ellipseIn: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)), s), with: .color(col)) }
            cord(p(10, 12), p(7, 24), p(19, 18), p(21, 25), 2.1, skin); cord(p(33, 10), p(37, 21), p(24, 17), p(21, 25), 2.1, skin)
            cord(p(21, 25), p(23, 35), p(9, 35), p(13, 28), 2.1, skin); cord(p(13, 28), p(17, 22), p(27, 35), p(34, 29.5), 2.1, skin)
            oval(11, 8.5, 14, 12.5, skin, 0.9); oval(7.6, 9, 4.2, 6.2, dark, 2.2)
            oval(33.5, 7.5, 11, 10.5, skin, 3.1); oval(36.4, 8, 3.4, 4.8, dark, 1.4)
            cord(p(34, 29.5), p(35.5, 29), p(36.5, 28.4), p(38, 28), 5, skin); cord(p(39, 27.6), p(40.5, 27.2), p(41.5, 26.4), p(43, 26), 2.2, Color(white: 0.78))
        }.accessibilityHidden(true)
    }
}

/// Колонка: косой ящик, динамики разного калибра.
struct SpeakerDoodle: View {
    private let skin = Color(white: 0.56), dark = Color(white: 0.16)
    var body: some View {
        Canvas { ctx, box in
            var c = ctx; c.scaleBy(x: box.width / 46, y: box.width / 46)
            func oval(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ col: Color, _ s: Double) { c.fill(wonky(Path(ellipseIn: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)), s, 0.5), with: .color(col)) }
            func wave(_ x: Double, _ y: Double, _ d: Double, _ h: Double) { var q = Path(); q.move(to: CGPoint(x: x, y: y - h)); q.addQuadCurve(to: CGPoint(x: x + d * 0.2, y: y + h), control: CGPoint(x: x + d, y: y - 1)); c.stroke(q, with: .color(skin.opacity(0.7)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round)) }
            var b = Path(); for (i, q) in [(12.0, 3.0), (32, 1.4), (34.5, 33), (11, 34.6)].enumerated() { let z = CGPoint(x: q.0, y: q.1); if i == 0 { b.move(to: z) } else { b.addLine(to: z) } }; b.closeSubpath()
            c.fill(wonky(b, 1.7, 1.1), with: .color(skin))
            oval(21, 9.6, 8, 7.4, dark, 2.2); oval(22.6, 23.4, 15.5, 14.6, dark, 0.8); oval(23.4, 24, 6, 5.4, skin, 3.1)
            wave(38, 17, 5, 5); wave(41, 16, 6, 9); wave(8, 18, -5, 6)
        }.accessibilityHidden(true)
    }
}
