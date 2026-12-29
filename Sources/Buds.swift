import SwiftUI

/// Заряд подключённых наушников. Спрашивает у системы, только пока открыта вкладка с музыкой.
final class Buds: ObservableObject {
    struct Level: Equatable, Sendable { var name = "", address = "", kind = "", ear = false, left: Int?, right: Int?, single: Int?, box: Int?
        /// Главная цифра: у пары берём то ухо, которое сядет раньше.
        var main: Int? { [left, right].compactMap { $0 }.min() ?? single }
        /// Это то самое устройство, в которое идёт звук? Имя может совпасть не всегда, поэтому сначала адрес.
        func plays(_ uid: String, _ n: String) -> Bool { !address.isEmpty && uid.uppercased().hasPrefix(address) || !name.isEmpty && name == n }
    }
    @Published private(set) var all: [Level] = []
    /// Наушники, у которых известен заряд.
    var charged: [Level] { all.filter { $0.ear && $0.main != nil } }
    @Published private(set) var seen: String?      // для какого выхода звука уже спросили

    @MainActor func watch(_ uid: String) async {
        while !Task.isCancelled {
            let l = await Task.detached(priority: .utility) { Self.read() }.value
            guard !Task.isCancelled else { return }
            if l != all { all = l }
            if seen != uid { seen = uid }
            try? await Task.sleep(for: .seconds(15))
        }
    }

    private static func read() -> [Level] {
        #if DEBUG
        if let f = ProcessInfo.processInfo.environment["MONOBROW_BUDS"] { return (try? Data(contentsOf: URL(fileURLWithPath: f))).map(parse) ?? [] }
        #endif
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPBluetoothDataType", "-json"]; p.standardOutput = out; p.standardError = Foundation.FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return parse(d)
    }

    static func parse(_ d: Data) -> [Level] {
        guard let root = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let list = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        var found: [Level] = []
        for (name, any) in list.flatMap({ $0["device_connected"] as? [[String: Any]] ?? [] }).flatMap({ $0 }) {
            guard let v = any as? [String: Any] else { continue }
            func pct(_ k: String) -> Int? { (v["device_batteryLevel" + k] as? String).flatMap { Int($0.filter(\.isNumber)) } }
            let kind = (v["device_minorType"] as? String ?? "").lowercased(), low = name.lowercased()
            // Мышки и клавиатуры тоже отдают заряд, наушниками их не считаем.
            let ear = kind.contains("head") || low.contains("pods") || low.contains("buds") || low.contains("beats") || pct("Left") != nil || pct("Right") != nil
            let l = Level(name: name, address: (v["device_address"] as? String ?? "").uppercased().replacingOccurrences(of: ":", with: "-"), kind: kind, ear: ear, left: pct("Left"), right: pct("Right"), single: pct("Main") ?? pct(""), box: pct("Case"))
            found.append(l)
        }
        return found
    }
}

struct BudsView: View {
    let level: Buds.Level
    /// Пара затычек или большие на голову.
    private var pair: Bool { !level.name.lowercased().contains("max") && (level.left != nil || level.right != nil) }
    private func tint(_ v: Int) -> Color { v <= 20 ? Color(red: 1, green: 0.42, blue: 0.36) : .white }

    var body: some View {
        VStack(spacing: 0) {
            BudsDoodle(pair: pair).frame(width: 69, height: 54)
            if let v = level.main { Scrawl(text: "\(v)%", size: 18, weight: .heavy).foregroundStyle(tint(v)) }
            if let c = level.box {
                HStack(spacing: 3) { CaseDoodle().frame(width: 15, height: 12); Scrawl(text: "\(c)%", size: 11.5, weight: .semibold) }
                    .foregroundStyle(tint(c).opacity(0.55))
            }
        }
        .frame(width: 84)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(level.name): \(level.main ?? 0)%")
    }
}

/// Наушники, нарисованные левой ногой: одно ухо больше другого, всё перекошено.
struct BudsDoodle: View {
    let pair: Bool
    private let skin = Color(white: 0.86), dark = Color(white: 0.16)

    var body: some View {
        Canvas { ctx, box in
            func oval(_ c: inout GraphicsContext, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ col: Color, _ seed: Double) {
                c.fill(wonky(Path(ellipseIn: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)), seed), with: .color(col))
            }
            func noodle(_ c: inout GraphicsContext, _ a: CGPoint, _ b: CGPoint, _ k1: CGPoint, _ k2: CGPoint, _ w: Double) {
                var p = Path(); p.move(to: a); p.addCurve(to: b, control1: k1, control2: k2)
                c.stroke(p, with: .color(skin), style: StrokeStyle(lineWidth: w, lineCap: .round))
            }
            var c = ctx; c.scaleBy(x: box.width / 46, y: box.width / 46)
            if pair {
                // Левый здоровый и завалился, правый мелкий и на кривой ножке
                noodle(&c, CGPoint(x: 15, y: 14), CGPoint(x: 11, y: 32), CGPoint(x: 19, y: 20), CGPoint(x: 11, y: 24), 5.6)
                oval(&c, 13, 11, 18, 16, skin, 0.9)
                oval(&c, 8.4, 11.5, 5, 7.5, dark, 2.2)
                noodle(&c, CGPoint(x: 32, y: 13), CGPoint(x: 37, y: 28), CGPoint(x: 29, y: 20), CGPoint(x: 38, y: 21), 4.4)
                oval(&c, 34, 11, 14, 13, skin, 3.1)
                oval(&c, 38, 12, 4, 5.5, dark, 1.4)
            } else {
                noodle(&c, CGPoint(x: 9, y: 23), CGPoint(x: 38, y: 20), CGPoint(x: 5, y: -4), CGPoint(x: 36, y: -3), 3.8)
                oval(&c, 9.5, 25, 12, 18, skin, 0.7); oval(&c, 13, 25.5, 4.5, 11, dark, 2.6)
                oval(&c, 38, 22.5, 9.5, 14, skin, 3.4); oval(&c, 35.4, 23, 3.4, 8, dark, 1.1)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Кейс: мятая коробочка с косой крышкой.
struct CaseDoodle: View {
    var body: some View {
        Canvas { ctx, _ in
            ctx.stroke(wonky(Path(roundedRect: CGRect(x: 1.5, y: 1.5, width: 12, height: 9), cornerRadius: 3.5), 2.1), with: .foreground, lineWidth: 1.4)
            var p = Path(); p.move(to: CGPoint(x: 1.8, y: 5.6)); p.addQuadCurve(to: CGPoint(x: 13, y: 4), control: CGPoint(x: 7, y: 6.6))
            ctx.stroke(p, with: .foreground, lineWidth: 1.2)
        }
    }
}
