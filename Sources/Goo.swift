import Foundation

/// Тело как сопля: каждая точка контура на своей пружинке догоняет позу, поэтому всё тянется и колышется.
final class Goo {
    struct Pose { var x = 0.0, y = 0.0, sx = 1.0, sy = 1.0, rot = 0.0, bend = 0.0
        /// Насколько вытянуть макушку вверх и бока в стороны: остальное тело остаётся на месте, а этот кусок тянется соплёй.
        var lift = 0.0, left = 0.0, right = 0.0 }
    struct Mouth { var w = 14.0, h = 0.0, smile = 0.25, grit = 0.0 }
    struct Arm { var ext = 0.0, target = CGPoint.zero, off = CGPoint.zero, bend = 0.0, used = false }

    static let r = 27.0
    /// Кривая картофелина: макушка съехала, бок выпирает, внизу вмятина. (0,0) пол под ней, макушка около -54.
    static let rest: [CGPoint] = (0..<44).map {
        let a = Double($0) / 44 * 2 * .pi, c = cos(a), s = sin(a), k = 1 + 0.075 * sin(2 * a + 0.9) + 0.06 * cos(3 * a - 0.5) + 0.028 * sin(5 * a + 1)
        let y = min(0, -27 + 27.5 * (s > 0 ? pow(s, 0.8) : s) * k), h = -y / 54
        return CGPoint(x: 27.5 * c * (1 + 0.14 * s) * k - 7 * h * h, y: y)
    }

    private(set) var points = rest, dt = 0.0, stepped = false
    private var raw = rest, vel = [CGPoint](repeating: .zero, count: rest.count), aim = rest, shift = [CGPoint](repeating: .zero, count: rest.count)
    private var pose = Pose(), live = false, last = 0.0, flow = CGPoint.zero
    var seam = 0.0, ghost = 0.0, blank = 0.0, lids = 0.0, wide = 0.0, tint = 0.0, tilt = 0.0, gaze = CGPoint.zero, mouth = Mouth(), arms = [Arm](repeating: Arm(), count: 3)

    func begin(_ now: Double) {
        dt = now - last; last = now; stepped = false
        if dt < 0 || dt > 0.3 { live = false; dt = 0 }
        for i in arms.indices { arms[i].used = false; if !live { arms[i].ext = 0 } }
    }
    /// Плавно тянет значение к цели, одинаково при любой частоте кадров.
    func chase(_ v: inout Double, _ to: Double, _ rate: Double) { v = live ? v + (to - v) * (1 - exp(-dt * rate)) : to }

    func chase(_ v: inout CGPoint, _ to: CGPoint, _ rate: Double) {
        let k = live ? 1 - exp(-dt * rate) : 1
        v = CGPoint(x: v.x + (to.x - v.x) * k, y: v.y + (to.y - v.y) * k)
    }

    private static func place(_ q: CGPoint, _ p: Pose) -> CGPoint {
        let h = max(0, -q.y / 54), u = q.x / 28.5, side = u > 0 ? p.right : p.left, tip = pow(min(1, abs(u)), 1.6)
        let neck = 1 - 0.42 * min(1, p.lift / 60) * h * (1.35 - 0.6 * h), far = min(1, abs(side) / 70), thin = (1 - 0.6 * far * tip) * (1 + 0.42 * far * sin(tip * 8 + side * 0.03))
        let cx = q.x * p.sx * neck + p.bend * h * h + (u > 0 ? 1 : -1) * side * tip
        let cy = r * p.sy + q.y * p.sy * thin - p.lift * pow(h, 1.5)
        return CGPoint(x: p.x + cx * cos(p.rot) - cy * sin(p.rot), y: p.y - r * p.sy + cx * sin(p.rot) + cy * cos(p.rot))
    }
    static func lowest(_ p: Pose) -> Double { rest.map { place($0, p).y }.max()! }

    /// Точка на теле с учётом того, куда его сейчас растянуло.
    func on(_ q: CGPoint, _ want: Pose) -> CGPoint {
        guard live else { return Self.place(q, want) }
        var sx = 0.0, sy = 0.0, sum = 0.0
        for (i, c) in Self.rest.enumerated() {
            let k = 1 / (pow(c.x - q.x, 2) + pow(c.y - q.y, 2) + 40)
            sx += shift[i].x * k; sy += shift[i].y * k; sum += k
        }
        let b = Self.place(q, pose)
        return CGPoint(x: b.x + sx / sum, y: b.y + sy / sum)
    }

    func step(_ want: Pose, floor: Double, width: Double, time t: Double, mood: Double) {
        let n = Self.rest.count
        let goal = Self.rest.map { q -> CGPoint in      // контур медленно переливается, а под каждое действие кривится по-новому
            let a = atan2(q.y + Self.r, q.x), k = 1 + 0.035 * sin(a * 2 - t * 0.9) + 0.025 * sin(a * 3 + t * 0.6) + 0.05 * sin(a * 2 + mood * 1.7) + 0.04 * sin(a * 3 - mood * 2.3)
            return Self.place(CGPoint(x: q.x * k, y: min(0, (q.y + Self.r) * k - Self.r)), want)
        }
        if !live { raw = goal; aim = goal; vel = vel.map { _ in .zero }; flow = .zero }
        if live, dt > 0 {
            let k = 1 - exp(-dt * 8)
            flow.x += ((want.x - pose.x) / dt - flow.x) * k; flow.y += ((want.y - pose.y) / dt - flow.y) * k
            let speed = hypot(flow.x, flow.y), sub = max(1, Int((min(dt, 0.05) * 240).rounded(.up))), h = min(dt, 0.05) / Double(sub)
            // Кто впереди, тот тянет. Хвост тащится следом.
            let w = goal.map { g -> Double in
                let ox = g.x - want.x, oy = g.y - want.y + Self.r, d = max(1, hypot(ox, oy))
                return 10.5 + 5.5 * min(1, speed / 80) * (ox * flow.x + oy * flow.y) / (d * max(1, speed))
            }
            for s in 1...sub {
                let f = Double(s) / Double(sub), was = raw
                func gap(_ i: Int) -> CGPoint {
                    let gx = aim[i].x + (goal[i].x - aim[i].x) * f, gy = aim[i].y + (goal[i].y - aim[i].y) * f
                    return CGPoint(x: gx - was[i].x, y: gy - was[i].y)
                }
                let gaps = (0..<n).map(gap)
                for i in 0..<n {
                    let g = gaps[i], a = gaps[(i + n - 1) % n], b = gaps[(i + 1) % n], k = w[i] * w[i], c = 2 * 0.37 * w[i]
                    // Пружина к позе и связь с соседями, чтобы контур не рвался.
                    vel[i].x += (k * g.x + 480 * (g.x - (a.x + b.x) / 2) - c * vel[i].x) * h
                    vel[i].y += (k * g.y + 480 * (g.y - (a.y + b.y) / 2) - c * vel[i].y) * h
                    raw[i].x += vel[i].x * h; raw[i].y += vel[i].y * h
                    if raw[i].y > floor { raw[i].y = floor; vel[i].y = min(0, vel[i].y) }
                    if raw[i].x < 1 || raw[i].x > width - 1 { raw[i].x = min(width - 1, max(1, raw[i].x)); vel[i].x = 0 }
                }
            }
        }
        // Объём сохраняется: вытянули, значит стал тоньше, сплющили, значит расползся.
        let have = Self.area(raw), need = Self.area(goal), k = 1 + 0.6 * (min(1.25, max(0.8, (need / max(1, have)).squareRoot())) - 1)
        let cx = raw.reduce(0) { $0 + $1.x } / Double(n), cy = raw.reduce(0) { $0 + $1.y } / Double(n)
        points = raw.map { CGPoint(x: min(width - 1, max(1, cx + ($0.x - cx) * k)), y: min(floor, cy + ($0.y - cy) * k)) }
        pose = want; aim = goal; live = true; stepped = true
        for i in 0..<n { let b = Self.place(Self.rest[i], want); shift[i] = CGPoint(x: points[i].x - b.x, y: points[i].y - b.y) }
    }
    private static func area(_ p: [CGPoint]) -> Double {
        abs(p.indices.reduce(0.0) { let a = p[$1], b = p[($1 + 1) % p.count]; return $0 + a.x * b.y - b.x * a.y }) / 2
    }
}
