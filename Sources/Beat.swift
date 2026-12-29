import AppKit
import CoreAudio

/// Слушает звук только плеера (Spotify или Apple Music), пока играет трек.
/// Ничего не записывает: из каждого куска остаётся одно число, сам звук выбрасывается.
final class Beat {
    static let shared = Beat()
    /// Высоты трёх точек 0…1 или nil, если звука не слышно (нет разрешения или тишина).
    var sink: (([Float]?) -> Void)?
    /// Последний уровень баса, nil если звука не слышно. Только главный поток.
    private(set) var level: Float?

    private let queue = DispatchQueue(label: "monobrow.beat", qos: .userInteractive)
    private var tap = AudioObjectID(kAudioObjectUnknown), device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var wanted: String?
    private var meter = BeatMeter()
    private var history: [Float] = []
    private var silent: Double = 0, hearing = false
    private var lastSent: [Float] = [0, 0, 0]

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "beat") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "beat") }
    }

    /// bundle nil = перестать слушать.
    func listen(to bundle: String?) {
        queue.async { [self] in
            guard bundle != wanted else { return }
            stop()
            wanted = bundle
            if let bundle { start(bundle, tries: 5) }
        }
    }

    private func start(_ bundle: String, tries: Int) {
        guard wanted == bundle, device == kAudioObjectUnknown else { return }
        let procs = Self.processes(bundle)
        guard !procs.isEmpty else {
            if tries > 0 { queue.asyncAfter(deadline: .now() + 1) { self.start(bundle, tries: tries - 1) } }
            else { NSLog("Monobrow beat: плеер не отдаёт звук") }
            return
        }
        let d = CATapDescription(stereoMixdownOfProcesses: procs)
        d.name = "Monobrow"
        d.isPrivate = true
        d.muteBehavior = .unmuted
        guard check(AudioHardwareCreateProcessTap(d, &tap), "tap") else { stop(); return }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: format))
        var addr = Self.address(kAudioTapPropertyFormat)
        guard check(AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, &format), "format") else { stop(); return }

        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Monobrow",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: d.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        guard check(AudioHardwareCreateAggregateDevice(agg as CFDictionary, &device), "device") else { stop(); return }
        // Куски побольше: реже просыпаемся, меньше жрём.
        var frames: UInt32 = 1024
        addr = Self.address(kAudioDevicePropertyBufferFrameSize)
        AudioObjectSetPropertyData(device, &addr, 0, nil, 4, &frames)

        let rate = Float(format.mSampleRate)
        meter = BeatMeter(); history = []; silent = 0; hearing = false
        guard check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue, { [weak self] _, input, _, _, _ in
            self?.process(input, rate)
        }), "proc"), check(AudioDeviceStart(device, proc), "start") else { stop(); return }
        NSLog("Monobrow beat: слушаю \(bundle), \(Int(rate)) Гц, кусок \(frames)")
    }

    private func process(_ input: UnsafePointer<AudioBufferList>, _ rate: Float) {
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let b = list.first, let raw = b.mData, rate > 0 else { return }
        let ch = max(1, Int(b.mNumberChannels))
        let s = UnsafeBufferPointer(start: raw.assumingMemoryBound(to: Float.self), count: Int(b.mDataByteSize) / 4)
        let dt = Double(s.count / ch) / Double(rate)

        // Без разрешения macOS отдаёт ровные нули.
        silent = s.contains { $0 != 0 } ? 0 : silent + dt
        let now = silent < 1.5 && (hearing || silent == 0)
        if now != hearing {
            hearing = now
            NSLog("Monobrow beat: \(now ? "слышу звук" : "тишина")")
            if !now { DispatchQueue.main.async { self.level = nil; self.sink?(nil) } }
        }
        guard hearing else { return }

        // Удар пробегает по точкам слева направо с задержкой ~60 мс.
        history.append(meter.feed(s, stride: ch, rate: rate))
        let lag = max(1, Int((0.06 / dt).rounded()))
        if history.count > lag * 2 + 1 { history.removeFirst(history.count - lag * 2 - 1) }
        let out = (0..<3).map { i -> Float in let j = history.count - 1 - i * lag; return j >= 0 ? history[j] : 0 }
        guard zip(out, lastSent).contains(where: { abs($0 - $1) > 0.04 }) else { return }
        lastSent = out
        DispatchQueue.main.async { self.level = out[0]; self.sink?(out) }
    }

    private func stop() {
        if device != kAudioObjectUnknown {
            if let proc { AudioDeviceStop(device, proc); AudioDeviceDestroyIOProcID(device, proc) }
            AudioHardwareDestroyAggregateDevice(device)
        }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        proc = nil; device = AudioObjectID(kAudioObjectUnknown); tap = AudioObjectID(kAudioObjectUnknown)
        hearing = false
        DispatchQueue.main.async { self.level = nil; self.sink?(nil) }
    }

    private func check(_ s: OSStatus, _ what: String) -> Bool {
        if s != noErr { NSLog("Monobrow beat: ошибка \(what) \(s)") }
        return s == noErr
    }

    private static func address(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        .init(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    /// Плеер может играть из вспомогательного процесса, поэтому берём все с его именем.
    private static func processes(_ bundle: String) -> [AudioObjectID] {
        var a = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(sys, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { id in
            var p = address(kAudioProcessPropertyBundleID), s = UInt32(MemoryLayout<CFString?>.size)
            var name: Unmanaged<CFString>?
            guard AudioObjectGetPropertyData(id, &p, 0, nil, &s, &name) == noErr, let n = name?.takeRetainedValue() as String? else { return false }
            return n == bundle || n.hasPrefix(bundle + ".")
        }
    }
}
