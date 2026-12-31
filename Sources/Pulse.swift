import SwiftUI

/// Общий такт для мелкого плямы и точек в свёрнутой чёлке. Дороже всего не нарисовать кадр, а заставить мак пересобрать экран,
/// поэтому оба меняются разом и не чаще, чем нужно. Никто не трогает мак: такт встаёт, и чёлка не стоит ничего.
final class Pulse: ObservableObject {
    static let shared = Pulse()
    @Published private(set) var now = Date()
    /// Человек отошёл: пляма дрыхнет, точки лежат.
    @Published private(set) var resting = false
    var onRest: (() -> Void)?, dots: (() -> Void)?
    /// Пляма чем-то занят, а не просто сидит: рисуем чаще.
    var lively = false { didSet { tune() } }
    var dark = false { didSet { tune() } }      // экран спит
    private var seen = 0, timer: Timer?, guardian: Timer?, rate = 0.0
    static let patience = 120.0
    #if DEBUG
    var fakeIdle: Double?
    #endif

    /// Бережём батарею: включён «Эконом» или мак не на зарядке.
    static var thrifty: Bool { UserDefaults.standard.bool(forKey: "eco") || !Mac.shared.plugged }

    func join() { seen += 1; tune() }
    func leave() { seen -= 1; tune() }
    /// Мышка шевельнулась.
    func wake() { if resting { rest(false) } }

    func tune() {
        let on = seen > 0 && !dark, want = !on || resting ? 0 : Self.thrifty ? (lively ? 15.0 : 12) : 30
        if on, guardian == nil {
            let g = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.look() }
            g.tolerance = 1; RunLoop.main.add(g, forMode: .common); guardian = g
        } else if !on { guardian?.invalidate(); guardian = nil }
        guard want != rate else { return }
        rate = want; timer?.invalidate(); timer = nil
        guard want > 0 else { return }
        let t = Timer(timeInterval: 1 / want, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.1 / want; RunLoop.main.add(t, forMode: .common); timer = t
        tick()
    }
    private func tick() { now = Date(); dots?() }

    private func look() {
        var idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        #if DEBUG
        idle = fakeIdle ?? idle
        #endif
        let away = Self.thrifty && idle > (resting ? 4 : Self.patience)
        if away != resting { rest(away) } else { tune() }      // могли воткнуть зарядку или щёлкнуть «Эконом»
    }
    private func rest(_ on: Bool) {
        resting = on; tick(); tune(); onRest?()
    }
}

/// Перерисовывает содержимое по общему такту.
struct Paced<C: View>: View {
    @ObservedObject private var pulse = Pulse.shared
    @ViewBuilder let content: (Date) -> C
    var body: some View { content(pulse.now).onAppear { pulse.join() }.onDisappear { pulse.leave() } }
}
