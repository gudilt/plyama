import SwiftUI
import AppKit
import CoreText

/// Та же надпись, но после смены трека печатается по буквам, какой бы длины ни была.
/// Кадры нужны только на время печати, дальше ничего не перерисовывается.
struct TypedScrawl: View {
    let text: String, size: Double
    var weight: NSFont.Weight = .bold
    let since: Date
    var delay = 0.0
    var body: some View {
        let start = since.addingTimeInterval(delay), len = min(0.9, max(0.4, Double(text.count) / 26))
        // Кадр может прийти чуть раньше срока, поэтому в конце запас: иначе последняя буква не допечатается.
        TimelineView(.explicit((0...Int(len * 60) + 15).map { start.addingTimeInterval(Double($0) / 60) })) { _ in
            Scrawl(text: text, size: size, weight: weight, typed: min(1, max(0, Date().timeIntervalSince(start) / len)))
        }
    }
}

/// Надпись, накорябанная от руки: каждая буква повёрнута, сдвинута и помята по-своему.
/// Кривизна зависит от самой буквы и её места, поэтому надпись не дрожит.
struct Scrawl: View {
    let text: String, size: Double
    var weight: NSFont.Weight = .bold
    var typed = 1.0     // какая доля уже напечатана
    var tail = 0        // сколько последних букв оставить, если не влезло (расширение файла)

    var body: some View {
        let ink = Self.ink(text, size, weight), h = size * 1.32
        Canvas { ctx, box in
            let fits = ink.width <= box.width + 0.5, last = fits ? [] : Array(ink.glyphs.suffix(tail)), lastX = last.first?.left ?? 0
            let room = box.width - size * 0.95 - (last.isEmpty ? 0 : ink.width - lastX)
            var end = 0.0
            let seen = fits ? ink.glyphs.count : ink.glyphs.prefix { $0.right <= room }.count
            let typing = typed < 1, count = typing ? Int(Double(seen) * max(0, typed)) : seen
            func put(_ g: Glyph, _ ctx: GraphicsContext) {
                if let p = g.path { ctx.fill(p, with: .foreground) }
                else {      // смайлики мять нельзя, просто кладём криво
                    var c = ctx; c.translateBy(x: (g.left + g.right) / 2, y: h * 0.5); c.rotate(by: .radians(g.turn))
                    c.draw(Text(g.raw).font(.system(size: size * 0.9)), at: .zero)
                }
            }
            for g in ink.glyphs.prefix(count) { end = g.right; put(g, ctx) }
            if !last.isEmpty, !typing {
                var c = ctx; c.translateBy(x: end + size * 0.9 - lastX, y: 0)
                for g in last { put(g, c) }
            }
            if !fits || typing { for i in 0..<3 {     // не влезло или ещё печатается: три кривые точки
                let r = size * [0.075, 0.095, 0.07][i], x = end + size * (0.16 + 0.27 * Double(i)), y = size * [0.97, 0.93, 1.0][i]
                if x + r > box.width { break }
                ctx.fill(wonky(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), Double(i)), with: .foreground)
            } }
        }
        .frame(minWidth: 0, idealWidth: ink.width, maxWidth: ink.width).frame(height: h)
        .accessibilityElement().accessibilityLabel(text)
    }

    private struct Glyph { var path: Path?, left = 0.0, right = 0.0, turn = 0.0, raw = "" }
    private final class Ink { let glyphs: [Glyph], width: Double; init(_ g: [Glyph], _ w: Double) { glyphs = g; width = w } }
    private static let cache: NSCache<NSString, Ink> = { let c = NSCache<NSString, Ink>(); c.countLimit = 260; return c }()

    private static func ink(_ text: String, _ size: Double, _ weight: NSFont.Weight) -> Ink {
        let key = "\(size)|\(weight.rawValue)|\(text)" as NSString
        if let i = cache.object(forKey: key) { return i }
        let base = NSFont.systemFont(ofSize: size, weight: weight), font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .kern: size * 0.03])), all = text as NSString
        var out: [Glyph] = []
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let n = CTRunGetGlyphCount(run), f = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            var ids = [CGGlyph](repeating: 0, count: n), at = [CGPoint](repeating: .zero, count: n), adv = [CGSize](repeating: .zero, count: n), idx = [CFIndex](repeating: 0, count: n)
            CTRunGetGlyphs(run, CFRange(), &ids); CTRunGetPositions(run, CFRange(), &at); CTRunGetAdvances(run, CFRange(), &adv); CTRunGetStringIndices(run, CFRange(), &idx)
            for i in 0..<n {
                let raw = all.substring(with: all.rangeOfComposedCharacterSequence(at: idx[i])), left = at[i].x, right = left + adv[i].width
                let seed = Double(idx[i]) * 1.37 + Double(ids[i] % 53) * 0.61
                func dice(_ k: Double) -> Double { let v = sin(seed * 12.9898 + k * 78.233) * 43758.5453; return (v - v.rounded(.down)) * 2 - 1 }     // -1…1
                var g = Glyph(path: nil, left: left, right: right, turn: 0.13 * dice(1), raw: raw)
                if let p = CTFontCreatePathForGlyph(f, ids[i], nil), !p.isEmpty {
                    g.path = mangle(p, x: left, base: size * 1.02, size: size, turn: g.turn, lift: size * 0.055 * dice(2), tall: 1 + 0.12 * dice(3), wide: 1 + 0.07 * dice(4), seed: seed)
                } else if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { g.path = Path() }
                out.append(g)
            }
        }
        let ink = Ink(out, CTLineGetTypographicBounds(line, nil, nil, nil) + size * 0.12)
        cache.setObject(ink, forKey: key)
        return ink
    }

    private static func mangle(_ p: CGPath, x: Double, base: Double, size: Double, turn: Double, lift: Double, tall: Double, wide: Double, seed: Double) -> Path {
        let b = p.boundingBox, f = 3 / size, amp = size * 0.034
        func m(_ q: CGPoint) -> CGPoint {
            var u = (q.x - b.midX) * wide, v = -(q.y - b.midY) * tall
            let du = sin(v * f + seed) + 0.6 * sin(u * f * 1.3 + seed * 2), dv = sin(u * f * 1.2 + seed * 3) + 0.6 * sin(v * f * 0.9 + seed)
            u += amp * du; v += amp * dv
            return CGPoint(x: x + b.midX + u * cos(turn) - v * sin(turn), y: base - b.midY + lift + u * sin(turn) + v * cos(turn))
        }
        var o = Path()
        p.applyWithBlock { e in
            let q = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: o.move(to: m(q[0]))
            case .addLineToPoint: o.addLine(to: m(q[0]))
            case .addQuadCurveToPoint: o.addQuadCurve(to: m(q[1]), control: m(q[0]))
            case .addCurveToPoint: o.addCurve(to: m(q[2]), control1: m(q[0]), control2: m(q[1]))
            case .closeSubpath: o.closeSubpath()
            @unknown default: break
            }
        }
        return o
    }
}

/// Кнопки плеера: треугольники разного калибра, палки паузы вразнобой.
struct PlayerDoodle: View {
    enum Kind { case back, forward, pause, play }
    let kind: Kind

    var body: some View {
        Canvas { ctx, box in
            var c = ctx; c.translateBy(x: box.width / 2, y: box.height / 2)
            func shape(_ p: [(Double, Double)], _ seed: Double, _ how: Double = 0.8) {
                var a = Path(); a.move(to: CGPoint(x: p[0].0, y: p[0].1))
                for q in p.dropFirst() { a.addLine(to: CGPoint(x: q.0, y: q.1)) }
                a.closeSubpath()
                let s = wonky(a, seed, how)
                c.fill(s, with: .foreground); c.stroke(s, with: .foreground, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
            }
            switch kind {
            case .back:
                shape([(-0.5, -7.6), (-12, 0.8), (-1.2, 6.6)], 0.8, 0.4); shape([(11, -5.6), (1.8, -0.4), (10.4, 7.4)], 2.3, 0.4)
            case .forward:
                shape([(-11, -5.4), (-1.8, 1), (-10.2, 6.8)], 1.7, 0.4); shape([(0.8, -7.8), (12.2, -0.8), (1.8, 6.2)], 0.5, 0.4)
            case .pause:
                shape([(-7.6, -9.6), (-2.6, -10.4), (-1.6, 9.4), (-7, 10.2)], 1.1); shape([(3, -8), (7.4, -9.4), (8.6, 8), (3.4, 9)], 2.8)
            case .play:
                shape([(-6.4, -10.6), (10.6, 1), (-7.6, 9.6)], 2.0)
            }
        }
        .frame(width: 36, height: 32)
    }
}

/// Обложка с мятыми краями, будто вырезана тупыми ножницами.
struct TornRect: Shape {
    var corner: Double
    var seed = 1.9
    var animatableData: Double { get { corner } set { corner = newValue } }
    func path(in r: CGRect) -> Path {
        let how = 0.45 + min(1, r.width / 84) * 0.85, gap = min(r.width, r.height) * 0.045 + (r.width > r.height * 1.3 ? 1 : 0)
        return wonky(Path(roundedRect: r.insetBy(dx: gap, dy: gap), cornerRadius: corner), seed, how)
    }
}

/// Все значки приложения, нарисованные левой ногой. Рисуются в клетке 24×24 и тянутся под размер.
struct Doodle: View {
    enum Kind { case blob, note, tray, dots, yes, no, folder, trash, power, air, bolt, plug, inbox, cross, clock, plus, minus, bell, yell, sound, hush, sun, clip }
    let kind: Kind
    init(_ k: Kind) { kind = k }

    var body: some View {
        Canvas { ctx, box in
            var c = ctx; c.scaleBy(x: box.width / 24, y: box.height / 24)
            typealias P = (Double, Double)
            func at(_ p: P) -> CGPoint { CGPoint(x: p.0, y: p.1) }
            func poly(_ p: [P], _ seed: Double, hole: Bool = false) {
                var a = Path(); a.move(to: at(p[0])); for q in p.dropFirst() { a.addLine(to: at(q)) }; a.closeSubpath()
                let s = wonky(a, seed, 0.45), ink: GraphicsContext.Shading = hole ? .color(.black) : .foreground
                c.fill(s, with: ink); if !hole { c.stroke(s, with: ink, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round)) }
            }
            func oval(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ seed: Double, hole: Bool = false) {
                c.fill(wonky(Path(ellipseIn: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)), seed, 0.8), with: hole ? .color(.black) : .foreground)
            }
            func line(_ a: P, _ k1: P, _ k2: P, _ b: P, _ w: Double, hole: Bool = false) {
                var p = Path(); p.move(to: at(a)); p.addCurve(to: at(b), control1: at(k1), control2: at(k2))
                c.stroke(p, with: hole ? .color(.black) : .foreground, style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
            }
            switch kind {
            case .blob:
                // Тот самый, один в один: контур берём прямо у живой плямы
                func his(_ x: Double, _ y: Double) -> P { (12.2 + x * 0.365, 22 + y * 0.365) }
                var body = Path(); for (i, q) in Goo.rest.enumerated() { let p = at(his(q.x, q.y)); if i == 0 { body.move(to: p) } else { body.addLine(to: p) } }; body.closeSubpath()
                c.fill(body, with: .color(Color(white: 0.56)))
                for (x, y, w, h, s, px, py) in [(-10.5, -35.0, 19.0, 21.0, 0.7, 2.0, 1.5), (8, -39.5, 14, 17, 2.4, -0.5, -1.5)] {
                    let e = at(his(x, y)), k = 0.365
                    c.fill(wonky(Path(ellipseIn: CGRect(x: e.x - w * k / 2, y: e.y - h * k / 2, width: w * k, height: h * k)), s, 0.6), with: .color(.white))
                    c.fill(Path(ellipseIn: CGRect(x: e.x + px * k - 1.5, y: e.y + py * k - 1.5, width: 3, height: 3)), with: .color(Color(white: 0.09)))
                }
                var m = Path(); m.move(to: at(his(-10, -14))); m.addQuadCurve(to: at(his(9, -20)), control: at(his(1, -11)))
                c.stroke(m, with: .color(Color(white: 0.09)), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
            case .note:
                oval(7.6, 18.4, 8.4, 6.6, 0.6)
                line((11, 18), (12.4, 13), (9.2, 9), (10.4, 3.6), 2.7); line((10.4, 3.6), (13, 7), (18.6, 5), (18.4, 10.4), 2.7)
            case .tray:
                poly([(1.8, 11), (5.6, 3.6), (18.4, 4.6), (22.2, 12), (21, 20.6), (3, 21.2)], 2.2)
                poly([(4.6, 11.6), (8.6, 11.8), (10, 14.8), (14.4, 14.2), (15.6, 11.4), (19.4, 11.8), (16.8, 6.6), (7, 6)], 0.9, hole: true)
            case .dots:
                oval(4, 12.6, 5.2, 5, 0.4); oval(12, 11, 3.8, 3.8, 1.9); oval(20, 13, 5.8, 5.4, 3)
            case .yes:
                oval(12, 12, 21, 20, 2.7); line((6.8, 12.4), (8.6, 13.4), (9.6, 15), (10.6, 16.8), 2.6, hole: true); line((10.6, 16.8), (11.8, 13), (14.6, 9.4), (18, 6.8), 2.6, hole: true)
            case .no:
                c.stroke(wonky(Path(ellipseIn: CGRect(x: 2.6, y: 3, width: 19, height: 18)), 2.7), with: .foreground, lineWidth: 2.3)
            case .folder:
                poly([(2, 5.4), (9, 4), (11.6, 7.4), (21.6, 6.2), (22.4, 19), (3, 20.4)], 1.4)
                line((3.6, 11.2), (9, 9.4), (15, 11.6), (21, 9.8), 1.5, hole: true)
            case .trash:
                poly([(4.6, 9), (19.6, 8), (17.2, 22), (7, 21.4)], 0.8)
                line((2.6, 6.6), (9, 4.6), (15, 6.4), (21.6, 3.8), 2.4); line((9.4, 4), (10, 1.2), (14, 0.8), (14.6, 3.4), 1.9)
                line((9.4, 12), (10, 15), (9.2, 17), (10, 18.8), 1.5, hole: true); line((14.8, 11.4), (14, 14), (15, 16), (14, 18.6), 1.5, hole: true)
            case .power:
                var p = Path(); p.move(to: at((7.4, 5.4))); p.addCurve(to: at((12.4, 21.8)), control1: at((-1.4, 11)), control2: at((3, 22))); p.addCurve(to: at((17, 4.6)), control1: at((23, 21.4)), control2: at((24.4, 9)))
                c.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 2.6, lineCap: .round)); line((12.6, 1.8), (11.4, 5), (13, 8), (11.8, 11.8), 2.8)
            case .air:
                oval(12, 12.4, 5.6, 5.2, 0.7)
                line((7.4, 7.6), (4.6, 10), (5, 14.4), (7.6, 17), 2.1); line((16.8, 7), (19.6, 10), (19, 14), (16.4, 16.8), 2.1)
                line((3.8, 4), (-0.6, 9), (0, 16), (4.4, 20.6), 2.1); line((20.4, 4.6), (24.4, 9), (24, 15.4), (20, 19.6), 2.1)
            case .bolt:
                poly([(14.6, 1.4), (4.4, 13), (10.6, 13.8), (8.4, 22.8), (19.8, 9.4), (13.4, 9)], 1.2)
            case .plug:
                poly([(5, 9), (18.6, 7.8), (17.6, 14.4), (12.6, 17.2), (6.8, 15.2)], 2.5)
                line((8.4, 8), (8.8, 6), (7.6, 4), (8.2, 1.8), 2.4); line((14.8, 7.4), (14.2, 5), (15.4, 3.6), (14.8, 1.4), 2.4)
                line((12, 17), (12.4, 21), (8, 21), (6.4, 23), 2.2)
            case .inbox:
                line((2.6, 13), (2, 18), (2.6, 20), (4.4, 21.4), 2.4); line((4.4, 21.4), (10, 20.4), (15, 22.4), (20.4, 20.8), 2.4); line((20.4, 20.8), (21.8, 18), (21, 15), (21.8, 12.4), 2.4)
                line((12.4, 1.6), (11, 6), (13.2, 10), (12, 15), 2.6); line((6.8, 10.4), (9, 11.6), (10.6, 13.6), (12, 15.6), 2.6); line((12, 15.6), (13.4, 13), (15.4, 11.4), (17.6, 9.6), 2.6)
            case .clock:
                c.stroke(wonky(Path(ellipseIn: CGRect(x: 2.4, y: 3.6, width: 19, height: 18.4)), 2.7, 0.8), with: .foreground, lineWidth: 2.4)
                line((12, 13.4), (11.4, 11), (12.6, 9.6), (11.8, 7.4), 2.2); line((12, 13.4), (13.6, 13.8), (15, 15), (16.6, 15.2), 2.2); line((4.4, 3.6), (3.4, 3.4), (2.6, 4.4), (1.8, 5.6), 2.3); line((19.2, 3), (20.6, 3), (21.6, 4.2), (22.4, 5.2), 2.3)
            case .clip:
                poly([(3.6, 5.4), (19.4, 4), (20.8, 21.4), (4.6, 22.4)], 1.7); poly([(8, 2.4), (15.6, 1.6), (16.4, 6.4), (8.4, 7.4)], 0.9, hole: true); poly([(9.6, 2.8), (14.2, 2.2), (14.8, 4.8), (9.8, 5.4)], 0.9)
                line((7.6, 11.6), (10, 10.6), (13, 12), (16.8, 10.6), 1.7, hole: true); line((8, 16.4), (10, 15.6), (12, 17), (14.4, 16), 1.7, hole: true)
            case .plus: line((12.4, 3), (11, 9), (13, 15), (11.8, 21), 3.4); line((3, 12.8), (9, 11), (15, 13.4), (21, 11.6), 3.4)
            case .minus: line((3, 12.6), (9, 10.8), (15, 13.6), (21, 11.8), 3.6)
            case .bell:
                poly([(3.4, 18.4), (6, 14), (6.4, 7.4), (11.6, 3.4), (17, 6.6), (18, 13.4), (21, 17.4)], 1.7); oval(11.4, 21, 5, 3.6, 0.8); line((11.4, 1.4), (12, 2), (11.6, 3), (11.8, 4), 2.2)
            case .yell:
                oval(12, 12.6, 21, 19.6, 1.1); oval(12.4, 15.4, 9.4, 9, 2.2, hole: true); line((5.6, 7.4), (7, 8), (8, 8.4), (9.2, 9.4), 1.9, hole: true); line((18.4, 6.8), (17, 7.6), (16, 8.2), (15, 9.4), 1.9, hole: true)
            case .sound, .hush:
                poly([(2, 9), (6.4, 8.4), (12, 3.6), (12.8, 20.6), (6.8, 16), (2.4, 15.6)], 1.3)
                if kind == .sound { line((16, 8.4), (18, 10.6), (18, 13.6), (16.2, 16), 2.3); line((19.2, 5), (23, 9), (23, 15.4), (19.6, 19.4), 2.3) }
                else { line((16, 9), (18, 11), (20, 13), (22.4, 15.8), 2.4); line((22, 8.6), (20, 11), (18, 13), (16.2, 16.2), 2.4) }
            case .sun:
                oval(12, 12, 10, 9.4, 1.9)
                for (a, b) in [((12.0, 1.4), (11.6, 4.2)), ((19.8, 4), (17.6, 6.4)), ((22.8, 12.6), (19.6, 12)), ((19, 20.4), (17, 17.8)), ((11.4, 22.8), (12, 19.6)), ((4, 19.4), (6.6, 17.4)), ((1.2, 11.2), (4.4, 12)), ((5, 3.6), (6.8, 6.6))] as [(P, P)] { line(a, a, b, b, 2.2) }
            case .cross:
                oval(12, 12, 22, 21, 1.6); line((7.4, 7), (10, 10.6), (14, 13.4), (16.2, 17), 2.8, hole: true); line((17, 7.4), (13.4, 10), (11, 14), (7, 16.4), 2.8, hole: true)
            }
        }
        .accessibilityHidden(true)
    }
}
