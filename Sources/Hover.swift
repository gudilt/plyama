import SwiftUI
import AppKit
import Combine

/// Где курсор. В проверках его можно подменить.
#if DEBUG
var fakeCursor: NSPoint?
var bodyRuns = 0, frames: [(Double, Double, Double)] = []      // сколько раз пересобрали вид; время, близость файла, макушка
func cursor() -> NSPoint { fakeCursor ?? NSEvent.mouseLocation }
func logFrame(_ t: Double, _ near: Double, _ goo: Goo) { frames.append((t, near, goo.points.map { Double($0.y) }.min()!)) }
#else
func cursor() -> NSPoint { NSEvent.mouseLocation }
func logFrame(_ t: Double, _ near: Double, _ goo: Goo) {}
#endif

/// Наведение без задержки. События мыши приходят неактивному приложению с опозданием (~0,25 с),
/// поэтому, пока панель открыта, сами смотрим на курсор на каждом кадре экрана.
final class HoverTracker: NSObject {
    static let shared = HoverTracker()
    private let views = NSHashTable<HoverView>.weakObjects()
    private var link: CADisplayLink?
    private var activity: NSObjectProtocol?
    #if DEBUG
    var fake: NSPoint?      // координаты окна, для проверки без живой мышки
    #endif

    func add(_ v: HoverView) { views.add(v) }
    func remove(_ v: HoverView) { views.remove(v); v.hovering = false }

    func run(_ on: Bool, in host: NSView) {
        if on, link == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "панель открыта")
            let l = host.displayLink(target: self, selector: #selector(step))
            l.add(to: .main, forMode: .common)
            link = l
        } else if !on, let l = link {
            l.invalidate(); link = nil
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
            views.allObjects.forEach { $0.hovering = false }
        }
    }

    @objc private func step() {
        let mouse = NSEvent.mouseLocation
        for v in views.allObjects {
            guard let w = v.window else { continue }
            var p = w.convertPoint(fromScreen: mouse)
            #if DEBUG
            if let fake { p = fake }
            #endif
            v.hovering = v.convert(v.bounds, to: nil).contains(p)
        }
    }
}

/// Подложка кнопки. Светится сама, минуя SwiftUI, чтобы не терять ни кадра.
class HoverView: NSView {
    var onHover: ((Bool) -> Void)?
    var glow = true
    var torn: TornRect? { didSet { needsLayout = true } }     // мятая подложка вместо ровной
    private let edge = CAShapeLayer()
    var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            paint()
            onHover?(hovering)
        }
    }
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer?.cornerCurve = .continuous }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { HoverTracker.shared.add(self) } else { HoverTracker.shared.remove(self) }
    }
    override func layout() {
        super.layout()
        guard let torn, bounds.width > 4, bounds.height > 4 else { layer?.mask = nil; return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        edge.frame = bounds
        edge.path = torn.path(in: bounds).applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: bounds.height)).cgPath     // у слоя верх внизу
        layer?.mask = edge
        CATransaction.commit()
    }
    func paint() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.backgroundColor = hovering && glow ? NSColor(white: 1, alpha: 0.14).cgColor : nil
        CATransaction.commit()
    }
}

struct HoverFill: NSViewRepresentable {
    let shape: TornRect
    @Environment(\.isEnabled) private var enabled
    func makeNSView(context: Context) -> HoverView { HoverView() }
    func updateNSView(_ v: HoverView, context: Context) { v.torn = shape; v.glow = enabled; v.paint() }
}
