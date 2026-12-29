import SwiftUI
import AVFoundation

/// Таймер из родных «Часов» мака, поставленный руками, через Siri или из Spotlight. Мы только смотрим, управляют им «Часы».
struct ClockTimer: Equatable {
    var id: String, ends: Date? = nil, left = 0.0, dismissed: Date? = nil, fired: Date? = nil, tone: String? = nil

    /// Служба таймеров держит их в своих настройках, читать их можно без разрешений.
    static func all() -> [ClockTimer] {
        let app = "com.apple.mobiletimerd" as CFString
        CFPreferencesAppSynchronize(app)
        guard let box = CFPreferencesCopyAppValue("MTTimers" as CFString, app) as? [String: Any], let list = box["MTTimers"] as? [[String: Any]] else { return [] }
        return list.compactMap { ($0["$MTTimer"] as? [String: Any]).flatMap(read) }
    }
    /// Файл того самого звонка, который выбран в «Часах». Берём прямо из системы.
    var sound: URL? {
        guard let tone, tone.hasPrefix("system:") else { return nil }
        let name = String(tone.dropFirst(7)), dir = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources")
        for d in ["Ringtones", "AlertTones"] {
            let all = (try? FileManager.default.contentsOfDirectory(at: dir.appendingPathComponent(d), includingPropertiesForKeys: nil)) ?? []
            func base(_ u: URL) -> String { u.deletingPathExtension().lastPathComponent }
            if let u = all.first(where: { base($0) == name }) ?? all.first(where: { base($0).hasPrefix(name + "-Encore") }) { return u }
        }
        return nil
    }
    static func read(_ d: [String: Any]) -> ClockTimer? {
        guard let id = d["MTTimerID"] as? String, let state = d["MTTimerState"] as? Int else { return nil }
        func dig<T>(_ v: Any?, _ t: T.Type) -> T? { (v as? T) ?? (v as? [String: Any])?.values.lazy.compactMap { dig($0, t) }.first }
        let when = dig(d["MTTimerFireTime"], Date.self), rest = dig(d["MTTimerFireTime"], Double.self) ?? 0
        return ClockTimer(id: id, ends: state == 3 ? when : nil, left: state == 2 ? rest : 0, dismissed: d["MTTimerDismissedDate"] as? Date, fired: d["MTTimerFiredDate"] as? Date,
                          tone: ((d["MTTimerSound"] as? [String: Any])?["$MTSound"] as? [String: Any])?["MTSoundToneID"] as? String)      // 1 стоит, 2 на паузе, 3 идёт
    }
}

final class Timing: ObservableObject {
    @Published private(set) var left: Int?          // сколько секунд осталось; nil = таймера нет
    @Published private(set) var paused = false
    var onRing: ((Bool) -> Void)?
    private var id = "", ends: Date?, tick: Timer?, look: Timer?, player: AVAudioPlayer?, hush: DispatchWorkItem?, rang = Date.distantPast, ringing = false
    private var sound: URL?, alone = false      // alone: уведомление «Часов» закрыли, звеним сами
    private var activity: NSObjectProtocol?
    #if DEBUG
    var fake: [ClockTimer]?
    #endif

    static func text(_ s: Int) -> String {
        func two(_ v: Int) -> String { v < 10 ? "0\(v)" : "\(v)" }
        return s >= 3600 ? "\(s / 3600):\(two(s / 60 % 60)):\(two(s % 60))" : "\(s / 60):\(two(s % 60))"
    }

    func watch() {
        for k in ["timerMinutes", "timerVoice", "timerEnds", "timerYell"] { UserDefaults.standard.removeObject(forKey: k) }
        check()
        let t = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in self?.check() }
        t.tolerance = 0.5; RunLoop.main.add(t, forMode: .common); look = t
    }
    /// Ближайший из идущих, а если все стоят на паузе, то она.
    func check() {
        var all = ClockTimer.all()
        #if DEBUG
        if let fake { all = fake }
        #endif
        if ringing, !alone, let d = all.first(where: { $0.id == id })?.dismissed, d > rang.addingTimeInterval(-1) { shut() }      // выключили в «Часах»
        // Совсем короткий мог прозвенеть между проверками: узнаём по отметке, что звонит прямо сейчас.
        if !ringing, let t = all.first(where: { t in t.fired.map { Date().timeIntervalSince($0) < 6 && $0 > rang.addingTimeInterval(2) && (t.dismissed ?? .distantPast) < $0 } ?? false }) { id = t.id; sound = t.sound; ring(t.fired!) }
        if let t = all.filter({ ($0.ends ?? .distantPast) > Date() }).min(by: { $0.ends! < $1.ends! }) {
            sound = t.sound
            if t.ends != ends || t.id != id { id = t.id; run(until: t.ends!) }
        } else if let t = all.filter({ $0.left > 0 }).min(by: { $0.left < $1.left }) {
            rest(); id = t.id; let l = Int(t.left.rounded(.up)); if left != l { left = l }; if !paused { paused = true }
        } else if ends.map({ $0.timeIntervalSinceNow > 0.3 }) ?? true, left != nil { rest(); paused = false; left = nil }      // отменили
    }

    private func run(until e: Date) {
        rest(); ends = e; if paused { paused = false }; left = max(1, Int(e.timeIntervalSinceNow.rounded(.up)))
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "идёт таймер")
        let t = Timer(fire: e.addingTimeInterval(-Double(left! - 1)), interval: 1, repeats: true) { [weak self] _ in self?.beat() }
        t.tolerance = 0.03; RunLoop.main.add(t, forMode: .common); tick = t
    }
    private func rest() {
        tick?.invalidate(); tick = nil; ends = nil
        if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
    }
    private func beat() {
        guard let e = ends else { return }
        let l = Int((e.timeIntervalSinceNow - 0.05).rounded(.up))
        if l > 0 { left = l; return }
        rest(); left = nil
        if Date().timeIntervalSince(e) < 60 { ring(e) } else { rang = e }      // мак спал и проспал: поздно орать
    }
    private func ring(_ at: Date) {
        rang = at
        ringing = true; alone = false; onRing?(true); hold(45)
        // Закрываем уведомление «Часов» и подхватываем тот же звонок сами. Не вышло: ничего не трогаем, звонят они.
        guard Stopper.allowed, let sound, let p = try? AVAudioPlayer(contentsOf: sound), p.prepareToPlay() else { return }
        alone = true
        Stopper.stop { [weak self] ok in
            guard let self, ringing, rang == at else { return }
            guard ok else { alone = false; return }
            p.numberOfLoops = -1; p.isMeteringEnabled = true; p.play(); player = p; hold(180)
        }
    }
    /// Никого нет рядом: позвенел и хватит.
    private func hold(_ sec: Double) {
        let w = DispatchWorkItem { [weak self] in self?.shut() }
        hush?.cancel(); hush = w; DispatchQueue.main.asyncAfter(deadline: .now() + sec, execute: w)
    }
    /// Ткнули в него: замолкает сам и глушит «Часы».
    func stop() { let mine = alone; shut(); if !mine { Stopper.stop() } }
    func shut() { ringing = false; alone = false; stopSound(); onRing?(false) }

    /// Насколько громко орёт прямо сейчас, 0…1: под это открывается рот. Без звука просто разевает.
    var loud: Double {
        guard let p = player else { let t = Date().timeIntervalSince(rang).truncatingRemainder(dividingBy: 2.6); return min(1, max(0.1, min(t / 0.35, (2.3 - t) / 0.5))) * (0.88 + 0.12 * sin(t * 19)) }
        p.updateMeters(); return min(1, max(0, Double(p.averagePower(forChannel: 0)) / 26 + 1.25))
    }
    private func stopSound() { hush?.cancel(); hush = nil; player?.stop(); player = nil }
    static func openClock() { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Clock.app")) }
}

/// Остаток времени в свёрнутой чёлке.
struct TimeTag: View {
    @ObservedObject var timing: Timing
    var body: some View {
        if let l = timing.left { Scrawl(text: Timing.text(l), size: l >= 3600 ? 10.5 : 12.5, weight: .heavy).foregroundStyle(.white.opacity(timing.paused ? 0.4 : l <= 10 ? 1 : 0.8)).accessibilityLabel("Осталось \(Timing.text(l))") }
    }
}

/// Вкладка есть, только пока таймер идёт.
struct TimerTab: View {
    @ObservedObject var timing: Timing
    var body: some View {
        HStack(spacing: 14) {
            let l = timing.left ?? 0
            VStack(spacing: 0) {
                Scrawl(text: Timing.text(l), size: l >= 3600 ? 38 : 46, weight: .heavy).foregroundStyle(.white.opacity(timing.paused ? 0.45 : 1))
                if timing.paused { Scrawl(text: "на паузе", size: 11.5).foregroundStyle(.white.opacity(0.5)) }
            }.frame(maxWidth: .infinity)
            Button(action: Timing.openClock) {
                HStack(spacing: 7) { Doodle(.clock).frame(width: 18, height: 18); Scrawl(text: "Часы", size: 14) }.frame(width: 112, height: 42)
            }.buttonStyle(Squish(fill: 0.1, seed: 2.7)).foregroundStyle(.white).accessibilityLabel("Открыть Часы")
        }.padding(.horizontal, 18).padding(.vertical, 10)
    }
}
