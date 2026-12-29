import SwiftUI
import AppKit

/// Рисует кривую пляму: пустой фон, а реквизит появляется только под действие.
struct GuyView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var guy: Guy
    var catching = false, small = false, show: Show?
    var loud: () -> Double = { 0 }      // для ора: насколько громко прямо сейчас
    @State private var goo = Goo()
    @AppStorage("eco") private var eco = false
    /// Как часто рисовать; nil = на полной частоте экрана. Мелкий торчит на экране часами, поэтому ему хватит и половины.
    private var pace: Double? {
        if show != nil { return 1.0 / 60 }
        if small { return eco ? 1.0 / 30 : 1.0 / 60 }
        if guy.asleep, !catching { return 1.0 / 30 }
        return eco ? 1.0 / 60 : nil
    }

    var body: some View {
        GeometryReader { geo in
            let f = geo.frame(in: .global)
            TimelineView(.animation(minimumInterval: pace)) { tl in
                Canvas { ctx, size in
                    // Мельче, чем окошко, чтобы было куда тянуться.
                    let z = small ? 0.4 : show == .scream || catching ? 1 : show != nil ? 0.86 : 0.8
                    var c = ctx; c.scaleBy(x: z, y: z)
                    var s = Scene(ctx: c, goo: goo, w: size.width / z, floor: (size.height - (small || (show != nil && show != .scream) ? 4 : 12)) / z); s.small = small
                    s.t = tl.date.timeIntervalSinceReferenceDate
                    s.at = tl.date.timeIntervalSince(guy.start)
                    s.act = guy.act; s.from = guy.from; s.to = guy.to; s.travel = guy.travel; s.seed = guy.seed; s.fate = guy.fate
                    s.idle = guy.idle; s.asleep = guy.asleep; s.wound = guy.cutAt.map { tl.date.timeIntervalSince($0) } ?? -1; s.sewn = guy.sewnAt.map { tl.date.timeIntervalSince($0) } ?? -1
                    s.beat = guy.playing ? Double(Beat.shared.level ?? Float(max(0, sin(s.t * 10)))) : 0
                    s.show = show; s.level = show == .scream ? loud() : model.level; s.muted = model.muted
                    s.heat = catching || show != nil ? 0 : Mac.shared.heat; s.tired = catching || show != nil ? 0 : Mac.shared.tired; s.panic = small && model.hurry
                    #if KENT
                    s.high = Guy.high(tl.date)
                    #endif
                    let m = cursor()
                    s.near = catching ? model.near(m) : 0
                    s.grab = catching ? model.grabbed.map { tl.date.timeIntervalSince($0) } : nil
                    s.mouse = CGPoint(x: (m.x - model.windowFrame.minX - f.minX) / z, y: (model.windowFrame.maxY - f.minY - m.y) / z)
                    s.draw(catching: catching)
                    if catching { logFrame(s.t, s.near, goo) }
                }
            }
        }
    }
}

private func ease(_ x: Double) -> Double { let v = min(1, max(0, x)); return v * v * (3 - 2 * v) }
private func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
/// Плавно вошёл за i секунд от start, плавно вышел к end.
private func span(_ x: Double, _ start: Double, _ end: Double, _ i: Double = 0.35) -> Double { min(ease((x - start) / i), ease((end - x) / i)) }
private func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

/// Делает из ровной фигуры каракулю: мнёт контур. Кривизна у каждой фигуры своя и постоянная, поэтому ничего не дрожит.
func wonky(_ p: Path, _ seed: Double = 1.3, _ how: Double = 1) -> Path {
    let b = p.boundingRect, k = min(b.width, b.height), amp = how * min(2.6, 0.12 * k + 0.35), f = 2.6 / max(9, max(b.width, b.height))
    var pts: [CGPoint] = [], first = CGPoint.zero, last = CGPoint.zero
    func walk(_ to: CGPoint) {
        let n = max(1, Int(hypot(to.x - last.x, to.y - last.y) / max(1.1, k * 0.13)))
        for i in 1...n { let u = Double(i) / Double(n); pts.append(pt(last.x + (to.x - last.x) * u, last.y + (to.y - last.y) * u)) }
        last = to
    }
    p.cgPath.flattened(threshold: 0.08).applyWithBlock { e in
        switch e.pointee.type {
        case .moveToPoint: first = e.pointee.points[0]; last = first
        case .addLineToPoint: walk(e.pointee.points[0])
        case .closeSubpath: walk(first)
        default: break
        }
    }
    guard pts.count > 3 else { return p }
    let z = pts.map { q -> CGPoint in
        let x = (q.x - b.midX) * f, y = (q.y - b.midY) * f
        return pt(q.x + amp * (sin(y * 2.1 + seed * 5) + 0.6 * sin(x * 1.7 + seed * 3)) * 0.7, q.y + amp * (sin(x * 2.3 + seed * 7) + 0.6 * sin(y * 1.9 + seed * 2)) * 0.7)
    }
    func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { pt((a.x + b.x) / 2, (a.y + b.y) / 2) }
    var o = Path(); o.move(to: mid(z[z.count - 1], z[0]))
    for i in z.indices { o.addQuadCurve(to: mid(z[i], z[(i + 1) % z.count]), control: z[i]) }
    o.closeSubpath(); return o
}

/// Выскочил показать что-то одно: громкость, яркость, конец таймера, жару, голод.
enum Show { case volume, light, scream, hot, low }

struct Scene {
    enum Mouth { case line(Double), open(Double, Double), grit }     // улыбка -1…1; ширина и высота; сжатые зубы

    let ctx: GraphicsContext, goo: Goo
    let w: Double, floor: Double
    var t = 0.0, at = 0.0, act: Act?, from = 0.5, to = 0.5, travel = 0.0, seed = 0, fate = 0
    var small = false, idle: [Int] = [], asleep = false, beat = 0.0, near = 0.0, wound = -1.0, sewn = -1.0, grab: Double?, mouse = CGPoint.zero
    var show: Show?, level = 0.0, muted = false, heat = 0.0, tired = 0.0, panic = false
    #if KENT
    var high = 0.0      // накурен, 0…1
    #endif

    // Поза
    private var x = 0.0, y = 0.0, sx = 1.0, sy = 1.0, rot = 0.0, bend = 0.0, lift = 0.0, left = 0.0, right = 0.0, seam = 0.0, ghost = 0.0, blank = 0.0, blink = 0.0
    private var lids = 0.0, look: CGPoint?, wide = 0.0, tilt = 0.0, mouth = Mouth.line(0.25)
    private var tint = 0.0
    private let r = 27.0

    init(ctx: GraphicsContext, goo: Goo, w: Double, floor: Double) { self.ctx = ctx; self.goo = goo; self.w = w; self.floor = floor }

    private let body = Color(white: 0.5), limb = Color(white: 0.42), ink = Color(white: 0.09)

    mutating func draw(catching: Bool) {
        goo.begin(t)
        play(catching)
        if heat > 0.05, !asleep { sweat(heat) }
        // Руки, которые больше не нужны, втягиваются обратно в тело.
        for i in goo.arms.indices where !goo.arms[i].used {
            goo.arms[i].ext = goo.stepped ? goo.arms[i].ext * exp(-goo.dt * 11) : 0
            if goo.arms[i].ext > 0.03 { drawArm(i) }
        }
    }

    private mutating func play(_ catching: Bool) {
        seam = sewn >= 0 ? 4 : 0
        at = max(0, at)      // кадр бывает чуть раньше начала действия, минус тут делился на ноль и ронял прогу
        if small { beat *= act == .dance ? 0.45 : 0 }      // на каждый удар не дёргается, только когда танцует
        let breath = sin(t * (asleep ? 1.3 : 2.3)) * (asleep ? 0.045 : 0.018)
        sy = 1 + breath - 0.13 * beat; sx = 1 - breath + 0.1 * beat
        x = w * (catching ? 0.5 : to); y = floor
        let b = t.truncatingRemainder(dividingBy: 4.3) / 0.34; if b < 1 { blink = pow(sin(b * .pi), 0.6) }

        if catching { eat(); return }
        if let show { x = w * 0.5; perform(show, breath); return }
        if !asleep {
            if heat > 0 { sy += 0.035 * heat * sin(t * 7.5); tint = 0.45 * heat }      // мак пашет: пыхтит и краснеет
            if tired > 0 { sy -= 0.16 * tired; sx += 0.13 * tired; lids = 0.5 * tired; mouth = .line(-0.7) }      // батарея сдыхает: и он тоже
            if panic { x += 1.6 * sin(t * 31); wide = 1; lift = 14; mouth = .open(9, 8); blob(); return }      // последние секунды таймера
        }
        if travel > 0, at < travel { walk(at / travel); return }
        at = (at - travel) * (act?.tempo ?? 1) * (small ? Guy.lazy : 1)
        if asleep { sleep(); return }

        switch act {
        case .smoke: smoke()
        case .fish: fish()
        case .roll: roll()
        case .beer: beer()
        case .barbell: barbell()
        case .melt: melt()
        case .swing: swing()
        case .phone: phone()
        case .knife: knife()
        case .lamp: lamp()
        case .spray: spray()
        case .sew: sew()
        case .specs: specs()
        case .dance: dance()
        case .finger: finger()
        case .rage: rage()
        #if KENT
        case .joint: joint()
        #endif
        case nil: loaf()
        }
    }

    // MARK: Тело

    private var pose: Goo.Pose { .init(x: x, y: y, sx: sx, sy: sy, rot: rot, bend: bend, lift: small ? lift * 0.4 : lift, left: left, right: right) }     // мелкому тянуться некуда, сверху край экрана
    /// Точка на теле с учётом растяжения: (0,0) пол под ним, (0,-54) макушка.
    private func on(_ px: Double, _ py: Double) -> CGPoint { goo.on(pt(px, py), pose) }
    /// Кривое тело катится по полу, а не проваливается в него.
    private mutating func ground() { y = floor; y += floor - Goo.lowest(pose) }

    private func blob() {
        #if KENT
        let calm = act == nil && show == nil && wide < 0.3 ? high : 0, lids = max(lids, 0.45 * calm)      // накуренный: веки тяжёлые, лыбится
        #endif
        goo.step(pose, floor: floor, width: w, time: t, mood: Double(seed % 40))
        goo.chase(&goo.seam, seam, 9); goo.chase(&goo.ghost, ghost, 9); goo.chase(&goo.blank, blank, 9); goo.chase(&goo.lids, lids, 13); goo.chase(&goo.wide, wide, 10); goo.chase(&goo.tint, tint, 7); goo.chase(&goo.tilt, tilt, 9)
        var m = Goo.Mouth()
        switch mouth {
        #if KENT
        case .line(let s) where calm > 0.05: m.smile = mix(s, 0.8, calm)
        #endif
        case .line(let s): m.smile = s
        case .open(let mw, let mh): m = .init(w: mw, h: mh, smile: 0, grit: 0)
        case .grit: m = .init(w: 15, h: 8, smile: 0, grit: 1)
        }
        goo.chase(&goo.mouth.w, m.w, 15); goo.chase(&goo.mouth.h, m.h, 15); goo.chase(&goo.mouth.smile, m.smile, 10); goo.chase(&goo.mouth.grit, m.grit, 12)

        let pts = goo.points, n = pts.count
        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { pt((a.x + b.x) / 2, (a.y + b.y) / 2) }
        var p = Path(); p.move(to: mid(pts[n - 1], pts[0]))
        for i in 0..<n { p.addQuadCurve(to: mid(pts[i], pts[(i + 1) % n]), control: pts[i]) }
        p.closeSubpath()
        var skin = ctx; skin.opacity = 1 - goo.ghost
        skin.fill(p, with: .color(shade(0.5)))
        cut()
        face()
    }
    /// Порез без крови: щель тянется вместе с телом. Зашитая стягивается, швы кривые, потом всё рассасывается.
    private func cut() {
        let k = ease(wound / 0.35) * (1 - goo.ghost), shown = 1 - ease((sewn - 90) / 15)
        guard k > 0.01, shown > 0.01 else { return }
        var ctx = ctx; ctx.opacity = shown
        let a = on(-24, -18), b = on(-12, -10), m = pt((a.x + b.x) / 2, (a.y + b.y) / 2), dx = b.x - a.x, dy = b.y - a.y, d = max(1, hypot(dx, dy))
        let e = pt(m.x + dx / 2 * k, m.y + dy / 2 * k), s = pt(m.x - dx / 2 * k, m.y - dy / 2 * k)
        func lens(_ wide: Double) -> Path {
            var p = Path(); p.move(to: s)
            p.addQuadCurve(to: e, control: pt(m.x - dy / d * wide, m.y + dx / d * wide)); p.addQuadCurve(to: s, control: pt(m.x + dy / d * wide, m.y - dx / d * wide)); return p
        }
        let gape = 4.5 * k * (1 - 0.19 * goo.seam)
        ctx.stroke(lens(gape), with: .color(shade(0.66)), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
        ctx.fill(lens(gape), with: .color(ink))
        for i in 0..<4 {
            let g = ease(goo.seam - Double(i)); guard g > 0.02 else { continue }
            let u = 0.12 + 0.25 * Double(i), c = pt(a.x + dx * u, a.y + dy * u), l = [4.6, 3.6, 5.2, 4][i] * g, lean = [0.35, -0.3, 0.1, -0.5][i]
            let nx = -dy / d + dx / d * lean, ny = dx / d + dy / d * lean
            var p = Path(); p.move(to: pt(c.x - nx * l, c.y - ny * l)); p.addLine(to: pt(c.x + nx * l, c.y + ny * l))
            ctx.stroke(p, with: .color(Self.thread), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
        }
    }
    private func shade(_ v: Double) -> Color { Color(red: v + 0.22 * goo.tint, green: v - 0.12 * goo.tint, blue: v - 0.12 * goo.tint) }

    /// Свой кусочек системы координат в точке тела: повёрнут и растянут вместе с этим местом.
    private func patch(_ px: Double, _ py: Double, _ most: Double) -> GraphicsContext {
        let o = on(px, py), a = on(px - 8, py), b = on(px + 8, py), u = on(px, py - 8), d = on(px, py + 8)
        var c = ctx
        c.translateBy(x: o.x, y: o.y); c.rotate(by: .radians(atan2(b.y - a.y, b.x - a.x) + goo.tilt))
        c.scaleBy(x: min(most, max(0.66, pow(hypot(b.x - a.x, b.y - a.y) / 16, 0.6))), y: min(most, max(0.6, pow(hypot(d.x - u.x, d.y - u.y) / 16, 0.6))))
        c.opacity = 1 - goo.blank
        return c
    }

    private func face() {
        guard goo.blank < 0.99 else { return }
        let o = on(-1, -37), g = look ?? mouse, gx = g.x - o.x, gy = g.y - o.y, gd = max(1, hypot(gx, gy)), reach = min(1, gd / 50)
        goo.chase(&goo.gaze, pt(gx / gd * reach, gy / gd * reach), 8)
        let wide = goo.wide, lids = max(goo.lids, blink), shut = ease((lids - 0.8) / 0.2)
        for (i, s) in [-1.0, 1.0].enumerated() {
            // Глаза разные, стоят криво и смотрят чуть вразнобой.
            let c = i == 0 ? patch(-10, -36, 1.7) : patch(6.5, -40.5, 1.7), big = 1 + 0.16 * max(0, wide)
            let ew = (i == 0 ? 8.4 : 5.6) * big, eh = (i == 0 ? 8.8 : 7.4) * big, eye = wonky(Path(ellipseIn: CGRect(x: -ew, y: -eh, width: ew * 2, height: eh * 2)), i == 0 ? 0.7 : 2.4, 0.75)
            let lid = shade(mix(0.42, 0.5, shut))
            if shut < 1 {
                var c = c; c.opacity *= 1 - shut
                c.fill(eye, with: .color(.white))
                var inn = c; inn.clip(to: eye)
                #if KENT
                if high > 0.01 {        // красные глаза с прожилками
                    inn.fill(eye, with: .color(Color(red: 0.96, green: 0.36, blue: 0.36).opacity(0.72 * high)))
                    var v = Path()
                    for (a, l) in [(0.3, 0.5), (1.1, 0.4), (2.2, 0.55), (3.3, 0.45), (4.1, 0.5), (5.3, 0.4)] {
                        let e = pt(cos(a) * ew * 1.1, sin(a) * eh * 1.1); v.move(to: e); v.addQuadCurve(to: pt(e.x * l, e.y * l), control: pt(e.x * 0.8 + 1.6 * sin(a * 7), e.y * 0.8 + 1.6 * cos(a * 5)))
                    }
                    inn.stroke(v, with: .color(Color(red: 0.72, green: 0.05, blue: 0.08).opacity(0.85 * high)), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
                }
                #endif
                let q = pt(goo.gaze.x * (i == 0 ? 4 : 2.2) + (i == 0 ? 0.5 : -0.7), goo.gaze.y * 4.6 + (i == 0 ? 0.6 : -0.6)), pr = i == 0 ? 2.7 : 3.1
                inn.fill(Path(ellipseIn: CGRect(x: q.x - pr, y: q.y - pr, width: pr * 2, height: pr * 2)), with: .color(ink))
                if wide < -0.02 {        // злится: веки домиком внутрь
                    var l = Path(); l.move(to: pt(-s * 10, -eh - 3)); l.addLine(to: pt(s * 10, -eh - 3))
                    l.addLine(to: pt(s * 10, -eh - wide)); l.addLine(to: pt(-s * 10, -eh + 11 * -wide)); l.closeSubpath()
                    inn.fill(l, with: .color(lid))
                }
                if lids > 0.01 {         // веки падают криво и не одинаково
                    let y0 = -eh - 2, y1 = y0 + (eh * 2 + 4) * min(1, lids / 0.9 * (i == 0 ? 1 : 0.86 + 0.14 * lids)), sl = 2.4 * s * (1 - lids)
                    var l = Path(); l.move(to: pt(-ew - 2, y0)); l.addLine(to: pt(ew + 2, y0)); l.addLine(to: pt(ew + 2, y1 + sl)); l.addLine(to: pt(-ew - 2, y1 - sl)); l.closeSubpath()
                    inn.fill(l, with: .color(lid))
                }
            }
            if shut > 0 {
                var l = Path(); l.move(to: pt(-5, i == 0 ? 0 : 2)); l.addQuadCurve(to: pt(5, 1), control: pt(i == 0 ? -1 : 2, 6))
                c.stroke(l, with: .color(ink.opacity(shut)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
        }
        // Рот один и тот же, просто плавно открывается, кривится или сжимает зубы.
        guard goo.ghost < 0.99 else { return }
        var c = patch(-1, -20, 1.6); c.opacity *= 1 - goo.ghost
        let m = goo.mouth, open = min(1, m.h / 6), half = max(1, m.w / 2 - 1.3 * open), h = max(0, m.h - 2.6) * 0.66, curl = 7 * m.smile * (1 - open), skew = 2.6 * (1 - open) + 0.8
        let l = pt(-half - 1, skew - curl * 0.25), rr = pt(half, -skew - curl * 0.25)
        var lips = Path(); lips.move(to: l)
        lips.addCurve(to: rr, control1: pt(l.x + half * 0.2, l.y + curl * 1.4 - h * 0.8), control2: pt(rr.x - half * 0.5, rr.y + curl * 0.6 - h * 1.15))
        lips.addCurve(to: l, control1: pt(rr.x - half * 0.1, rr.y + curl * 0.6 + h * 0.85), control2: pt(l.x + half * 0.5, l.y + curl * 1.4 + h * 1.2))
        c.fill(lips, with: .color(ink)); c.stroke(lips, with: .color(ink), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
        var inside = c; inside.clip(to: lips)
        let tongue = ease((m.h - 8) / 5) * (1 - m.grit)
        if tongue > 0 { inside.fill(Path(ellipseIn: CGRect(x: -m.w * 0.36, y: m.h * 0.14, width: m.w * 0.6, height: m.h * 0.5)), with: .color(Color(red: 0.8, green: 0.3, blue: 0.33).opacity(tongue))) }
        if m.grit > 0.02 {
            inside.fill(Path(CGRect(x: -10, y: -8, width: 20, height: 16)), with: .color(.white.opacity(m.grit)))
            for (x0, x1) in [(-4.4, -3.4), (-0.4, -1.2), (2.6, 4.2)] { var z = Path(); z.move(to: pt(x0, -8)); z.addLine(to: pt(x1, 8)); inside.stroke(z, with: .color(ink.opacity(m.grit)), lineWidth: 1.1) }
        }
    }

    /// Рука вытягивается из тела, а если её цель прыгнула, плавно переезжает.
    private func arm(_ side: Double, _ hand: CGPoint, bend: Double = 6) {
        let i = side < 0 ? 0 : goo.arms[1].used ? 2 : 1
        var a = goo.arms[i]
        if a.ext < 0.03 { a.off = .zero } else if hypot(hand.x - a.target.x, hand.y - a.target.y) > 14 { a.off = pt(a.target.x + a.off.x - hand.x, a.target.y + a.off.y - hand.y) }
        a.target = hand; a.used = true
        goo.chase(&a.off, .zero, 9); goo.chase(&a.ext, 1, 11); goo.chase(&a.bend, bend, 9)
        goo.arms[i] = a
        drawArm(i)
    }
    private func drawArm(_ i: Int) {
        let a = goo.arms[i], side = i == 0 ? -1.0 : 1.0, s = on(side * 22, -20)
        let hand = pt(mix(s.x, a.target.x + a.off.x, a.ext), mix(s.y, a.target.y + a.off.y, a.ext))
        var p = Path(); p.move(to: s)
        p.addQuadCurve(to: hand, control: pt((s.x + hand.x) / 2 + side * 2, (s.y + hand.y) / 2 + a.bend))
        var c = ctx; c.opacity = 1 - goo.ghost
        c.stroke(p, with: .color(limb), style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
        c.fill(wonky(Path(ellipseIn: CGRect(x: hand.x - 4 * a.ext, y: hand.y - 4 * a.ext, width: 8 * a.ext + 0.1, height: 8 * a.ext + 0.1))), with: .color(limb))
    }
    private func line(_ a: CGPoint, _ b: CGPoint, _ c: Color, _ w: Double) {
        // Прямых линий не бывает: каждая чуть загибается туда-сюда.
        let dx = b.x - a.x, dy = b.y - a.y, k = min(0.09, 5 / max(1, hypot(dx, dy)))
        var p = Path(); p.move(to: a); p.addCurve(to: b, control1: pt(a.x + dx * 0.3 - dy * k * 1.6, a.y + dy * 0.3 + dx * k * 1.6), control2: pt(a.x + dx * 0.72 + dy * k * 1.3, a.y + dy * 0.72 - dx * k * 1.3))
        ctx.stroke(p, with: .color(c), style: StrokeStyle(lineWidth: w, lineCap: .round))
    }
    private func dot(_ c: CGPoint, _ rad: Double, _ col: Color) { ctx.fill(Path(ellipseIn: CGRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2)), with: .color(col)) }

    // MARK: Походки, одна всратее другой

    private mutating func walk(_ p: Double) {
        let dir = to > from ? 1.0 : -1.0, way = w * (to - from)
        look = pt(w * to, floor - 20)
        func wave(_ f: Double) -> Double { pow(sin(f * .pi), 2) }      // плавный горб 0-1-0
        switch seed % 5 {
        case 0:     // вразвалку на кривых ножках
            let n = 6.0, i = min(n - 1, (p * n).rounded(.down)), f = p * n - i, leg = span(p, 0, 1, 0.07)
            func spot(_ k: Double) -> Double { w * from + way * min(1, max(0, k / n)) }
            x = mix(spot(i), spot(i + 1), ease(f)); rot = 0.3 * sin(p * n * .pi); bend = -dir * 9 * wave(f)
            y = floor - 13 * leg - 5 * wave(f); sy *= 1 + 0.12 * wave(f) - 0.04
            mouth = .open(8, 5 + 4 * wave(f))
            for s in [-1.0, 1.0] {
                let swing = (Int(i) % 2 == 0) == (s > 0), hip = on(s * 9, -5)
                let foot = pt((swing ? mix(spot(i - 1), spot(i + 1), ease(f)) : spot(i)) + s * 11, floor - (swing ? 10 * wave(f) : 0))
                let end = pt(mix(hip.x, foot.x, leg), mix(hip.y, foot.y, leg))
                var l = Path(); l.move(to: hip); l.addQuadCurve(to: end, control: pt((hip.x + end.x) / 2 + s * 11, (hip.y + end.y) / 2))
                ctx.stroke(l, with: .color(limb), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                line(end, pt(end.x + dir * 7 * leg, end.y), limb, 4.5)
            }
            blob()
        case 1:     // переваливается через башку, как пружинка: башка падает вперёд, жопа перелетает следом
            let n = max(1, (abs(way) / 95).rounded()), i = min(n - 1, (p * n).rounded(.down)), f = p * n - i, step = way / n
            let u = ease(f / 0.5), v = ease((f - 0.44) / 0.56)
            x = w * from + way * i / n + step * v; bend = step * (u - v) * 1.15
            lift = 52 * wave(min(1, f / 0.52)) - 24 * wave(min(1, max(0, (f - 0.34) / 0.5))); sy *= 1 - 0.12 * wave(f)
            wide = 0.8 * wave(f); mouth = f > 0.3 && f < 0.7 ? .open(11, 8) : .line(-0.4); lids = 0.2
            blob()
        case 2:     // приседает, прыгает и расшибается в блин
            let n = 3.0, i = min(n - 1, (p * n).rounded(.down)), f = p * n - i, air = min(1, max(0, (f - 0.24) / 0.42)), b = max(0, (f - 0.66) / 0.34)
            x = w * from + way * (i + air) / n
            let squat = f < 0.24 ? wave(f / 0.24) : 0, splat = ease(b / 0.12) * (1 - ease((b - 0.12) / 0.88)), up = sin(air * .pi)
            y = floor - 24 * up; lift = 12 * up; rot = dir * 0.3 * sin(air * 2 * .pi)
            sy *= 1 - 0.34 * squat + 0.3 * up - 0.52 * splat; sx *= 1 + 0.3 * squat - 0.14 * up + 0.6 * splat
            mouth = up > 0.1 ? .open(13, 14) : splat > 0.2 ? .grit : .line(0); wide = up; lids = 0.4 * splat
            blob()
            if up > 0.1 { arm(-1, on(-42, -44 + 7 * sin(t * 13)), bend: 0); arm(1, on(42, -40 - 7 * sin(t * 12)), bend: 0) }
        case 3:     // поскользнулся и едет на жопе
            let k = 1 - pow(1 - p, 2.2), leg = span(p, 0, 0.98, 0.09)
            x = w * from + way * k + 5 * sin(p * 20) * (1 - p) * leg
            rot = (-dir * 0.75 * (1 - ease((p - 0.75) / 0.25)) + 0.16 * sin(p * 22) * (1 - p)) * ease(p / 0.09); bend = -dir * 14 * (1 - p) * leg
            mouth = .open(12, 12); wide = 1
            for s in [-1.0, 1.0] {
                let a = on(s * 9, -5), b = pt(a.x + dir * 20 * leg, a.y - (15 + 5 * sin(t * 9 + s * 2)) * leg)
                line(a, b, limb, 4.5); line(b, pt(b.x + 2 * leg, b.y - 7 * leg), limb, 4.5)
            }
            ground(); blob()
        default:    // сопля: вытянулся вперёд, прилип, потом подтянул жопу
            let n = max(1, (abs(way) / 160).rounded()), i = min(n - 1, (p * n).rounded(.down)), f = p * n - i
            let step = abs(way) / n, front = ease(f / 0.42), mass = ease((f - 0.27) / 0.43), tail = ease((f - 0.5) / 0.5)
            x = w * from + way * (i + mass) / n
            let ahead = step * max(0, front - mass), behind = step * max(0, mass - tail), long = min(1, (ahead + behind) / 70)
            if dir > 0 { right = ahead; left = behind } else { left = ahead; right = behind }
            sx *= 1 + 0.12 * long; sy *= 1 - 0.3 * long; bend = dir * 14 * (front - mass)
            wide = 0.7 * long; mouth = long > 0.3 ? .grit : .line(0)
            blob()
        }
    }

    // MARK: Действия

    /// Концовки: докурил; потухла, выкинул; подавился дымом.
    private mutating func smoke() {
        let dead = fate == 1 && at > 4.7, choke = fate == 2 && at > 6.6, on1 = dead || choke ? 0.0 : 1.0
        let p = at.truncatingRemainder(dividingBy: 4.6), up = span(p, 0.3, 2.3) * on1, drag = span(p, 0.8, 2.0, 0.25) * on1
        let out = span(p, 2.5, 3.9, 0.3) * on1, cough = choke ? span(at, 6.6, 10.4, 0.2) : 0
        let toss = dead ? ease((at - 9.6) / 0.6) : 0, here = span(at, 0.3, Act.smoke.seconds, 0.3) * (toss >= 1 ? 0 : 1)
        sy += 0.07 * drag - 0.05 * out + 0.11 * cough * sin(at * 21); sx -= 0.08 * cough * sin(at * 21); tint = cough
        lids = max(lids, choke ? (cough > 0.3 ? 0 : 0.6) : dead ? 0.1 : 0.4 + 0.25 * drag); wide = cough > 0.3 ? 1 : dead && at > 7.4 && at < 10.5 ? -1 : 0
        mouth = cough > 0.3 ? .open(14, 8 + 6 * abs(sin(at * 21))) : out > 0.2 ? .open(6 + 2 * out, 7 * out) : .line(dead ? -0.8 : 0)
        let lip = on(5, -21), rest = on(35, dead && toss == 0 ? -24 : -14)
        look = dead ? pt(rest.x, rest.y - 14) : pt(x + 90, floor - 60 - 30 * out)
        blob()
        if here > 0 {
            let hand = pt(mix(rest.x, lip.x + 15, up), mix(rest.y, lip.y + 3, up))
            arm(1, hand)
            let a = pt(hand.x - 5 * up + 1 + 90 * toss, hand.y - 4 - 34 * sin(toss * 2.4)), b = pt(a.x + mix(5, 17, up) * here, a.y - mix(15, 1, up) * here)
            line(a, b, .white, 3.6); line(a, pt(mix(a.x, b.x, 0.3), mix(a.y, b.y, 0.3)), Color(red: 0.88, green: 0.6, blue: 0.3), 3.6)
            dot(b, 2 + 0.8 * drag, dead ? Color(white: 0.35) : Color(red: 1, green: 0.35 + 0.35 * drag, blue: 0.12))
            if !dead { for i in 0..<6 {
                let q = (at / 2.6 + Double(i) / 6).truncatingRemainder(dividingBy: 1)
                dot(pt(b.x + sin(q * 6 + t) * 4 * q, b.y - 4 - 34 * q), 1.2 + 2.6 * q, .white.opacity(0.3 * (1 - q)))
            } }
        }
        for i in 0..<16 {          // выдох, а если подавился, то облаками во все стороны
            let age = choke ? (at - 6.6 - Double(i) * 0.2) : p - 2.6 - Double(i) * 0.07
            guard !dead, age > 0, age < 1.9 else { continue }
            let q = age / 1.9, s = Double(i) * 2.4
            dot(choke ? pt(lip.x + 60 * cos(s) * q, lip.y - 8 - 40 * abs(sin(s)) * q) : pt(lip.x + 6 + 92 * q.squareRoot() + 8 * sin(s) * q, lip.y - 26 * q * q + 9 * cos(s) * q),
                2.5 + 10 * q, .white.opacity(0.28 * (1 - q)))
        }
    }

    private mutating func dragged(_ px: Double, _ g: Double) {
        let fly = ease((at - 6.3) / 0.45), back = ease((at - 8.8) / 0.55), wet = at > 6.75 && at < 8.8
        ctx.fill(wonky(Path(ellipseIn: CGRect(x: px - 38 * g, y: floor - 5 * g, width: 76 * g, height: 10 * g)), 1.1), with: .color(Color(red: 0.2, green: 0.55, blue: 0.9)))
        let q = back > 0 ? 1 - back : fly
        x = mix(w * to, px, q); y = floor - 26 * sin(q * .pi); rot = back > 0 ? 0.5 * sin(back * 9) : -1.3 * fly
        mouth = .open(13, 14); wide = 1; look = pt(px, floor)
        if back >= 1 { rot = 0; mouth = .line(-1); wide = -1; sx += 0.09 * sin(at * 30) * (1 - ease((at - 9.6) / 0.7)) }
        if wet {
            for i in 0..<5 { let b = (at * 1.1 + Double(i) / 5).truncatingRemainder(dividingBy: 1)
                ctx.stroke(wonky(Path(ellipseIn: CGRect(x: px - 14 + Double(i) * 7 - 3, y: floor - 5 - 16 * b, width: 6, height: 6))), with: .color(.white.opacity(0.7 * (1 - b))), lineWidth: 1.3) }
        } else { blob() }
        for (s0, e) in [(6.7, 1.0), (8.8, 1.0)] {      // брызги
            let b = (at - s0) / 0.6
            if b > 0, b < e { for i in 0..<9 { let a = Double(i) / 8 * .pi; dot(pt(px + cos(a) * 46 * b, floor - 4 - sin(a) * 50 * b + 46 * b * b), 3 * (1 - b) + 0.6, Color(red: 0.45, green: 0.75, blue: 1)) } }
        }
    }

    /// Концовки: рыба в рот; ботинок; пустой крючок; рыба утянула его в лужу.
    private mutating func fish() {
        let g = span(at, 0.2, 10.4, 0.5), px = max(46, x - w * (0.32 + 0.17 * dice(1))), boot = fate == 1, none = fate == 2
        if fate == 3, at > 6.3 { dragged(px, g); return }
        ctx.fill(wonky(Path(ellipseIn: CGRect(x: px - 38 * g, y: floor - 5 * g, width: 76 * g, height: 10 * g)), 1.8), with: .color(Color(red: 0.2, green: 0.55, blue: 0.9)))
        let bite = at > 5.6 && at < 6.3, pull = ease((at - 6.3) / 0.7), gone = ease((at - 8.7) / 0.6)
        lids = max(lids, at < 5.4 ? 0.3 + 0.35 * ease((at - 2) / 3) : 0)
        wide = at > 5.6 ? (at > 7.2 && boot ? -1 : none && at > 7.2 ? 0 : 1) : 0
        mouth = at > 8.7 && !boot && !none ? .open(14, 16 * (1 - ease((at - 9.2) / 0.3))) : .line(at > 7.2 ? (boot || none ? -1 : 1) : -0.1)
        if bite { sx += 0.05 * sin(at * 40) }
        if none, at > 7.6 { lids = max(lids, 0.55); sy -= 0.12 * span(at, 7.8, 9.4) }
        if !boot, !none, at > 9.3 { sx += 0.12 * abs(sin(at * 11)); mouth = .line(1) }
        let rod = span(at, 0.7, 9.4, 0.3), hand = on(-33, -26)
        let tip = pt(hand.x - 62 * rod, hand.y - 34 * rod + (bite ? 7 * abs(sin(at * 22)) : 0) - 8 * pull)
        let hook = pt(px + 2, mix(floor + (bite ? 1 : sin(t * 2.4) * 1.2), floor - 38, pull))
        look = pull > 0.2 ? hook : pt(px, floor)
        blob()
        guard rod > 0.02 else { return }
        line(hand, tip, Color(red: 0.62, green: 0.38, blue: 0.2), 3)
        arm(-1, hand, bend: 3)
        if at > 1, gone < 0.05 { line(tip, hook, .white.opacity(0.65), 1) }
        if at > 1, pull == 0 { dot(pt(hook.x, hook.y - 3), 2.6, Color(red: 0.95, green: 0.3, blue: 0.25)) }
        guard pull > 0, gone < 1, !none else { return }
        // Улов: ботинок летит нахуй, рыба летит в рот
        let m = on(-1, -20)
        let c = boot ? pt(hook.x - 110 * gone, hook.y + 6 - 50 * sin(gone * 2)) : pt(mix(hook.x, m.x, gone), mix(hook.y + 6, m.y, gone) - 24 * sin(gone * .pi))
        var i = ctx; i.translateBy(x: c.x, y: c.y); i.rotate(by: .radians(boot ? -4 * gone + 0.15 * sin(t * 5) : 0.25 * sin(t * 16) + 1.4 * (1 - gone)))
        if boot {
            let brown = Color(red: 0.5, green: 0.34, blue: 0.22)
            i.fill(wonky(Path(roundedRect: CGRect(x: -5, y: -9, width: 10, height: 16), cornerRadius: 2), 2.5), with: .color(brown))
            i.fill(wonky(Path(roundedRect: CGRect(x: -5, y: 2, width: 20, height: 8), cornerRadius: 4), 3.2), with: .color(brown))
        } else {
            let o = Color(red: 1, green: 0.6, blue: 0.25)
            i.fill(wonky(Path(ellipseIn: CGRect(x: -11, y: -5, width: 20, height: 10)), 3.9), with: .color(o))
            var tail = Path(); tail.move(to: pt(7, 0)); tail.addLine(to: pt(15, -6)); tail.addLine(to: pt(15, 6)); tail.closeSubpath()
            i.fill(wonky(tail, 0.6), with: .color(o)); i.fill(wonky(Path(ellipseIn: CGRect(x: -8, y: -3, width: 3, height: 3)), 1.3), with: .color(ink))
        }
    }

    /// Концовки: закружилась голова; впечатался в стену; на полпути заебался и лежит.
    private mutating func roll() {
        let home = x, way = home > w / 2 ? -1.0 : 1.0      // катится туда, где больше места
        switch fate {
        case 1:
            let go = ease(at / 1.1), wall = way > 0 ? w - 22 - home : 22 - home, stuck = span(at, 1.1, 3.4, 0.08), back = ease((at - 3.6) / 2.0)
            let run = wall * go * (1 - back), turns = way * max(1, (abs(wall) / r / 2 / .pi).rounded()) * 2 * .pi
            x += run; rot = turns * go * (1 - back); ground(); sx *= 1 - 0.52 * stuck; sy *= 1 + 0.2 * stuck
            if stuck > 0 { y -= 16 * (1 - ease((at - 1.8) / 1.2)); lids = 0.55; mouth = .grit } else { mouth = back > 0 ? .line(-1) : .open(9, 9); look = pt(x, y - 200) }
        case 2:
            let go = ease(at / 1.4), back = ease((at - 5.2) / 1.1), run = way * w * 0.17 * go * (1 - back)
            x += run; rot = way * .pi * go * (1 - back); ground()
            lids = at > 1.4 && back == 0 ? 0.62 : 0; mouth = at > 1.4 ? .line(0) : .open(9, 9); look = pt(x + 30 * sin(at), floor)
        default:
            let k = min(1, at / 4.8), run = way * sin(ease(k) * 2 * .pi) * min(w * 0.27, home - 34, w - 34 - home)
            x += run; rot = run / r; ground()
            if k < 1 { mouth = .open(9, 9); wide = 1; look = pt(x, y - 200) }
            else {
                let s = 1 - ease((at - 5.6) / 0.8), o = on(-1, -37)
                tilt = 0.25 * sin(t * 7) * s; x += 5 * sin(t * 7) * s
                mouth = .line(-0.6); look = pt(o.x + 60 * cos(t * 11), o.y + 60 * sin(t * 11))
            }
        }
        blob()
    }

    private func bottle(_ hand: CGPoint, _ angle: Double, _ size: Double) {
        var b = ctx; b.translateBy(x: hand.x, y: hand.y); b.rotate(by: .radians(angle)); b.scaleBy(x: size, y: size)
        let glass = Color(red: 0.2, green: 0.52, blue: 0.26)
        b.fill(wonky(Path(roundedRect: CGRect(x: -5.5, y: -11, width: 11, height: 23), cornerRadius: 3), 2.0, 0.6), with: .color(glass))
        b.fill(wonky(Path(roundedRect: CGRect(x: -2.2, y: -23, width: 4.4, height: 14), cornerRadius: 1.5), 2.7, 0.6), with: .color(glass))
    }
    private mutating func emptyBottle() {
        let drink = span(at, 1.0, 2.6, 0.35), shake = span(at, 3.0, 4.8, 0.3), toss = ease((at - 5.5) / 0.6), here = ease((at - 0.3) / 0.3)
        let rest = on(36, -18), lip = on(3, -20)
        let hand = pt(mix(rest.x, lip.x + 21, drink), mix(rest.y, lip.y - 5, drink) - 22 * shake + 4 * shake * sin(at * 24))
        look = at > 2.6 ? pt(hand.x + 130 * toss, hand.y) : look
        mouth = drink > 0.5 ? .open(6, 6) : .line(at > 2.6 ? -1 : 0.3); lids = drink > 0.5 ? 1 : lids; wide = at > 4.8 && at < 6.6 ? -1 : shake > 0 ? 1 : 0
        blob()
        if toss < 1 {
            bottle(pt(hand.x + 130 * toss, hand.y - 40 * sin(toss * 2.2)), mix(0, -1.95, drink) + 3.0 * shake + 9 * toss, here)
            if shake > 0.9, sin(at * 5) > 0.6 { dot(pt(hand.x + 2, hand.y + 26), 1.8, Color(red: 0.95, green: 0.8, blue: 0.4)) }
        }
        arm(1, toss < 1 ? hand : on(30, -12))
    }

    /// Концовки: рыгнул; бутылка пустая; нажрался и завалился на бок.
    private mutating func beer() {
        if fate == 1 { emptyBottle(); return }
        let here = span(at, 0.3, 5.2, 0.3), drink = span(at, 1.2, 4.2, 0.35), full = ease((at - 1.4) / 2.6) * (1 - ease((at - 5.1) / 0.5)), burp = fate == 2 ? 0 : span(at, 5.1, 6.3, 0.15)
        if fate == 2, at > 4.4 {
            let down = span(at, 4.6, 7.2, 0.3), sway = 0.2 * sin(at * 9) * (1 - down)
            rot = sway + 1.45 * down; ground(); lids = 0.6; tint = 0.35 * down
        }
        sx += 0.24 * full; left = 16 * full; sy += 0.03 * full
        if burp > 0 { sy += 0.08 * sin(at * 34) * burp; mouth = .open(16, 13 * burp); wide = 1 }
        else if drink > 0.5 { mouth = .open(6, 6); lids = 1 }
        else if at > (fate == 2 ? 4.4 : 6.2) { mouth = .line(1); lids = max(lids, 0.4) }
        blob()
        if here > 0 {
            let rest = on(34, -12), lip = on(3, -20)
            let hand = pt(mix(rest.x, lip.x + 21, drink), mix(rest.y, lip.y - 5, drink))
            bottle(hand, mix(0, -1.95, drink), here)
            arm(1, hand)
        }
        if burp > 0 { for i in 0..<5 {
            let q = (at - 5.1 - Double(i) * 0.09) / 1.0
            if q > 0, q < 1 { let o = on(10, -20); ctx.stroke(wonky(Path(ellipseIn: CGRect(x: o.x + 58 * q - 5, y: o.y - 24 * q + Double(i % 3 - 1) * 10 * q - 5, width: 4 + 6 * q, height: 4 + 6 * q))), with: .color(.white.opacity(0.7 * (1 - q))), lineWidth: 1.4) }
        } }
    }

    /// Концовки: поднял и гордый; расплющило; не оторвал от пола и забил хуй.
    private mutating func barbell() {
        let here = span(at, 0.2, 8.4, 0.35), rest = floor - 11
        var bar = rest, hold = false
        switch fate {
        case 2:
            let pull = span(at, 1.0, 5.0, 0.3), quit = span(at, 5.2, 8.0, 0.5)
            tint = pull * min(1, at / 4.5); wide = -pull; mouth = pull > 0.4 ? .grit : .line(-0.7)
            sy += 0.13 * pull - 0.3 * quit; sx += 0.2 * quit - 0.05 * pull; lids = max(lids, 0.6 * quit)
            x += pull * 1.8 * sin(at * 50); bar = rest - 1.5 * pull * abs(sin(at * 23)); hold = pull > 0.3
        default:
            let win = fate == 0, work = span(at, 1.0, 6.4, 0.3)
            let rep = work * max(0, sin((at - 1.0) / 5.4 * 3 * 2 * .pi - .pi / 2) * 0.5 + 0.5)
            let drop = ease((at - 6.4) / (win ? 0.6 : 0.22)), flat = win ? 0 : span(at, 6.5, 8.0, 0.18), proud = win ? span(at, 7.0, 8.4, 0.25) : 0
            tint = work * (0.3 + 0.7 * min(1, at / 6)); wide = proud > 0 ? proud : -work
            mouth = work > 0.4 ? .grit : flat > 0.3 ? .open(10, 6) : .line(proud > 0 ? 1 : 0.3)
            sy += 0.05 * rep - 0.12 * (1 - rep) * work - 0.45 * flat + 0.08 * proud; sx += 0.1 * (1 - rep) * work + 0.38 * flat
            x += work * 1.2 * sin(at * 52); if flat > 0.3 { lids = 0.55 }
            bar = at < 1.0 || drop >= 1 ? rest : min(mix(mix(rest, floor - 30, work), floor - 74, rep) + drop * 40, rest)
            hold = at > 0.8 && drop < 1
        }
        blob()
        guard here > 0 else { return }
        line(pt(x - 55 * here, bar - 5), pt(x + 50 * here, bar + 3), Color(white: 0.75), 3)
        for s in [-1.0, 1.0] { for (d, h) in [(41.0, 11.0), (47.0, 8.0)] {
            ctx.fill(wonky(Path(roundedRect: CGRect(x: x + s * d * here - 2.5, y: bar + s * 4 - h * (s < 0 ? 1.3 : 0.8), width: s < 0 ? 7 : 5, height: h * (s < 0 ? 2.6 : 1.6)), cornerRadius: 2), 3.4), with: .color(d > 45 ? Color(white: 0.3) : Color(red: 0.8, green: 0.25, blue: 0.22)))
        } }
        if hold { arm(-1, pt(x - 33, bar - 3), bend: -3); arm(1, pt(x + 28, bar + 2), bend: -5) }
    }

    /// Концовки: собрался обратно; уснул, пузырь лопнул, охуел; подпрыгнул.
    private mutating func melt() {
        let end = fate == 2 ? 6.4 : 7.3, m = min(ease((at - 0.3) / 2.4), ease((end - at) / (fate == 0 ? 1.4 : 0.2)))
        sy = mix(sy, 0.42, m); sx = mix(sx, 1.45, m); left = 44 * m; right = 20 * m
        lids = max(lids, 0.5 * m); mouth = .line(-0.15 * m); look = pt(x + 70 * sin(at * 0.9), y - 20)
        if fate == 1 {
            if at > 3, at < 6 { lids = 1 } else if at >= 6 { lids = 0; wide = 1; mouth = .open(9, 6) }
        }
        if fate == 2, at > end {
            let q = min(1, (at - end) / 0.6); y -= 24 * sin(q * .pi); wide = 1; sy *= 1.1; mouth = .open(12, 12)
        }
        blob()
        if fate == 1, at > 3, at < 6.25 {
            let o = on(6, -28), rad = at < 6 ? 2 + 7 * (sin(at * 2.6) * 0.5 + 0.5) + (at - 3) : 13
            if at < 6 { ctx.fill(wonky(Path(ellipseIn: CGRect(x: o.x, y: o.y - rad, width: rad * 2, height: rad * 2)), 4.1), with: .color(Color(red: 0.7, green: 0.87, blue: 1).opacity(0.45))) }
            else { for i in 0..<7 { let a = Double(i) * 0.9; dot(pt(o.x + 8 + cos(a) * 15, o.y + sin(a) * 15), 1.6, Color(red: 0.7, green: 0.87, blue: 1)) } }
        }
    }

    /// Концовки: покачался; канат лопнул; висит и нихуя не делает.
    private mutating func swing() {
        let snap = fate == 1 && at > 4.45
        if snap {
            let fall = ease((at - 4.45) / 0.25), flat = span(at, 4.7, 7.0, 0.15)
            y = floor - 12 * (1 - fall); sy *= 1 - 0.5 * flat; sx *= 1 + 0.55 * flat; lids = flat > 0 ? 0.5 : 0; mouth = flat > 0 ? .grit : .open(13, 13)
            let up = ease((at - 4.45) / 0.5), px = x, cord = Color(red: 0.8, green: 0.66, blue: 0.42)
            if up < 1 { line(pt(px + 33, -4), pt(px + 33 + 9 * sin(at * 20), mix(34, -8, up)), cord, 3) }
            blob()
            line(pt(x + 20, floor - 1), pt(x + 58, floor - 2), cord, 3); dot(pt(x + 58, floor - 2), 3.4, cord)
            return
        }
        let e = span(at, 0.1, fate == 1 ? 99 : 7.8, 0.6), a = (fate == 2 ? 0.05 : 0.62) * sin((at - 0.1) * 2.3) * e, len = floor - 48
        let px = x
        x = px - sin(a) * len * e; y = floor - 10 * e - (1 - cos(a)) * len; rot = a
        sy += 0.13 * e; sx -= 0.08 * e
        if fate == 2 { mouth = .line(-0.2); lids = max(lids, 0.6) } else { mouth = abs(a) > 0.35 ? .open(11, 10) : .line(1); wide = e }
        // Держится за канат двумя руками сбоку, канат проходит мимо и болтается ниже.
        let grip = on(33, -50), low = on(33, -34), tail = on(35, -2), cord = Color(red: 0.8, green: 0.66, blue: 0.42)
        blob()
        if e > 0.02 {
            line(pt(px + 33 * cos(a), -4), pt(grip.x, mix(-4, grip.y, e)), cord, 3)
            if e > 0.6 { line(grip, tail, cord, 3); dot(tail, 3.4, cord) }
            arm(1, grip, bend: 2); arm(1, low, bend: 4)
        }
    }

    /// Концовки: поржал; увидел пиздец; уронил и разбил.
    private mutating func phone() {
        let here = span(at, 0.25, fate == 2 ? 99 : 8.2, 0.35), lol = fate == 0 ? span(at, 5, 6.6, 0.2) : 0, wtf = fate == 1 ? span(at, 4.6, 7.4, 0.1) : 0
        let fall = fate == 2 ? min(1, max(0, (at - 4.4) / 0.35)) : 0, fade = 1 - ease((at - 8.0) / 0.4)
        let c0 = on(0, -8), c = pt(c0.x + 34 * fall, mix(c0.y + 30 * (1 - here), floor - 2, fall * fall))
        look = pt(c.x, c.y + 30); lids = wtf > 0 || fall > 0 ? 0 : max(lids, 0.4 * here); wide = max(lol, wtf, fall > 0 && at < 5.6 ? 1 : 0)
        mouth = lol > 0.3 ? .open(13, 10) : wtf > 0 ? .open(12, 15) : fall > 0 ? (at < 5.6 ? .open(10, 9) : .line(-1)) : .line(0)
        if lol > 0 { sy += 0.05 * sin(at * 30) * lol }
        if wtf > 0 { sy += 0.14 * wtf; sx -= 0.05 * wtf }
        if at > 6, fate == 2 { lids = 0.5; sy -= 0.1 * span(at, 6, 8.4) }
        blob()
        guard here > 0.05, fade > 0 else { return }
        var d = ctx; d.translateBy(x: c.x, y: c.y); d.rotate(by: .radians(1.52 * fall)); d.opacity = fade
        let shell = Path(roundedRect: CGRect(x: -9, y: -13, width: 18, height: 26), cornerRadius: 3.5)
        d.fill(wonky(shell, 0.8), with: .color(Color(white: 0.14)))
        d.stroke(wonky(shell), with: .color(fall >= 1 ? Color(white: 0.5) : Color(red: 0.45, green: 0.7, blue: 1)), lineWidth: 1.4)
        if fall >= 1, at < 5.6 { for i in 0..<5 { let a = -0.4 - Double(i) * 0.55, q = (at - 4.75) / 0.85; dot(pt(c.x + cos(a) * 26 * q, c.y - 6 + sin(a) * 20 * q + 14 * q * q), 1.7 * (1 - q) + 0.3, .white) } }
        guard fall == 0 else { return }
        arm(-1, pt(c.x - 11, c.y + 3), bend: 9)
        arm(1, pt(c.x + 11, c.y + 1 + 3 * max(0, sin(at * 5))), bend: 9)
    }

    /// Концовки: нарезал и сожрал кружок; порезался и сидит грустит; нож застрял в доске.
    private mutating func knife() {
        let here = span(at, 0.2, 10.4, 0.45), bx = x + 62, top = floor - 6, end = bx + 20
        let q = min(5, max(0, (at - 1.2) / 0.72)), i = min(4, q.rounded(.down)), f = q - i
        let up = at < 1.2 || q >= 5 ? 1 : 0.5 + 0.5 * cos(f * 2 * .pi), cuts = i + ease((f - 0.5) / 0.5), edge = end - 6 * cuts
        let after = ease((at - 5) / 0.4), hurt = fate == 1 && at > 5, stuck = fate == 2 && at > 4.8, tug = stuck ? span(at, 5.4, 8, 0.4) : 0
        look = pt(edge, top); lids = max(lids, 0.25); mouth = .line(at < 5 ? 0.1 : 0.9); bend = 6 * here * (1 - after)
        sy -= 0.05 * (1 - up) * here
        var grip = pt(edge - 21, top - 13 - 20 * up), turn = 0.2 - 0.3 * up, held = at > 0.5 && at < 9.8
        if hurt {
            let ouch = span(at, 4.95, 6, 0.15), sad = ease((at - 5.9) / 0.9) * (1 - ease((at - 10.2) / 0.7)), sigh = span(at, 7.6, 9.2, 0.7)
            grip = pt(mix(edge - 21, bx - 14, after), mix(top - 13, top - 13, after) - 16 * sin(after * .pi)); turn = 0.2 + after * 2 * .pi; held = false
            sy += 0.2 * ouch - 0.2 * sad + 0.12 * sigh; sx += 0.13 * sad - 0.1 * ouch - 0.05 * sigh; bend = 11 * sad - 12 * ouch; bend *= -1; tilt = -0.14 * sad; lift = 38 * ouch
            wide = ouch; lids = 0.5 * sad; mouth = ouch > 0.3 ? .open(10, 11) : sigh > 0.4 ? .open(6, 4) : .line(-1.1); look = on(-20, 10)
        } else if stuck {
            let give = ease((at - 8) / 0.5)
            turn = mix(0.2, 0.75, ease((at - 4.8) / 0.3)); grip = pt(edge - 21 - 1.5 * tug * sin(at * 9), top - 13 - 4 * tug * abs(sin(at * 4.5)))
            held = at < 8; bend = -34 * tug - 10 * tug * sin(at * 4.5); left = 18 * tug; lift = 12 * tug; tint = 0.7 * tug; wide = -max(tug, give)
            mouth = tug > 0.3 ? .grit : .line(-1); if give > 0 { sy -= 0.16 * give; sx += 0.12 * give; lids = 0.45 * give; look = pt(bx, top) }
        }
        let fly = fate == 0 ? ease((at - 5.9) / 0.8) : 0
        if fate == 0, at > 5.5 {
            let chew = span(at, 6.8, 9, 0.3)
            mouth = at < 6.75 ? .open(12, 13) : chew > 0.2 ? .open(9, 2 + 4 * abs(sin(at * 6))) : .line(1); sx += (0.1 + 0.05 * sin(at * 12)) * chew
        }
        blob()
        guard here > 0.02 else { return }
        // Доска, огурец и отрезанные кружки
        var d = ctx; d.opacity = here; d.translateBy(x: 0, y: 8 * (1 - here))
        let green = Color(red: 0.36, green: 0.62, blue: 0.3), pale = Color(red: 0.76, green: 0.88, blue: 0.6)
        d.fill(wonky(Path(roundedRect: CGRect(x: bx - 30, y: top, width: 62, height: 6), cornerRadius: 2.5), 1.5), with: .color(Color(red: 0.66, green: 0.46, blue: 0.28)))
        d.fill(wonky(Path(roundedRect: CGRect(x: bx - 22, y: top - 10, width: max(4, edge - bx + 22), height: 10), cornerRadius: 4.5), 2.2), with: .color(green))
        d.fill(wonky(Path(ellipseIn: CGRect(x: edge - 2.6, y: top - 9.6, width: 4, height: 9.2)), 2.9), with: .color(pale))
        for n in 0..<5 {
            let k = ease(cuts - Double(n)); guard k > 0 else { continue }
            if n == 0, fly > 0 {
                guard fly < 1 else { continue }
                let m = on(-1, -20), a = pt(mix(end + 7, m.x, fly), mix(top - 5, m.y, fly) - 46 * sin(fly * .pi)); d.fill(wonky(Path(ellipseIn: CGRect(x: a.x - 4.5, y: a.y - 4.5, width: 9, height: 9)), 3.6), with: .color(pale)); continue
            }
            let c = pt(end - 6 * Double(n) + 1.5 + 4.5 * k, top - 5 + 1.5 * k)
            d.fill(wonky(Path(ellipseIn: CGRect(x: c.x - 2.3 - k, y: c.y - 5, width: 4.6 + 2 * k, height: 9)), 4.3), with: .color(green))
            d.fill(wonky(Path(ellipseIn: CGRect(x: c.x - 1.4 - k, y: c.y - 4, width: 3 + 2 * k, height: 7)), 1.0), with: .color(pale))
        }
        var b = d; b.translateBy(x: grip.x, y: grip.y); b.rotate(by: .radians(turn))
        var blade = Path(); blade.move(to: pt(4, -3)); blade.addLine(to: pt(25, -3)); blade.addQuadCurve(to: pt(18, 5), control: pt(26, 3)); blade.addLine(to: pt(4, 5)); blade.closeSubpath()
        b.fill(wonky(blade, 1.7, 0.45), with: .color(Color(white: 0.84))); b.fill(wonky(Path(roundedRect: CGRect(x: -8, y: -3, width: 13, height: 5), cornerRadius: 2), 2.4), with: .color(Color(red: 0.42, green: 0.27, blue: 0.2)))
        if held { arm(1, pt(grip.x - 2, grip.y), bend: 8) }
        if hurt {       // одна скупая слеза
            let q = (at - 7) / 1.6, e = on(-3, -27)
            if q > 0, q < 1 { dot(pt(e.x - 2, mix(e.y, floor - 3, q * q)), 2.4 * ease(q / 0.2) * (1 - ease((q - 0.85) / 0.15)), Color(red: 0.6, green: 0.82, blue: 1)) }
        }
    }

    /// Лампочка висит криво и сбоку, приходится тянуться наискось. Концовки: включил; ёбнуло током; не достал и забил.
    private mutating func lamp() {
        let side = x < w * 0.24 ? 1.0 : x > w * 0.76 ? -1.0 : seed % 2 == 0 ? 1.0 : -1.0, here = span(at, 0.1, 8.2, 0.6), sway = 4 * sin(at * 1.3)
        let hang = x + side * 70, bulb = pt(hang - side * 13 + sway, mix(-18, 24, here)), gap = max(16, floor - 54 - bulb.y - 6)
        let reach = fate == 2 ? 0.62 * max(span(at, 1.2, 3.0, 0.8), span(at, 3.4, 5.4, 0.9)) : span(at, 1.2, fate == 0 ? 5.6 : 4.1, 1.3)
        let zap = fate == 1 ? span(at, 3.0, 4.1, 0.12) : 0, flat = fate == 1 ? span(at, 4.1, 7.4, 0.35) : 0, quit = fate == 2 ? ease((at - 5.4) / 0.9) : 0, on1 = fate == 0 && at > 3.1
        lift = gap * reach; bend = (bulb.x - x + 6) * reach + 5 * sin(at * 1.6) * reach
        sy += -0.45 * flat - 0.14 * quit; sx += -0.1 * reach + 0.2 * flat + 0.12 * quit + 0.14 * zap * sin(at * 24); left = 40 * flat; right = 24 * flat
        look = bulb; mouth = zap > 0.2 ? .open(13, 13) : flat > 0.2 ? .line(-0.6) : on1 ? .line(1) : quit > 0 ? .line(-1) : .line(-0.2)
        wide = max(zap, 0.4 * reach); lids = max(0.55 * flat, 0.5 * quit)
        blob()
        guard here > 0.02 else { return }
        var cord = Path(); cord.move(to: pt(hang, -4)); cord.addCurve(to: pt(bulb.x + 1, bulb.y - 7), control1: pt(hang + side * 9, bulb.y * 0.3), control2: pt(bulb.x + side * 11, bulb.y * 0.5))
        ctx.stroke(cord, with: .color(Color(white: 0.4)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        var b = ctx; b.translateBy(x: bulb.x, y: bulb.y); b.rotate(by: .radians(side * 0.45 + sway * 0.03))
        b.fill(wonky(Path(roundedRect: CGRect(x: -4, y: -11, width: 7, height: 7), cornerRadius: 1.5), 3.1), with: .color(Color(white: 0.5)))
        b.fill(wonky(Path(ellipseIn: CGRect(x: -6.5, y: -6.5, width: 13, height: 15)), 3.8), with: .color(on1 || (zap > 0 && sin(at * 40) > 0) ? Color(red: 0.98, green: 0.82, blue: 0.35) : fate == 1 && at > 4 ? Color(white: 0.28) : Color(white: 0.72)))
        if zap > 0.05 { for (k, q) in [(-1.0, -22.0), (1, -30), (-1, -48), (1, -12)].enumerated() {
            let o = on(q.0 * 30, q.1), s = q.0, j = 3 * sin(at * 22 + Double(k) * 2)
            var z = Path(); z.move(to: pt(o.x, o.y - 7)); z.addLine(to: pt(o.x + s * 6 + j, o.y - 2)); z.addLine(to: pt(o.x + s * 1, o.y + 2)); z.addLine(to: pt(o.x + s * 8 + j, o.y + 7))
            ctx.stroke(z, with: .color(Color(red: 1, green: 0.87, blue: 0.4).opacity(zap)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        } }
        if flat > 0 { for i in 0..<6 {
            let q = ((at - 4.1) / 2.2 + Double(i) / 6).truncatingRemainder(dividingBy: 1), o = on(4, -54)
            dot(pt(o.x + 7 * sin(q * 6 + Double(i)), o.y - 34 * q), 2 + 5 * q, .white.opacity(0.22 * (1 - q) * flat))
        } }
    }

    /// Невидимка из баллончика. Концовки: остались одни глаза и шляются; пропало лицо вместо тела; пшикнул себе в глаз.
    private mutating func spray() {
        let here = span(at, 0.2, 4.6, 0.35), aim = span(at, 0.9, 4.0, 0.5), puff = span(at, 1.5, 3.7, 0.2), home = x
        let gone = span(at, 2.0, 9.4, 1.5), roam = fate < 2 ? span(at, 4.4, 9.0, 1.6) : 0
        look = at < 4.2 ? on(30, -30) : nil; lids = 0.3; mouth = .line(-0.2); bend = -8 * aim
        switch fate {
        case 0:
            ghost = gone; lids = 0.1; look = at < 4.2 ? look : pt(home + 200 * sin(at * 1.4), floor - 40)
            x += 62 * sin((at - 4.4) * 1.05) * roam; lift = 20 * roam * (0.5 + 0.5 * sin(at * 1.8)); bend += 14 * roam * sin(at * 1.3); wide = 0.7 * roam
            if at > 9.2 { mouth = .line(1) }
        case 1:         // щупает всё вокруг, потому что нихуя не видит
            blank = gone; x += 26 * sin((at - 4.4) * 1.2) * roam; bend += 26 * roam * sin(at * 1.7); lift = 16 * roam * (0.5 + 0.5 * sin(at * 2.3)); right = 14 * roam; if at > 9.2 { mouth = .line(-1); wide = 0.8 }
        default:
            let ouch = span(at, 2.6, 8.4, 0.3)
            tint = 0.55 * ouch; lids = 0.92 * ouch; mouth = ouch > 0.3 ? .open(12, 9 + 3 * sin(at * 5)) : .line(-0.8); lift = 30 * span(at, 2.6, 3.8, 0.35)
            bend += 20 * ouch * sin(at * 3.1); sx += 0.08 * ouch * sin(at * 6.2)
        }
        blob()
        if fate == 1, roam > 0.15 { arm(-1, on(-48, -26 + 12 * sin(at * 2.4)), bend: 8); arm(1, on(47, -22 + 12 * sin(at * 2.9)), bend: -6) }
        if fate == 2, at > 3.6, at < 8.2 { arm(1, on(6, -38 + 2.5 * sin(at * 7)), bend: 12); arm(-1, on(-11, -35 + 2.5 * sin(at * 7 + 2)), bend: 12) }
        guard here > 0.02 else { return }
        let hand = pt(home + mix(38, 46, aim), floor - mix(14, 38, aim))
        var b = ctx; b.translateBy(x: hand.x, y: hand.y); b.rotate(by: .radians(-0.5 * aim + 0.2)); b.scaleBy(x: here, y: here)
        b.fill(wonky(Path(roundedRect: CGRect(x: -6, y: -9, width: 12, height: 21), cornerRadius: 3), 0.5), with: .color(Color(white: 0.82)))
        b.fill(wonky(Path(CGRect(x: -6, y: -14, width: 9, height: 6)), 1.2), with: .color(Color(red: 0.85, green: 0.35, blue: 0.3)))
        if fate < 2 || at < 3.6 { arm(1, pt(hand.x, hand.y + 3)) }
        if puff > 0 { for i in 0..<12 {
            let q = (at * 1.3 + Double(i) / 12).truncatingRemainder(dividingBy: 1), s = Double(i) * 2.4
            dot(pt(hand.x - 9 - 48 * q, hand.y - 12 + 26 * sin(s) * q), 1.6 + 6 * q, .white.opacity(0.3 * (1 - q) * puff))
        } }
    }

    /// Подтанцовывает под бас. Три стиля: качается с ручками; скачет; закрыл глаза и плывёт.
    private mutating func dance() {
        let e = span(at, 0.1, 9.4, 0.7), sway = sin(at * 3.1), hop = abs(sin(at * 4.4)), up = -20.0
        sy -= 0.14 * beat * e; sx += 0.1 * beat * e; lids = max(lids * (1 - e), 0.3); mouth = .line(0.9 * e)
        switch fate {
        case 0: bend = 24 * sway * e; tilt = 0.14 * sway * e; look = pt(x + 70 * sway, floor - 20)
        case 1: y -= 11 * hop * e; sy += (0.12 * hop - 0.1) * e; rot = 0.2 * sin(at * 2.2) * e; mouth = .open(6 + 5 * e, 4 + 5 * hop * e); lids = 0.1
        default: bend = 15 * sin(at * 1.55) * e; left = 16 * max(0, sway) * e; right = 16 * max(0, -sway) * e; lift = 26 * beat * e; lids = max(lids, e); mouth = .line(1)
        }
        blob()
        guard e > 0.2, fate < 2 else { return }
        for s in [-1.0, 1.0] {
            let wave = fate == 0 ? max(0, s * sway) : 0.6 + 0.4 * sin(at * 8.8 + s)
            arm(s, on(33 * s, -16 + up * wave - 6 * beat), bend: 8 - 14 * wave)
        }
    }
    /// Напяливает овальные чёрные очки. Концовки: красавчик, блестит стёклами; сползают с носа и падают; слишком сильные, глаза на пол-ебала.
    private mutating func specs() {
        let up = ease((at - 0.8) / 1.3), off = fate == 1 ? 0 : ease((at - 8) / 1.1), worn = up * (1 - off)
        let here = fate == 1 ? ease(at / 0.35) * (1 - ease((at - 9.2) / 0.4)) : span(at, 0.1, 9.6, 0.35)
        let blind = span(at, 0.1, 2.2, 0.4), wow = span(at, 2.2, 3.3, 0.2), cool = fate == 0 ? span(at, 3.3, 8, 0.7) : 0, big = fate == 2 ? span(at, 2.2, 8.3, 0.5) : 0
        let slip = 13 * ease((at - 3.4) / 1.1) * (1 - ease((at - 5) / 0.3)) + 17 * ease((at - 5.9) / 0.9), drop = fate == 1 ? max(0, (at - 6.8) / 0.32) : 0, sad = fate == 1 ? ease((at - 7) / 0.4) * (1 - ease((at - 9.3) / 0.5)) : 0
        lids = max(lids, 0.62 * blind, 0.42 * cool, 0.45 * sad); wide = max(wow, 2.8 * big); lift = 9 * wow + 7 * cool
        bend = -9 * cool + 7 * sin(at * 1.9) * big; tilt = 0.12 * sin(at * 1.6) * big - 0.1 * cool; sy -= 0.09 * sad
        mouth = blind > 0.4 ? .grit : big > 0.4 ? .open(11, 7) : wow > 0.3 ? .open(9, 8) : .line(cool > 0.2 ? 1 : sad > 0.2 ? -1 : fate == 1 && at > 3.6 ? -0.4 : 0.2)
        if big > 0.3 { look = pt(x + 60 * cos(at * 1.7), floor - 40 + 40 * sin(at * 2.3)) } else if drop > 0 { look = pt(x + 24, floor) } else if worn < 0.6 { look = pt(x + 34, floor - 18) }
        blob()
        guard here > 0.02 else { return }
        let a = on(-10, -36), b = on(6.5, -40.5), k = hypot(b.x - a.x, b.y - a.y) / 17.1, inHand = pt(x + 42, floor - 17)
        var c = pt((a.x + b.x) / 2 + 0.5, (a.y + b.y) / 2 + 1), turn = atan2(b.y - a.y, b.x - a.x) + goo.tilt, size = min(1.35, max(0.85, k)) * (1 + 0.26 * big)
        if fate == 1 { c.y += slip; c.x += 0.35 * slip; turn += 0.022 * slip }
        c = pt(mix(inHand.x, c.x, worn), mix(inHand.y, c.y, worn) - 12 * sin(worn * .pi)); turn = mix(0.5, turn, worn); size = mix(1, size, worn)
        if drop > 0 {       // бряк об пол и подпрыгнули
            let f = min(1, drop), hop = min(1, max(0, (drop - 1) / 1.1))
            c = pt(c.x + 14 * f + 7 * hop, mix(c.y, floor - 5, f * f) - 7 * sin(hop * .pi)); turn = mix(turn, -0.12, f) + 0.5 * sin(hop * .pi)
        }
        shades(c, turn, size, here, cool > 0 ? max(span(at, 4, 4.8, 0.35), span(at, 6.3, 7.1, 0.35)) : 0)
        func edge(_ s: Double) -> CGPoint { pt(c.x + cos(turn) * 23 * size * s, c.y + sin(turn) * 23 * size * s + 2) }
        if here > 0.3, at < 2.3 || (off > 0 && off < 1) || (at > 7.8 && at < 9.3 && fate != 1) { arm(1, edge(1), bend: 9); if worn > 0.45 { arm(-1, edge(-1), bend: 9) } }
        if fate == 1, at > 4.7, at < 5.6 { arm(1, edge(0.75), bend: 9) }      // поправил, а они опять
    }
    /// Узкие овальные очки в толстой чёрной оправе, на дужках серебряные блямбы.
    private func shades(_ c: CGPoint, _ turn: Double, _ size: Double, _ here: Double, _ glint: Double) {
        var d = ctx; d.opacity = here; d.translateBy(x: c.x, y: c.y); d.rotate(by: .radians(turn)); d.scaleBy(x: size, y: size)
        let black = Color(white: 0.03), rim = Color(white: 0.34), round = StrokeStyle(lineWidth: 2.8, lineCap: .round)
        var bits = Path(); bits.move(to: pt(-2.6, -1.2)); bits.addQuadCurve(to: pt(2.4, -2.2), control: pt(0.2, -5))
        bits.move(to: pt(-21, -1.6)); bits.addLine(to: pt(-24.5, -4.4)); bits.move(to: pt(20, -2.6)); bits.addLine(to: pt(23.6, -4.2))
        let glass = [wonky(Path(ellipseIn: CGRect(x: -21.8, y: -6.2, width: 19.6, height: 13.8)), 0.7, 0.55), wonky(Path(ellipseIn: CGRect(x: 2, y: -7.6, width: 18.6, height: 12.8)), 2.4, 0.55)]
        d.stroke(bits, with: .color(rim), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        for g in glass { d.stroke(g, with: .color(rim), lineWidth: 4) }
        for g in glass { d.fill(g, with: .color(Color(red: 0.75, green: 0.72, blue: 1).opacity(0.14))); d.stroke(g, with: .color(black), lineWidth: 2.8) }
        d.stroke(bits, with: .color(black), style: round)
        for q in [pt(-23, -3.2), pt(22, -3.6)] { d.fill(wonky(Path(ellipseIn: CGRect(x: q.x - 1.3, y: q.y - 1.9, width: 2.6, height: 3.8)), 1.9), with: .color(Color(white: 0.85))) }
        for (x0, y0) in [(-17.5, -1.6), (6, -3.2)] {
            var l = Path(); l.move(to: pt(x0, y0)); l.addQuadCurve(to: pt(x0 + 6.5, y0 - 2.4), control: pt(x0 + 2.2, y0 - 2.6))
            d.stroke(l, with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
        }
        guard glint > 0.02 else { return }
        var s = Path(); for i in 0..<4 { let a = Double(i) * .pi / 2 + 0.3, n = (i % 2 == 0 ? 11.0 : 7.5) * glint; s.move(to: pt(17, -7)); s.addLine(to: pt(17 + cos(a) * n, -7 + sin(a) * n)) }
        d.stroke(s, with: .color(.white), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
    }

    private static let thread = Color(red: 0.95, green: 0.9, blue: 0.72)
    /// Зашивает себе порез. Концовки: справился и гордый; ткнул иглой не туда; пришил к себе руку.
    private mutating func sew() {
        let here = span(at, 0.2, 9.6, 0.35), q = min(4, max(0, (at - 1.5) / 1.4)), i = min(3, q.rounded(.down)), f = q - i, busy = q > 0 && q < 4
        seam = q >= 4 ? 4 : i + ease((f - 0.4) / 0.25)
        let poke = busy ? span(f, 0, 0.55, 0.3) : 0, pull = busy ? span(f, 0.5, 1, 0.22) : 0
        let ouch = fate == 1 ? span(at, 4.6, 5.7, 0.14) : 0, stuck = fate == 2 ? span(at, 7.3, 9.1, 0.18) : 0, proud = fate != 2 ? span(at, 7.6, 9.8, 0.4) : 0
        left = 24 * pull + 52 * stuck * (0.7 + 0.3 * sin(at * 7)); bend = -7 * poke - 12 * stuck; lift = 34 * ouch + 10 * proud; sy -= 0.07 * poke
        lids = ouch > 0.3 || stuck > 0.3 ? 0 : 0.3; wide = max(ouch, stuck * 0.8, proud * 0.3)
        mouth = ouch > 0.3 ? .open(11, 12) : pull > 0.4 || stuck > 0.3 ? .grit : .line(proud > 0.2 ? 1 : at > 9.1 && fate == 2 ? -1 : -0.4)
        look = on(-20, 4)
        blob()
        guard here > 0.02 else { return }
        // Рука с иглой: ткнул, вытянул нитку, шкура потянулась следом
        let u = 0.12 + 0.25 * i, a = on(-24, -18), b = on(-12, -10), hole = pt(a.x + (b.x - a.x) * u, a.y + (b.y - a.y) * u)
        let rest = pt(x - 54, floor - 40 - 3 * sin(at * 2)), far = pt(x - 74, floor - 52)
        var tip = busy ? pt(mix(mix(rest.x, hole.x, poke), far.x, pull), mix(mix(rest.y, hole.y, poke), far.y, pull)) : rest
        if stuck > 0 { tip = pt(mix(rest.x, x - 88 - 6 * sin(at * 7), stuck), mix(rest.y, floor - 30, stuck)) }
        if at > 1.5, at < 7.4 || stuck > 0 {      // нитка от раны к игле, провисает, пока не натянул
            var p = Path(); p.move(to: hole); p.addQuadCurve(to: tip, control: pt((hole.x + tip.x) / 2, max(hole.y, tip.y) + 12 * (1 - max(pull, stuck))))
            ctx.stroke(p, with: .color(Self.thread), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        }
        let hand = pt(tip.x - 9, tip.y - 4)
        if here > 0.3 { arm(-1, hand, bend: 10) }
        line(pt(hand.x - 3, hand.y - 2), pt(hand.x - 3 + 15 * here, hand.y - 2 + 8 * here), Color(white: 0.9), 2)
    }

    #if KENT
    /// Крутит косяк, облизывает, поджигает и накуривается. Концовки: блаженство; закашлялся; взлетел.
    private mutating func joint() {
        let c = pt(x + 3, floor - 7), r = ease((at - 2.3) / 1.9), t = ease((at - 4.3) / 0.6), end = fate == 1 ? 10.6 : 14.0
        let on1 = at > 6.9 && at < end, p = (at - 6.9).truncatingRemainder(dividingBy: 3.6), drag = on1 ? span(p, 0.3, 1.6, 0.3) : 0, out = on1 ? span(p, 1.9, 3.4, 0.3) : 0
        let lick = span(at, 4.7, 5.5, 0.25), light = span(at, 5.4, 6.9, 0.3), up = at < 6.9 ? t : on1 ? 1 - span(p, 1.7, 3.6, 0.35) : 0
        let cough = fate == 1 ? span(at, 10.6, 13.6, 0.2) : 0, fly = fate == 2 ? span(at, 12.4, 17, 1.5) : 0, done = ease((at - end) / 0.5), bliss = ease((at - end - (fate == 1 ? 3 : 0)) / 0.8)
        let here = ease((at - 0.2) / 0.4) * (1 - done), jig = sin(at * 10) * sin(min(1, max(0, (at - 2.3) / 1.9)) * .pi)
        sy += 0.08 * drag - 0.05 * out + 0.11 * cough * sin(at * 21); sx += 0.05 * drag - 0.08 * cough * sin(at * 21); tint = 0.9 * cough
        y -= 15 * fly + 2.5 * fly * sin(at * 2.4); bend = 9 * sin(at * 1.2) * max(high, fly) * (1 - cough); tilt = 0.1 * sin(at * 0.9) * high
        lids = cough > 0.3 ? 0 : max(lids, 0.25 + 0.3 * high + 0.15 * drag); wide = cough > 0.3 ? 1 : 0
        mouth = cough > 0.3 ? .open(14, 8 + 6 * abs(sin(at * 21))) : lick > 0.3 ? .open(8, 6) : out > 0.2 ? .open(7 + 2 * out, 8 * out) : .line(bliss > 0.2 ? 1 : on1 ? 0.1 : -0.2)
        look = t < 0.5 ? pt(c.x + 6 * jig, floor + 14) : pt(x + 90, floor - 50 - 25 * out)
        blob()

        let lip = on(5, -21), rest = on(35, -14), long = 1 - 0.5 * ease((at - 7) / 7)
        if here > 0.02 {
            if t < 1 {       // бумажка, крошки, скручивает
                let h = mix(12, 4, r), k = 1 - t
                var sheet = ctx; sheet.opacity = here * k
                sheet.fill(wonky(Path(CGRect(x: c.x - 13, y: c.y - h / 2 + 0.6 * jig, width: 26, height: h)), 1.7, 0.7), with: .color(Color(white: 0.95)))
                for i in 0..<9 { let d = Double(i), fall = ease((at - 0.7 - 0.15 * d) / 0.5); guard fall > 0, r < 0.75 else { continue }
                    sheet.fill(wonky(Path(ellipseIn: CGRect(x: c.x - 10 + 2.3 * d - 1.5, y: mix(c.y - 26, c.y - 1.6 + 1.3 * sin(d * 2.4), fall) - 1.4, width: 3.2, height: 2.8)), d), with: .color(Color(red: 0.36, green: 0.6 + 0.08 * sin(d), blue: 0.28))) }
                if k > 0.3 { arm(-1, pt(c.x - 14, c.y + 2 * jig), bend: 9) }
            }
            // Сам косяк: узкий у губ, толстый на конце
            let hold = pt(mix(rest.x, lip.x + 15, up), mix(rest.y, lip.y + 3, up)), a1 = pt(hold.x - 5 * up + 1, hold.y - 4 + 2 * lick * sin(at * 14)), b1 = pt(a1.x + mix(6, 21, up) * long, a1.y - mix(17, 2, up) * long)
            let a = pt(mix(c.x - 13, a1.x, t), mix(c.y, a1.y, t)), b = pt(mix(c.x + 13, b1.x, t), mix(c.y, b1.y, t)), show = max(ease((r - 0.7) / 0.3), t)
            if show > 0 {
                let dx = b.x - a.x, dy = b.y - a.y, d = max(1, hypot(dx, dy)), nx = -dy / d, ny = dx / d
                var j = Path(); j.move(to: pt(a.x + nx * 1.2, a.y + ny * 1.2)); j.addLine(to: pt(b.x + nx * 2.7, b.y + ny * 2.7)); j.addLine(to: pt(b.x - nx * 2.7, b.y - ny * 2.7)); j.addLine(to: pt(a.x - nx * 1.2, a.y - ny * 1.2)); j.closeSubpath()
                var g = ctx; g.opacity = show * here
                g.fill(j, with: .color(Color(white: 0.95))); g.stroke(j, with: .color(Color(white: 0.95)), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                var f = Path(); f.move(to: a); f.addLine(to: pt(a.x + dx * 0.2, a.y + dy * 0.2)); g.stroke(f, with: .color(Color(red: 0.8, green: 0.66, blue: 0.42)), style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
                if at < 6.4 { var q = Path(); q.move(to: b); q.addLine(to: pt(b.x + dx / d * 4, b.y + dy / d * 4 - 1)); g.stroke(q, with: .color(Color(white: 0.95)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round)) }
                else { dot(b, (2.6 + 1.1 * drag) * here, Color(red: 1, green: 0.35 + 0.35 * drag, blue: 0.12))
                    for i in 0..<6 { let q = (at / 2.6 + Double(i) / 6).truncatingRemainder(dividingBy: 1); dot(pt(b.x + sin(q * 6 + t) * 4 * q, b.y - 4 - 34 * q), 1.2 + 2.8 * q, Self.haze.opacity(0.32 * (1 - q) * here)) } }
            }
            if light > 0.05 {        // зажигалка
                let l = pt(b.x + 1, b.y + mix(26, 13, light)); arm(1, pt(l.x, l.y + 5), bend: 8)
                ctx.fill(wonky(Path(CGRect(x: l.x - 3, y: l.y - 3, width: 6, height: 11)), 2.3, 0.6), with: .color(Color(red: 0.95, green: 0.45, blue: 0.2).opacity(light)))
                if light > 0.7 { let h = 8 + 1.6 * sin(at * 23); var q = Path(); q.move(to: pt(l.x, l.y - 3 - h)); q.addQuadCurve(to: pt(l.x, l.y - 3), control: pt(l.x + 5, l.y - 5)); q.addQuadCurve(to: pt(l.x, l.y - 3 - h), control: pt(l.x - 5, l.y - 5)); ctx.fill(q, with: .color(Color(red: 1, green: 0.8, blue: 0.3))) }
            } else { arm(1, t < 1 ? pt(mix(c.x + 14, hold.x, t), mix(c.y - 2 * jig, hold.y, t)) : hold, bend: 8) }
        }
        for i in 0..<20 {        // выдыхает густо
            let age = cough > 0 || (fate == 1 && at > 10.6) ? at - 10.6 - Double(i) * 0.16 : p - 2 - Double(i) * 0.06, s = Double(i) * 2.4
            guard at > 6.9, age > 0, age < 2.2, on1 || fate == 1 else { continue }
            let q = age / 2.2
            dot(on1 ? pt(lip.x + 6 + 96 * q.squareRoot() + 9 * sin(s) * q, lip.y - 30 * q * q + 11 * cos(s) * q) : pt(lip.x + 62 * cos(s) * q, lip.y - 8 - 44 * abs(sin(s)) * q), 3 + 12 * q, Self.haze.opacity(0.3 * (1 - q)))
        }
    }
    private static let haze = Color(red: 0.86, green: 0.96, blue: 0.86)
    #endif

    /// Случайное число 0…1, своё для каждого захода и не меняется по ходу.
    private func dice(_ k: Double) -> Double { let v = sin(Double(seed % 997) * 12.9898 + k * 78.233) * 43758.5453; return v - v.rounded(.down) }

    /// Ничего не делает. Сидит обмякший и время от времени мается какой-нибудь хуйнёй, каждый раз другой.
    private mutating func loaf() {
        let slump = ease(at / 1.5), slot = 5.4, n = max(0, ((at - 1.4) / slot).rounded(.down)), u = at - 1.4 - n * slot - 1.1 * dice(n + 3)
        sy -= 0.13 * slump; sx += 0.11 * slump; lids = max(lids, 0.5 * slump); mouth = .line(-0.15)
        look = pt(x + 60 * sin(at * 0.35 + Double(seed % 7)), floor - 10); bend = 5 * sin(at * 0.55 + Double(seed % 5)) * slump
        guard !idle.isEmpty, u > 0, u < 4.3 else { blob(); return }
        let s = dice(n + 11) < 0.5 ? -1.0 : 1.0, e = span(u, 0, 4.2, 0.7), what = idle[Int(n) % idle.count]
        if what < 0 { blob(); return }
        switch what {
        case 0:         // чешет жопу
            let k = span(u, 0.2, 3.4); tilt = -0.12 * k * s; bend -= 8 * s * k; blob()
            if k > 0.1 { arm(s, on(27 * s, -8 + 3.5 * sin(at * 11)), bend: 14) }
        case 1:         // зевает и вытягивается
            let k = span(u, 0, 3.4, 1); mouth = .open(8 + 9 * k, 3 + 17 * k); lids = max(lids, 0.5 + 0.5 * k); sy += 0.12 * k; lift = 54 * k; bend += 13 * sin(at * 1.7) * k; blob()
        case 2:         // растекается лужей
            let k = span(u, 0, 4.2, 1.1); sx += 0.1 * k; sy -= 0.26 * k; left = (s < 0 ? 52 : 20) * k; right = (s > 0 ? 52 : 20) * k; blob()
        case 3:         // клюёт носом, валится вбок и вздрагивает
            let d = ease(u / 2.8) * (1 - ease((u - 2.8) / 0.3)), wake = span(u, 2.85, 4.2, 0.2)
            bend += 44 * s * d; sy -= 0.12 * d; lids = max(0.5 + 0.5 * d - wake, 0); wide = wake; lift = 16 * wake; blob()
        case 4:         // вытягивает башку, как перископ, и крутит по сторонам
            lift = 40 * e; bend += 30 * sin(u * 1.7) * e * s; lids = 0.5 - 0.4 * e; look = pt(x + 260 * sin(u * 1.7) * s, floor - 60); blob()
        case 5:         // набирает воздуха и чихает
            let inh = ease(u / 1.7) * (1 - ease((u - 1.7) / 0.14)), boom = span(u, 1.72, 2.6, 0.14)
            lift = 38 * inh; bend += -16 * s * inh + 30 * s * boom; sy -= 0.3 * boom; sx += 0.3 * boom; lids = max(0.5, 0.75 * inh, boom); mouth = .open(8 + 5 * boom, 3 + 7 * inh + 7 * boom); blob()
            for i in 0..<12 { let q = (u - 1.8 - Double(i % 3) * 0.04) / 0.9, m = on(-1, -20)
                if q > 0, q < 1 { dot(pt(m.x + s * (14 + (40 + 5 * Double(i)) * ease(q)), m.y + (Double(i) - 6) * 4 * q + 22 * q * q), 2.6 * (1 - q) + 0.5, Color(red: 0.7, green: 0.87, blue: 1).opacity(0.8 * (1 - q))) } }
        case 6:         // дует жвачку, пока не ёбнет
            let grow = ease(u / 2.7), pop = u > 2.75, shock = span(u, 2.75, 4.1, 0.12)
            mouth = pop ? .open(7, 6) : .open(5, 4); wide = shock; lids = pop ? 0.5 - 0.5 * shock : 0.4; sx -= 0.07 * shock; blob()
            let m = on(3, -18), pink = Color(red: 0.95, green: 0.5, blue: 0.65), k = 15 * grow
            if !pop, k > 0.5 { ctx.fill(wonky(Path(ellipseIn: CGRect(x: m.x - k * 0.9, y: m.y - k, width: k * 1.9, height: k * 2)), 2.2), with: .color(pink)) }
            if pop { for i in 0..<8 { let q = (u - 2.75) / 0.6, a = Double(i) * 0.8; if q < 1 { dot(pt(m.x + cos(a) * (13 + 18 * q), m.y + sin(a) * (13 + 14 * q) + 12 * q * q), 2.6 * (1 - q) + 0.3, pink) } } }
        case 7:         // приподнял жопу и пёрнул
            let up = span(u, 0.3, 2.6, 0.5), puff = u - 1.2
            bend += -22 * s * up; tilt = -0.14 * s * up; lift = 9 * up; lids = 0.55; mouth = .line(u > 1.2 ? 1 : -0.4); sx += 0.03 * sin(u * 22) * span(u, 1.2, 2.2, 0.2)
            for i in 0..<6 { let q = (puff - Double(i) * 0.16) / 1.7
                if q > 0, q < 1 { dot(pt(x + s * (26 + 46 * q), floor - 6 - 20 * q + 6 * sin(Double(i) * 2.1) * q), 2.5 + 7 * q, Color(red: 0.7, green: 0.78, blue: 0.5).opacity(0.32 * (1 - q))) } }
            blob()
        case 8:         // ковыряется в носу и разглядывает, чё достал
            let dig = span(u, 0.2, 2.4, 0.35), peek = span(u, 2.5, 4, 0.35), nose = on(-1, -29), away = on(30 * s, -30)
            look = peek > 0.1 ? away : nose; lids = 0.45 - 0.3 * peek; mouth = .line(peek > 0.2 ? 0.9 : -0.3); tilt = 0.08 * s * peek; blob()
            if dig > 0.05 || peek > 0.05 { arm(s, pt(mix(nose.x + 1.5 * sin(u * 9), away.x, ease((u - 2.3) / 0.4)), mix(nose.y + 1.5 * cos(u * 9), away.y, ease((u - 2.3) / 0.4))), bend: 14) }
        case 9:         // завалился на бок и лежит
            rot = 1.4 * s * span(u, 0, 4.2, 0.9); ground(); lids = 0.7; mouth = .line(-0.5); blob()
        case 10:        // икает
            let h = [0.4, 1.6, 2.6].map { span(u, $0, $0 + 0.42, 0.16) }.max()!
            y -= 9 * h; lift = 14 * h; wide = h; lids = 0.5 - 0.4 * h; mouth = h > 0.3 ? .open(7, 7) : .line(-0.4); blob()
        case 11:        // лениво тянется куском тела вбок и всасывает обратно
            let k = span(u, 0.1, 3.6, 1.3); if s > 0 { right = 84 * k } else { left = 84 * k }
            sy -= 0.08 * k; look = pt(x + 110 * s, floor); mouth = k > 0.4 ? .grit : .line(0); blob()
        default:        // тупо пялится на курсор и тянется к нему
            look = mouse; lids = 0.5 - 0.5 * e; wide = 0.6 * e; lift = 16 * e; bend += min(30, max(-30, (mouse.x - x) * 0.16)) * e; mouth = .line(0); blob()
        }
    }

    private mutating func finger() {
        let u = span(at, 0.08, 1.5, 0.16)
        wide = -1; mouth = .line(-0.3); look = mouse; lids = 0.2; lift = 14 * u; bend = -10 * u
        blob()
        bird(u)
    }
    private func bird(_ u: Double) {
        let rest = on(28, -14), hand = pt(mix(rest.x, x + 45, u), mix(rest.y, floor - 40, u))
        arm(1, hand, bend: 10)
        line(pt(hand.x, hand.y), pt(hand.x, hand.y - 16 * u), limb, 4.4)
        for d in [-3.6, 3.6] { dot(pt(hand.x + d, hand.y - 3), 2.6, limb) }
    }

    /// Разбудили ночью. Концовки: проорался и послал; приоткрыл один глаз, глянул как на говно и дальше спать.
    private mutating func rage() {
        if fate == 1 {
            let k = span(at, 0.2, 3, 0.5); sy *= 0.82; sx *= 1.14; lids = 1 - 0.45 * k; wide = -0.8 * k; look = mouse; mouth = .line(-1 * k)
            blob(); return
        }
        let shock = span(at, 0, 0.7, 0.12), mad = span(at, 0.6, 2.4, 0.18), up = span(at, 2.35, 3.6, 0.16)
        x += 2.4 * sin(t * 43) * mad; tint = mad; look = mouse; lift = 22 * shock + 16 * mad + 12 * up; sy += 0.12 * mad
        wide = shock > mad ? shock : -1; mouth = mad > 0.3 ? .open(19 + 3 * sin(t * 24), 15 + 5 * sin(t * 19)) : shock > 0.3 ? .open(8, 8) : .grit
        blob()
        if mad > 0.1 { for s in [-1.0, 1.0] { arm(s, on(43 * s, -46 + 8 * sin(t * 21 + s)), bend: 2) }; spit(mad) }
        if up > 0.05 { bird(up) }
    }

    // MARK: Выскочил показать

    private static let water = Color(red: 0.7, green: 0.87, blue: 1)
    private mutating func perform(_ s: Show, _ breath: Double) {
        look = pt(x + 46 * sin(t * 0.7), floor - 12)
        switch s {
        case .volume:       // громче: раздувается, на максимуме щас лопнет; тише: сдувается в лужу
            let k = muted ? 0.82 : 0.52 + 0.62 * level, puff = muted ? 0 : ease((level - 0.78) / 0.22), flat = muted ? 0.3 : level < 0.015 ? 1.0 : 0
            sy = k * (1 + breath - 0.42 * flat); sx = k * (1 + 0.2 * puff - breath + 0.5 * flat)
            x += 1.1 * sin(t * 41) * puff; lids = flat > 0 ? 0.6 : 0.4 * (1 - level); wide = flat > 0 ? 0 : puff
            mouth = flat > 0 ? .line(-0.6) : puff > 0.5 ? .open(6, 6) : .line(-0.4 + 1.5 * level); tint = 0.35 * puff
            blob()
            if muted {      // звук вырублен: рот зашит
                for i in 0..<4 { let u = -9 + 5.4 * Double(i), lean = [1.2, -0.9, 0.5, -1.4][i], a = on(-1 + u - lean, -24.5 - 0.2 * u), b = on(-1 + u + lean, -14.5 - 0.2 * u); line(a, b, Self.thread, 1.8) }
            }
        case .light:        // темно: одни глаза; ярко: щурится, потом напяливает очки
            let cool = ease((level - 0.72) / 0.12), dark = 1 - ease(level / 0.22)
            ghost = 0.9 * dark; wide = 0.8 * dark; lids = level > 0.35 ? min(0.72, (level - 0.35) * 1.7) : 0; sy = 0.98 + breath; bend = -7 * cool; lift = 6 * cool
            mouth = cool > 0.5 ? .line(1) : level > 0.5 ? .grit : .line(-0.1)
            blob()
            if cool > 0.02 {
                let a = on(-10, -36), b = on(6.5, -40.5), k = hypot(b.x - a.x, b.y - a.y) / 17.1
                shades(pt((a.x + b.x) / 2 + 0.5, (a.y + b.y) / 2 + 1 - 26 * (1 - cool)), atan2(b.y - a.y, b.x - a.x) + 0.5 * (1 - cool), min(1.35, max(0.85, k)), cool, level > 0.95 ? pow(max(0, sin(t * 3)), 4) : 0)
            }
        case .scream:       // время вышло
            let v = level
            x += 2.6 * sin(t * 47) * v; tint = 0.25 + 0.6 * v; sy = 1 + 0.2 * v + breath; sx = 1 + 0.06 * v; lift = 20 * v; tilt = 0.12 * sin(t * 9) * v; look = mouse
            mouth = .open(11 + 17 * v, 5 + 22 * v); wide = 0.5 + 0.5 * v; lids = 0.3 * (1 - v)
            blob()
            for s in [-1.0, 1.0] { arm(s, on(mix(34, 47, v) * s, mix(-10, -42, v) + 7 * sin(t * 17 + s) * v), bend: 8 - 8 * v) }
            spit(v)
        case .hot:          // мак раскалился
            tint = 0.6; sy = 0.95 + 0.05 * sin(t * 7.5); sx = 1.06; lids = 0.4; mouth = .open(12, 7 + 4 * abs(sin(t * 7.5))); tilt = 0.05 * sin(t * 2)
            blob(); arm(1, on(37, -40 + 7 * sin(t * 13)), bend: 10); sweat(1)
        case .low:          // жрать нечего
            sy = 0.56 + breath; sx = 1.3; left = 12; right = 26 + 12 * sin(t * 1.3); lids = 0.58; mouth = .line(-1); look = pt(x + 90, floor - 20)
            blob(); arm(1, on(52, -8 - 4 * abs(sin(t * 1.3))), bend: 6)
        }
    }
    /// Слюни веером изо рта.
    private func spit(_ v: Double) {
        let m = on(-1, -20)
        for i in 0..<9 { let q = (t * 1.9 + Double(i) * 0.37).truncatingRemainder(dividingBy: 1), s = i % 2 == 0 ? 1.0 : -1.0, far = 26 + 7 * Double(i % 4)
            dot(pt(m.x + s * (15 + far * q), m.y - 10 * Double(i % 3) * q + 26 * q * q), 2.3 * (1 - q) + 0.5, Self.water.opacity(0.85 * v * (1 - q))) }
    }
    /// Пот: капли набухают на лбу и сползают по бокам, парочка отлетает.
    private func sweat(_ k: Double) {
        for i in 0..<4 {
            let s = i % 2 == 0 ? 1.0 : -1.0, q = (t * [0.42, 0.55, 0.47, 0.61][i] + Double(i) * 0.31).truncatingRemainder(dividingBy: 1), slide = ease((q - 0.25) / 0.75)
            let c = on(s * (11 + 15 * sin(slide * .pi / 2)) - 5, -50 + 34 * slide), r = 2.7 * ease(q / 0.25) * (1 - 0.35 * slide)
            var p = Path(); p.move(to: pt(c.x, c.y - r * 2.1)); p.addQuadCurve(to: pt(c.x + r, c.y + r * 0.2), control: pt(c.x + r * 0.5, c.y - r * 0.6))
            p.addQuadCurve(to: pt(c.x - r, c.y + r * 0.3), control: pt(c.x + r * 0.1, c.y + r * 2.2)); p.addQuadCurve(to: pt(c.x, c.y - r * 2.1), control: pt(c.x - r * 0.7, c.y - r * 0.5))
            ctx.fill(p, with: .color(Self.water.opacity(0.95 * k * (1 - ease((q - 0.82) / 0.18)))))
        }
    }

    private mutating func sleep() {
        sy *= 0.8; sx *= 1.16; lids = 1; mouth = .open(5, 4)
        blob()
        let o = on(8, -29), q = (sin(t * 1.3) + 1) / 2, rad = 2 + 6.5 * q
        ctx.fill(wonky(Path(ellipseIn: CGRect(x: o.x, y: o.y - rad, width: rad * 2, height: rad * 2)), 1.9), with: .color(Color(red: 0.7, green: 0.87, blue: 1).opacity(0.45)))
    }

    /// Тянутся за файлом, глотает, жуёт.
    private mutating func eat() {
        lids = 0
        guard let g = grab else {
            lift = 26 * near; wide = near
            mouth = .open(9 + 19 * near, 5 + 21 * near)
            x += min(26, max(-26, (mouse.x - x) * 0.14)); blob(); return
        }
        let fall = min(1, g / 0.24), chew = span(g, 0.26, 0.98, 0.1), m = on(-1, -20)
        if fall < 1 { mouth = .open(30, 28); sy += 0.16 }
        else { sx += 0.26 * chew + 0.06 * sin(g * 30) * chew; sy -= 0.08 * abs(sin(g * 15)) * chew; mouth = chew > 0.2 ? .open(12, 3 + 5 * abs(sin(g * 15))) : .line(1); lids = 0.4 * chew }
        blob()
        guard fall < 1 else { return }
        let s = 1 - 0.55 * fall, fy = mix(-6, m.y, fall * fall)
        ctx.fill(wonky(Path(roundedRect: CGRect(x: x - 9 * s, y: fy - 12 * s, width: 18 * s, height: 24 * s), cornerRadius: 2.5), 2.6), with: .color(.white))
        for i in 0..<3 { ctx.fill(wonky(Path(CGRect(x: x - 5.5 * s, y: fy + (Double(i) * 5 - 5) * s, width: 11 * s, height: 1.8 * s)), 3.3), with: .color(Color(white: 0.6))) }
    }
}
