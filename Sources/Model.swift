import SwiftUI
import AppKit

enum Tab { case face, music, shelf, clip, timer, settings
    static let main: [Tab] = [.face, .music, .shelf]
    var icon: Doodle.Kind { switch self { case .face: .blob; case .music: .note; case .shelf: .tray; case .clip: .clip; case .timer: .clock; case .settings: .dots } }
    var help: String { switch self { case .face: "Пляма"; case .music: "Музыка"; case .shelf: "Полка"; case .clip: "Буфер"; case .timer: "Таймер"; case .settings: "Настройки" } }
}

enum Toast: Equatable { case track, charging(Int), unplugged(Int), volume, light, hot, low(Int)
    /// Вместо надписи выскакивает сам пляма.
    var show: Show? { switch self { case .volume: .volume; case .light: .light; case .hot: .hot; case .low: .low; default: nil } }
}

/// Всё состояние моноброви: размер, вкладка, что сейчас происходит.
final class NotchModel: ObservableObject {
    @Published var notch = CGSize(width: 185, height: 32)
    @Published var expanded = false
    @Published var hovering = false
    @Published var tab: Tab = .face
    @Published var dragActive = false { didSet { if dragActive, !oldValue, munchStart == nil { grabbed = nil } } }
    @Published var munchStart: Date?
    /// Когда схватил последний файл. Живёт дольше munchStart, чтобы рот не открывался заново, пока пляма исчезает.
    private(set) var grabbed: Date?
    @Published var toast: Toast?
    @Published var wings = false          // «крылья» по бокам, пока играет музыка

    @Published var counting = false       // идёт таймер, остаток виден в чёлке
    @Published var ringing = false        // время вышло, орёт
    @Published private(set) var muted = false
    @Published private(set) var level = 0.0      // громкость или яркость, которую сейчас показываем
    var hurry = false                     // последние секунды таймера
    /// Впереди игра: сами не раскрываемся и не выскакиваем.
    var gaming = false { didSet { if gaming, !oldValue { expanded = false; hovering = false; if toast != nil, !knob { toast = nil } } } }

    var menuOpen = false
    var draggingOut = false
    var windowFrame: CGRect = .zero
    private var toastWork: DispatchWorkItem?

    static let wing: CGFloat = 38
    static let gauge: CGFloat = 58        // громкость и яркость: по бокам чёлки, не ниже неё
    var side: CGFloat { counting ? 50 : Self.wing }      // времени нужно чуть больше места, чем точкам
    /// Крутят громкость или яркость. Показываем даже поверх открытой панели, она потом вернётся.
    var knob: Bool { toast == .volume || toast == .light }
    /// Пляму спрятали пятью кликами: музыка играет, а чёлка пустая. Помнится и после перезапуска.
    @Published var tucked = UserDefaults.standard.bool(forKey: "tucked") { didSet { UserDefaults.standard.set(tucked, forKey: "tucked") } }
    var winged: Bool { (wings && !tucked) || counting }

    var eating: Bool { dragActive || munchStart != nil }

    /// Насколько файл близко, 0…1. Пляма спрашивает сама на каждом кадре, вид из-за этого не пересобирается.
    func near(_ p: CGPoint) -> CGFloat { min(1, max(0, 1 - (hypot(p.x - windowFrame.midX, p.y - (windowFrame.maxY - 60)) - 40) / 220)) }

    /// Размер тела без боковых скосов.
    var bodySize: CGSize {
        if eating || ringing { return CGSize(width: 300, height: notch.height + 108) }
        if expanded, !knob { return CGSize(width: 420, height: notch.height + 108) }
        if knob { return CGSize(width: notch.width + 2 * Self.gauge, height: notch.height) }
        if toast?.show != nil { return CGSize(width: notch.width + 2 * Self.wing + 10, height: notch.height + 60) }
        if toast != nil { return CGSize(width: notch.width + 2 * side + 30, height: notch.height + 28) }
        var s = notch
        if winged { s.width += 2 * side } else { s.width -= 2 }
        if hovering { s.width += 14; s.height += 6 }
        return s
    }
    var flare: CGFloat { eating || ringing || (expanded && !knob) ? 10 : (winged || hovering || toast != nil ? 7 : 0) }
    var bottomRadius: CGFloat { eating || ringing || (expanded && !knob) ? 22 : knob ? 11 : (toast?.show != nil ? 20 : toast != nil ? 15 : 11) }

    /// Прямоугольник формы в координатах экрана.
    func hitRect(padding: CGFloat = 0) -> CGRect {
        let s = bodySize
        return CGRect(x: windowFrame.midX - s.width / 2, y: windowFrame.maxY - s.height, width: s.width, height: s.height + 4)
            .insetBy(dx: -padding, dy: -padding)
    }

    func show(_ t: Toast, for seconds: Double = 3) {
        let turn = t == .volume || t == .light
        guard !expanded || turn, !gaming || turn, !eating, !ringing else { return }
        toastWork?.cancel()
        toast = t
        let w = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    /// Крутят громкость или яркость: пляма выскакивает и сразу меняется под неё.
    func show(_ t: Toast, level l: Double, muted m: Bool = false) {
        if level != l { level = l }; if muted != m { muted = m }
        show(t, for: 1.7)
    }

    func munch(then done: @escaping () -> Void) {
        munchStart = Date(); grabbed = munchStart
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) { [weak self] in
            guard let self else { return }
            tab = .shelf
            expanded = true
            munchStart = nil
            dragActive = false
            done()
        }
    }
}
