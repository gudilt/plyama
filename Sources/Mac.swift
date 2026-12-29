import AppKit
import CoreAudio
import ApplicationServices
import IOKit.ps

/// Как там мак: греется ли, сколько батареи. Пляма по этому потеет и дохнет.
final class Mac {
    static let shared = Mac()
    static var moods: Bool { UserDefaults.standard.object(forKey: "moods") as? Bool ?? true }
    private(set) var load = 0.0
    var battery = 100, plugged = true
    var onHot: (() -> Void)?
    private var timer: Timer?, last: (busy: UInt64, all: UInt64)?, hotFor = 0, shownHot = Date.distantPast
    #if DEBUG
    var fakeHeat: Double?, fakeTired: Double?
    #endif

    /// 0…1: насколько жарко. Греет долгая нагрузка, а не секундный всплеск.
    var heat: Double {
        #if DEBUG
        if let fakeHeat { return fakeHeat }
        #endif
        guard Self.moods else { return 0 }
        let t = ProcessInfo.processInfo.thermalState
        return min(1, max(0, (load - 0.5) / 0.3, t == .critical ? 1 : t == .serious ? 0.7 : 0))
    }
    /// 0…1: насколько сел.
    var tired: Double {
        #if DEBUG
        if let fakeTired { return fakeTired }
        #endif
        return !Self.moods || plugged || battery > 20 ? 0 : battery > 10 ? 0.55 : 1
    }

    func watch() {
        sample()
        let t = Timer(timeInterval: 6, repeats: true) { [weak self] _ in self?.sample() }
        t.tolerance = 2; RunLoop.main.add(t, forMode: .common); timer = t
    }
    private func sample() {
        Knobs.shared.grab()      // разрешение могли дать только что
        var i = host_cpu_load_info(), n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self(); defer { mach_port_deallocate(mach_task_self_, host) }
        guard withUnsafeMutablePointer(to: &i, { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &n) } }) == KERN_SUCCESS else { return }
        let k = i.cpu_ticks, busy = UInt64(k.0) + UInt64(k.1) + UInt64(k.3), all = busy + UInt64(k.2)
        if let l = last, all > l.all, busy >= l.busy { load += (Double(busy - l.busy) / Double(all - l.all) - load) * 0.4 }
        last = (busy, all)
        // Полминуты пашет на износ: выскочить и показать, но не чаще раза в 20 минут.
        hotFor = heat > 0.75 ? hotFor + 1 : 0
        if hotFor >= 5, Date().timeIntervalSince(shownHot) > 1200 { shownHot = Date(); onHot?() }
    }
}

/// Следит за громкостью и яркостью. Только смотрит, разрешений не просит.
final class Knobs {
    static let shared = Knobs()
    static var on: Bool { UserDefaults.standard.object(forKey: "knobs") as? Bool ?? true }
    var onVolume: ((Double, Bool) -> Void)?, onLight: ((Double) -> Void)?
    private var device = AudioObjectID(0), was: (Double, Bool)?, quiet = Date.distantPast
    private var trail: [(at: Date, v: Double)] = [], shownLight = Date.distantPast
    private static let volume = AudioObjectPropertyAddress(mSelector: 0x766d7663 /* vmvc: общая громкость */, mScope: kAudioObjectPropertyScopeOutput, mElement: 0)
    private static let mute = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioObjectPropertyScopeOutput, mElement: 0)
    private static let output = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)

    func watch() {
        var o = Self.output
        AudioObjectAddPropertyListener(AudioObjectID(kAudioObjectSystemObject), &o, { _, _, _, _ in DispatchQueue.main.async { Knobs.shared.pick() }; return 0 }, nil)
        pick(); light(); grab()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.quiet = Date().addingTimeInterval(4) }
    }

    // MARK: Громкость

    private static let changed: AudioObjectPropertyListenerProc = { _, _, _, _ in DispatchQueue.main.async { Knobs.shared.heard() }; return 0 }
    /// Наушники воткнули или вынули: громкость у них своя, это не повод выскакивать.
    private func pick() {
        for a in [Self.volume, Self.mute] where device != 0 { var a = a; AudioObjectRemovePropertyListener(device, &a, Self.changed, nil) }
        device = Self.get(AudioObjectID(kAudioObjectSystemObject), Self.output, AudioObjectID(0)) ?? 0
        guard device != 0 else { return }
        for a in [Self.volume, Self.mute] { var a = a; AudioObjectAddPropertyListener(device, &a, Self.changed, nil) }
        was = now(); quiet = Date().addingTimeInterval(2); stuck = true
    }
    private func now() -> (Double, Bool)? { Self.get(device, Self.volume, Float32(0)).map { (Double($0), Self.get(device, Self.mute, UInt32(0)) == 1) } }
    private func heard() {
        guard let n = now() else { return }
        defer { was = n }
        guard let w = was, abs(w.0 - n.0) > 0.002 || w.1 != n.1, Date() > quiet, Self.on else { return }
        onVolume?(n.0, n.1)
    }
    private func put(_ v: Double) -> Bool { var a = Self.volume, x = Float32(v); return device != 0 && AudioObjectSetPropertyData(device, &a, 0, nil, 4, &x) == 0 }
    private func hush(_ on: Bool) -> Bool { var a = Self.mute, x: UInt32 = on ? 1 : 0; return device != 0 && AudioObjectSetPropertyData(device, &a, 0, nil, 4, &x) == 0 }

    // MARK: Кнопки вместо мака, чтобы его плашка не вылезала

    private var tap: CFMachPort?
    /// Наушники выдернули с зажатой кнопкой: мак не узнал, что её отпустили, и сам крутит громкость до упора. Такие повторы не слушаем, пока кнопку не нажмут заново.
    private var stuck = false
    /// Можно ли сейчас показать пляму. Нельзя: отдаём кнопку маку, пусть показывает сам.
    var free: () -> Bool = { true }
    #if DEBUG
    var tapped: Bool { tap != nil }
    func swap() { pick() }      // как будто сменилось устройство
    #endif

    /// Нужен «Универсальный доступ». Подписываемся только на системные кнопки (громкость, яркость, плеер), обычные клавиши сюда не приходят.
    func grab() {
        guard tap == nil, Self.on, AXIsProcessTrusted() else { return }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: 1 << 14, callback: { _, type, e, _ in
            let k = Knobs.shared
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let t = k.tap { CGEvent.tapEnable(tap: t, enable: true) }; return Unmanaged.passUnretained(e) }
            return k.key(e) ? nil : Unmanaged.passUnretained(e)
        }, userInfo: nil)
        guard let tap else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    }
    /// true: сделали сами, маку не отдаём. Если что-то не вышло, кнопка работает как обычно.
    private func key(_ e: CGEvent) -> Bool {
        guard Self.on, free(), let n = NSEvent(cgEvent: e), n.type == .systemDefined, n.subtype.rawValue == 8 else { return false }
        #if DEBUG
        NSLog("KEY код %d %@ повтор %d от процесса %lld громкость %.4f", (n.data1 >> 16) & 0xFFFF, (n.data1 >> 8) & 0xFF == 0xA ? "вниз" : "вверх", n.data1 & 0xFF, e.getIntegerValueField(.eventSourceUnixProcessID), now()?.0 ?? -1)
        #endif
        let code = (n.data1 >> 16) & 0xFFFF, down = (n.data1 >> 8) & 0xFF == 0xA, mods = n.modifierFlags.intersection([.option, .shift, .command, .control])
        guard [0, 1, 2, 3, 7].contains(code), mods.isEmpty || mods == [.option, .shift] || mods == .shift else { return false }      // с Option мак открывает настройки
        let fine = mods == [.option, .shift] ? 64.0 : 16
        func next(_ v: Double, _ up: Bool) -> Double { min(1, max(0, ((v * fine).rounded() + (up ? 1 : -1)) / fine)) }
        if code == 2 || code == 3 {
            guard let read, let write else { return false }
            var v: Float = 0; guard read(screen, &v) == 0 else { return false }
            guard down else { return true }
            let to = next(Double(v), code == 2); guard write(screen, Float(to)) == 0 else { return false }
            shownLight = Date(); onLight?(to); return true
        }
        if down { if n.data1 & 1 == 0 { stuck = false } else if stuck { return true } }
        guard let (v, m) = now() else { return false }
        guard down else { return true }
        if code == 7 {
            if n.data1 & 1 == 1 { return true }      // держат кнопку: не мигать
            guard hush(!m) else { return false }
            was = (v, !m); onVolume?(v, !m); return true
        }
        let to = next(v, code == 0); guard put(to) else { return false }
        if m { _ = hush(false) }
        was = (to, false); onVolume?(to, false); return true
    }

    private static func get<T>(_ o: AudioObjectID, _ a: AudioObjectPropertyAddress, _ zero: T) -> T? {
        var a = a, v = zero, n = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(o, &a, 0, nil, &n, $0) } == 0 ? v : nil
    }

    // MARK: Яркость

    private typealias Read = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Watch = @convention(c) (UInt32, UInt32, CFNotificationCallback) -> Int32
    private typealias Write = @convention(c) (UInt32, Float) -> Int32
    private var read: Read?, write: Write?, screen: UInt32 = 0
    private func light() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW), let r = dlsym(h, "DisplayServicesGetBrightness"), let w = dlsym(h, "DisplayServicesRegisterForBrightnessChangeNotifications") else { return }
        var ids = [UInt32](repeating: 0, count: 8), n: UInt32 = 0; CGGetActiveDisplayList(8, &ids, &n)
        guard let s = ids.prefix(Int(n)).first(where: { CGDisplayIsBuiltin($0) != 0 }) else { return }
        screen = s; read = unsafeBitCast(r, to: Read.self); write = dlsym(h, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: Write.self) }
        _ = unsafeBitCast(w, to: Watch.self)(s, s) { _, _, _, _, _ in DispatchQueue.main.async { Knobs.shared.glowed() } }
        var v: Float = 0; if read!(s, &v) == 0 { trail = [(Date(), Double(v))] }
    }
    private var waiting: DispatchWorkItem?, cable = Date.distantPast
    /// От розетки ли мак прямо сейчас.
    var outlet: () -> Bool = { IOPSGetProvidingPowerSourceType(IOPSCopyPowerSourcesInfo().takeRetainedValue()).takeUnretainedValue() as String == kIOPSACPowerValue }
    /// Дёрнули зарядку: дальше несколько секунд яркость меняет мак, а не человек. Кнопки работают как обычно.
    func cabled() { cable = Date().addingTimeInterval(5); waiting?.cancel(); waiting = nil; shownLight = .distantPast }
    /// Автояркость ползёт медленно, а кнопка меняет рывком: реагируем только на рывок.
    private func glowed() {
        var v: Float = 0; guard let read, read(screen, &v) == 0 else { return }
        let now = Date(), x = Double(v), fresh = trail.filter { now.timeIntervalSince($0.at) < 0.5 }, base = fresh.first?.v ?? trail.last?.v ?? x
        trail = fresh + [(now, x)]
        guard Self.on, now > quiet, now > cable, abs(x - base) > 0.03 || now.timeIntervalSince(shownLight) < 1.2 else { return }
        if now.timeIntervalSince(shownLight) < 1.2 { shownLight = now; onLight?(x); return }
        // Воткнули или выдернули зарядку: мак сам меняет яркость, это не человек. Про зарядку он иногда узнаёт чуть позже, поэтому ждём.
        guard waiting == nil else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            waiting = nil
            if Date() < cable || outlet() != Mac.shared.plugged { return }
            var v: Float = 0; guard read(screen, &v) == 0 else { return }
            shownLight = Date(); onLight?(Double(v))
        }
        waiting = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
    }
}
