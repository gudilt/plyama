import SwiftUI
import AppKit

/// Чем занят комок.
enum Act: String, CaseIterable { case smoke, fish, roll, beer, barbell, melt, swing, phone, knife, lamp, spray, sew, specs, dance, finger, rage
    #if KENT
    case joint      // только в сборке для кента
    #endif
    var seconds: Double { switch self {
        #if KENT
        case .joint: 17
        #endif
        case .smoke: 14; case .fish: 10.6; case .roll: 6.4; case .beer: 7.4; case .barbell: 8.6
        case .melt: 7.5; case .swing: 8; case .phone: 8.5; case .knife: 11; case .lamp: 8.4; case .spray: 11; case .sew: 10; case .specs: 9.8; case .dance: 9.6; case .finger: 1.6; case .rage: 3.6
    } }
    /// Всё делает нехотя. Только послать может быстро.
    var tempo: Double { self == .finger || self == .dance || self == .rage ? 1 : 0.68 }
    /// Сколько у действия разных концовок.
    var fates: Int { switch self { case .finger: 1; case .fish: 4; case .rage: 2; default: 3 } }
    /// Где это делать, доля ширины. nil = не сходя с места.
    var place: ClosedRange<Double>? { switch self {
        #if KENT
        case .joint: 0.12...0.72
        #endif
        case .smoke: 0.1...0.72; case .fish: 0.5...0.88; case .roll: 0.24...0.76; case .beer, .phone: 0.1...0.86
        case .barbell: 0.14...0.86; case .melt: 0.17...0.83; case .swing: 0.14...0.82; case .knife: 0.1...0.78; case .lamp: 0.1...0.9; case .spray: 0.15...0.82; case .sew: 0.2...0.88; case .specs: 0.12...0.84
        case .dance, .finger, .rage: nil
    } }
}

/// Пляма. Молчит и мается хуйнёй. По ночам спит, если не играет музыка.
final class Guy: ObservableObject {
    /// Мелкий живёт в свёрнутой чёлке, пока играет музыка: не ходит, мается на месте и иногда танцует.
    let small: Bool
    /// Во сколько раз мелкий медленнее большого, чтобы не отвлекал.
    static let lazy = 0.55
    private var speed: Double { small ? Self.lazy : 1 }
    init(small: Bool = false) { self.small = small; playing = small }
    @Published private(set) var act: Act?
    private(set) var start = Date(), from = 0.5, to = 0.5, travel = 0.0
    private(set) var seed = 0
    var playing = false
    private(set) var fate = 0
    /// Когда порезался и когда зашил. С дыркой ходит, пока не зашьёт, потом шов рассасывается за полторы минуты.
    private(set) var cutAt: Date?, sewnAt: Date?
    private var mustSew: Bool { sewnAt == nil && cutAt.map { Date().timeIntervalSince($0) > 20 } == true }
    private var lastFate: [Act: Int] = [:]
    private var bag: [Act] = []
    /// Чем маяться в этот раз, пока лень что-то делать. Виды безделья не повторяются, пока не покажет все.
    private(set) var idle: [Int] = []
    private var idleBag: [Int] = [], lastIdle = -1
    static let idles = 13
    private var spots: [Double] = []      // где недавно торчал
    private var watched = false
    private var awakeUntil = Date.distantPast
    #if DEBUG
    var hour: Int?
    #endif

    var asleep: Bool {
        var h = Calendar.current.component(.hour, from: Date())
        #if DEBUG
        h = hour ?? h
        #endif
        return (h >= 23 || h < 7) && !playing && Date() > awakeUntil
    }

    /// Крутится, только пока открыта вкладка. Пока не покажет всё, не повторяется.
    @MainActor func live() async {
        watched = true
        defer {
            begin(nil, wander: false); watched = false
            if !small {
            // Пока никто не смотрит, пересаживается: в следующий раз встретит в другом месте.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in if let self, !watched { to = fresh(0.1...0.9); from = to } }
            }
        }
        var rest = small ? Double.random(in: 14...25) : Double.random(in: 1.5...3.5)      // открыли панель: ждать первого действия недолго
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(rest))
            rest = small ? Double.random(in: 28...50) : Double.random(in: 9...18)         // а дальше подолгу тупит
            guard !Task.isCancelled else { return }
            if asleep || act != nil || (small && Pulse.shared.resting) { continue }
            if bag.isEmpty { bag = (small ? Self.tiny : Act.allCases.filter { ![.finger, .sew, .dance, .rage].contains($0) }).shuffled() }
            let a = mustSew ? .sew : bag.removeLast()
            if a == .dance, !playing { continue }      // без музыки не танцует
            begin(a)
            let mine = start
            try? await Task.sleep(for: .seconds(travel + a.seconds / a.tempo / speed))
            if start == mine, !Task.isCancelled { begin(nil) }
        }
    }
    #if KENT
    private static let tiny: [Act] = [.dance, .dance, .phone, .specs, .beer, .smoke, .joint]
    /// Когда накурился и когда отпустит. Общее на большого и мелкого: это один и тот же пляма.
    private static var highAt: Date?, highTill = Date.distantPast
    static func high(_ now: Date) -> Double {
        guard let h = highAt else { return 0 }
        func e(_ x: Double) -> Double { let v = min(1, max(0, x)); return v * v * (3 - 2 * v) }
        return e(now.timeIntervalSince(h) / 5) * e(highTill.timeIntervalSince(now) / 25)
    }
    private func puff() {
        if let h = Self.highAt, h > start { Self.highAt = nil }      // отвлекли раньше, чем успел накуриться
        guard act == .joint else { return }
        let h = start.addingTimeInterval(travel + 8 / (Act.joint.tempo * speed))
        if Self.high(start) < 0.05 { Self.highAt = h }
        Self.highTill = h.addingTimeInterval(210)
    }
    #else
    private static let tiny: [Act] = [.dance, .dance, .phone, .specs, .beer, .smoke]
    #endif
    private static let jumpy: Set<Int> = [3, 5, 10, 12]      // вздрагивает, чихает, икает, дёргается за курсором: в углу глаза это мешает
    /// Место, где он давно не был: из нескольких случайных берём самое далёкое от последних.
    private func fresh(_ p: ClosedRange<Double>) -> Double {
        func far(_ x: Double) -> Double { (spots + [to]).map { abs($0 - x) }.min()! }
        let x = (0..<4).map { _ in Double.random(in: p) }.max { far($0) < far($1) }!
        spots = (spots + [x]).suffix(3)
        return x
    }
    func begin(_ a: Act?, wander: Bool = true) {
        from = to
        if small { } else if let p = a?.place {
            // Если можно не вставать, иногда не встаёт. Иначе ковыляет на новое место.
            if !(p.contains(to) && Double.random(in: 0...1) < 0.25) { to = fresh(p) }
        }
        if a == nil {
            if wander, !small, act != .finger, Double.random(in: 0...1) < 0.35 { to = fresh(0.08...0.92) }      // уползает лениться в другой угол
            idle = (0..<5).map { _ in 
                if idleBag.isEmpty { idleBag = (0..<Self.idles).filter { !small || !Self.jumpy.contains($0) }.shuffled(); if idleBag.last == lastIdle { idleBag.swapAt(0, idleBag.count - 1) } }
                lastIdle = idleBag.removeLast(); return lastIdle
            }
            if small { idle = idle.flatMap { [-1, $0] } }      // через раз просто сидит
        }
        travel = abs(to - from) < 0.06 ? 0 : (2.6 + 4.5 * abs(to - from)) * (1 + Mac.shared.tired)      // батарея садится, еле ползёт
        if let a {           // концовка не повторяет прошлую
            if let w = sewnAt, Date().timeIntervalSince(w) > 110 { cutAt = nil; sewnAt = nil }
            fate = (0..<a.fates).filter { (a.fates == 1 || $0 != lastFate[a]) && !(a == .knife && $0 == 1 && cutAt != nil) && !(small && a == .dance && $0 == 1) }.randomElement()!      // второй раз поверх раны не режется
            lastFate[a] = fate
        }
        start = Date(); seed += 1; act = a
        if small { Pulse.shared.lively = a != nil }
        #if KENT
        puff()
        #endif
        if let c = cutAt, c > start { cutAt = nil }      // отвлекли раньше, чем успел порезаться
        if let w = sewnAt, w > start { sewnAt = nil }    // не дали дошить, начнёт заново
        if a == .knife, fate == 1 { cutAt = start.addingTimeInterval(travel + 5 / Act.knife.tempo); sewnAt = nil }
        if a == .sew { sewnAt = start.addingTimeInterval(travel + 7.2 / Act.sew.tempo) }
    }

    #if DEBUG
    func pose(_ a: Act, _ f: Int, _ sec: Double) { begin(a); fate = f; from = to; travel = 0; start = Date().addingTimeInterval(-sec / a.tempo); cutAt = a == .knife && f == 1 ? start.addingTimeInterval(5 / a.tempo) : a == .sew ? .distantPast : nil; sewnAt = nil
        #if KENT
        puff()
        #endif
    }
    func idle(_ sec: Double) { begin(nil, wander: false); travel = 0; start = Date().addingTimeInterval(-sec) }
    func gait(_ g: Int, _ p: Double) { act = .melt; from = 0.2; to = 0.8; travel = 100; seed = g; start = Date().addingTimeInterval(-p * 100) }
    #endif

    /// Ткнули: просыпается и показывает, что он об этом думает.
    func poke() {
        let woken = asleep, a: Act = woken ? .rage : .finger      // разбудили среди ночи: бесится
        begin(a)
        // Либо проорался и какое-то время не спит, либо глянул как на говно и сразу дрыхнет дальше.
        awakeUntil = Date().addingTimeInterval(woken && fate == 1 ? a.seconds : 60)
        let mine = start
        DispatchQueue.main.asyncAfter(deadline: .now() + a.seconds) { [weak self] in if self?.start == mine { self?.begin(nil, wander: !woken) } }
    }
}
