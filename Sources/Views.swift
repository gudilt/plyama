import SwiftUI
import AppKit

/// Чёрная форма, вытекающая из чёлки: сверху вогнутые скосы, снизу круглые углы.
struct NotchShape: Shape {
    var flare: CGFloat, radius: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(flare, radius) } set { flare = newValue.first; radius = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        let f = max(0, flare), b = max(0, min(radius, r.height - f, r.width / 2 - f))
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + f, y: r.minY + f), control: CGPoint(x: r.minX + f, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + f, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + f + b, y: r.maxY), control: CGPoint(x: r.minX + f, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - f - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - f, y: r.maxY - b), control: CGPoint(x: r.maxX - f, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - f, y: r.minY + f))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - f, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// Кнопка: подсветка при наведении мгновенная, нажатие чуть сжимает.
struct Squish: ButtonStyle {
    var corner: CGFloat = 10
    var fill: Double = 0          // подложка в покое
    var seed = 1.9                // кривизна подложки
    func makeBody(configuration c: Configuration) -> some View { Face(c: c, shape: TornRect(corner: corner, seed: seed), fill: fill) }

    private struct Face: View {
        let c: Configuration, shape: TornRect, fill: Double
        var body: some View {
            c.label
                .background(shape.fill(.white.opacity(fill)))
                .background(HoverFill(shape: shape))
                .contentShape(Rectangle())
                .scaleEffect(c.isPressed ? 0.9 : 1)
                .animation(.easeOut(duration: 0.08), value: c.isPressed)
        }
    }
}

/// «Трек играет»: три точки по очереди плавно вытягиваются в высоту.
/// Если слышен плеер, тянутся под бас (см. Beat), иначе анимацию крутит Core Animation.
struct PlayingDots: NSViewRepresentable {
    let color: Color
    @AppStorage("eco") private var eco = false
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) { v.paint(NSColor(color).cgColor); v.eco = eco }

    final class V: NSView {
        private let dots = (0..<3).map { _ in CALayer() }
        private let fat: [CGFloat] = [5.8, 4.2, 6.6], drop: [CGFloat] = [0.9, -1.1, 0.5], turn: [CGFloat] = [-0.24, 0.2, -0.1]   // все разные и кривые
        private var live = false, shown = 0.0
        /// Экономим: не чаще 30 раз в секунду, без досчитывания кадров между ними.
        var eco = false { didSet { if eco != oldValue, !live { calm() } } }
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = false
            for (i, d) in dots.enumerated() {
                d.name = "dot"
                d.bounds = CGRect(x: 0, y: 0, width: fat[i], height: fat[i])
                d.cornerRadius = fat[i] / 2
                d.transform = CATransform3DMakeRotation(turn[i], 0, 0, 1)
                layer?.addSublayer(d)
            }
            setAccessibilityElement(true)
            setAccessibilityLabel("Трек играет")
            calm()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            Beat.shared.sink = { [weak self] in self?.show($0) }
        }

        /// Под живой звук; nil = звука не слышно, качаемся сами по себе.
        private func show(_ levels: [Float]?) {
            guard let levels else { if live { calm() }; return }
            if !live { live = true; dots.forEach { $0.removeAnimation(forKey: "stretch") } }
            if eco, CACurrentMediaTime() - shown < 0.03 { return }
            shown = CACurrentMediaTime()
            CATransaction.begin()
            CATransaction.setDisableActions(eco)
            CATransaction.setAnimationDuration(0.07)   // сглаживает шаги между кусками звука
            CATransaction.setAnimationTimingFunction(.init(name: .linear))
            for (i, l) in levels.enumerated() where i < dots.count { dots[i].bounds.size.height = fat[i] + 5 * CGFloat(l) }
            CATransaction.commit()
        }

        /// Кружок плавно вытягивается вверх-вниз и сжимается обратно. Ширина не меняется,
        /// а края остаются круглыми, потому что растёт высота слоя, а не его масштаб.
        private func calm() {
            live = false
            for (i, d) in dots.enumerated() {
                d.bounds.size.height = fat[i]
                let a = CABasicAnimation(keyPath: "bounds.size.height")
                a.fromValue = fat[i]
                a.toValue = fat[i] + 4
                a.duration = 0.9
                a.autoreverses = true
                a.timingFunction = CAMediaTimingFunction(controlPoints: 0.37, 0, 0.63, 1)
                a.timeOffset = 1.8 - Double(i) * 0.3   // каждая следующая чуть опаздывает
                a.repeatCount = .infinity
                a.isRemovedOnCompletion = false
                if eco { a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30) }
                d.add(a, forKey: "stretch")
            }
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for (i, d) in dots.enumerated() { d.position = CGPoint(x: bounds.midX + CGFloat(i - 1) * 8, y: bounds.midY + drop[i]) }
            CATransaction.commit()
        }
        func paint(_ c: CGColor) { for d in dots { d.backgroundColor = c } }
    }
}

struct RootView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var music: MusicController
    @ObservedObject var shelf: Shelf
    let guy: Guy, timing: Timing, clip: Clip
    @StateObject private var popup = Guy()      // тот, что выскакивает: сам ничего не делает
    @StateObject private var buds = Buds()
    @ObservedObject private var plug = Plug.shared
    @StateObject private var tiny = Guy(small: true)
    let beatChanged: () -> Void

    private var full: Bool { model.expanded && !model.eating && !model.ringing && !model.knob }

    var body: some View {
        #if DEBUG
        let _ = (bodyRuns += 1)
        #endif
        let s = model.bodySize
        let shape = NotchShape(flare: model.flare, radius: model.bottomRadius)
        ZStack(alignment: .top) {
            shape.fill(.black)
            content(s).frame(width: s.width, height: s.height, alignment: .top)
        }
        .frame(width: s.width + 2 * model.flare, height: s.height)
        .clipShape(shape)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .animation(.spring(response: 0.3, dampingFraction: 0.78), value: s)
        .environment(\.colorScheme, .dark)
        .onReceive(music.$playing) { tiny.playing = $0 }
    }

    @ViewBuilder private func content(_ s: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            if model.eating {
                GuyView(model: model, guy: guy, catching: true)
                    .padding(.top, model.notch.height).transition(.opacity)
            } else if model.ringing {
                Button(action: timing.stop) {
                    GuyView(model: model, guy: popup, show: .scream, loud: { [timing] in timing.loud }).contentShape(Rectangle())
                        .overlay(alignment: .bottomTrailing) { Scrawl(text: "ткни, заткнётся", size: 10.5).foregroundStyle(.white.opacity(0.5)).padding(.trailing, 14).padding(.bottom, 9) }
                }.buttonStyle(.plain).padding(.top, model.notch.height).transition(.opacity).accessibilityLabel("Время вышло. Выключить")
            } else if full {
                expandedView.transition(.opacity)
            } else {
                compactView.transition(.opacity)
            }
            cover()
        }
    }

    // MARK: Обложка, только в открытой панели. В свёрнутой вместо неё живёт мелкий пляма

    private func cover() -> some View {
        let side: CGFloat = 84
        // Что сейчас на лоскуте. Сменилось: старое ужимается и гаснет, новое вырастает на его месте.
        let key: AnyHashable = music.artwork.map { AnyHashable(ObjectIdentifier($0)) } ?? AnyHashable(music.noArt)
        return ZStack(alignment: .topLeading) {
            if music.track != nil, full, model.tab == .music {
                Group {
                    if let a = music.artwork {
                        Image(nsImage: a).resizable().aspectRatio(contentMode: .fill)
                    } else if !music.noArt {
                        Color(white: 0.13)      // ещё грузится: просто тёмный лоскут
                    } else {
                        LinearGradient(colors: music.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                            .overlay(Doodle(.note).frame(width: side * 0.62, height: side * 0.62).foregroundStyle(.white).opacity(0.9))
                    }
                }
                .frame(width: side, height: side)
                .clipShape(TornRect(corner: 12))
                .rotationEffect(.degrees(-3))
                .scaleEffect(music.playing ? 1 : 0.9)
                .offset(x: 18, y: model.notch.height + 10)
                .animation(.spring(response: 0.35, dampingFraction: 0.6), value: music.playing)
                .transition(.scale(scale: 0.4).combined(with: .opacity))
                .id(key)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: key)
        .allowsHitTesting(false)
    }

    // MARK: Свёрнутый вид

    private var compactView: some View {
        VStack(spacing: 0) {
            HStack {
                if case .charging = model.toast { Doodle(.bolt).frame(width: 19, height: 19).foregroundStyle(.green) }
                if case .unplugged = model.toast { Doodle(.plug).frame(width: 19, height: 19).foregroundStyle(.orange) }
                Spacer()
                switch model.toast {
                case .charging(let p), .unplugged(let p): Scrawl(text: "\(p)%", size: 13).foregroundStyle(.white)
                default:
                    if model.counting { TimeTag(timing: timing) } else if model.wings, !model.tucked {
                        PlayingDots(color: Color(white: 0.6)).frame(width: 28, height: 24)
                    }
                }
            }
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .padding(.horizontal, 9)
            .frame(height: model.notch.height)
            .overlay(alignment: .leading) {
                if model.tucked, model.counting, model.toast == nil {
                    Doodle(.clock).frame(width: 17, height: 17).foregroundStyle(.white.opacity(0.6)).padding(.leading, 13).transition(.opacity)
                } else if model.winged, !model.tucked, model.toast == nil || model.toast == .track {
                    GuyView(model: model, guy: tiny, small: true).frame(width: NotchModel.wing).padding(.leading, 3).task { await tiny.live() }.transition(.opacity).allowsHitTesting(false).accessibilityLabel("Пляма слушает музыку")
                }
            }
            Group {
                switch model.toast {
                case .volume, .light, .hot, .low: popped
                case .track:
                    if let t = music.track { HStack(spacing: 7) { TypedScrawl(text: t.title, size: 12, since: music.changedAt, delay: 0.15).layoutPriority(1); TypedScrawl(text: t.artist, size: 11, weight: .medium, since: music.changedAt, delay: 0.15).opacity(0.6) } }
                case .charging: Scrawl(text: "Электричество", size: 12.5)
                case .unplugged: Scrawl(text: "Э, куда розетку", size: 12.5)
                case nil: EmptyView()
                }
            }
            .font(.system(size: 12, design: .rounded)).foregroundStyle(.white).lineLimit(1)
            .padding(.horizontal, model.toast?.show == nil ? 16 : 14).padding(.top, model.toast?.show == nil ? 5 : 0)
        }
    }

    /// Значок, пляма посередине, цифра.
    private var popped: some View {
        let t = model.toast
        return HStack(spacing: 0) {
            Doodle(t == .light ? .sun : t == .hot ? .bolt : t == .volume ? (model.muted || model.level < 0.005 ? .hush : .sound) : .plug).frame(width: 22, height: 22).opacity(0.8).frame(width: 48, alignment: .leading)
            GuyView(model: model, guy: popup, show: t?.show ?? .volume)
            Group {
                if case .low(let p) = t { Scrawl(text: "\(p)%", size: 15, weight: .heavy).foregroundStyle(.red) }
                else if t == .volume || t == .light { Scrawl(text: "\(Int((model.level * 100).rounded()))%", size: 15, weight: .heavy).opacity(model.muted ? 0.35 : 1) }
            }.frame(width: 48, alignment: .trailing)
        }.frame(height: 60)
    }

    // MARK: Развёрнутый вид

    private var expandedView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(Tab.main, id: \.self, content: tabButton)
                Spacer()
                if model.counting { tabButton(.timer) }      // справа: слева четвёртая уходит под вырез
                tabButton(.clip)
                tabButton(.settings)
            }
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 12).frame(height: model.notch.height)

            Group {
                switch model.tab {
                case .face: GuyView(model: model, guy: guy).contentShape(Rectangle()).onTapGesture(perform: guy.poke).task { await guy.live() }.accessibilityLabel("Пляма")
                case .music: musicTab
                case .shelf: ShelfTab(model: model, shelf: shelf)
                case .clip: ClipTab(model: model, clip: clip)
                case .timer: TimerTab(timing: timing)
                case .settings: SettingsTab(shelf: shelf, beatChanged: beatChanged)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
        }
    }

    private func tabButton(_ t: Tab) -> some View {
        Button { withAnimation(.snappy(duration: 0.16)) { model.tab = t } } label: {
            Doodle(t.icon).frame(width: t == .face ? 20 : 16, height: t == .face ? 20 : 16).opacity(model.tab == t ? 1 : 0.6).frame(width: 30, height: 21)
        }
        .buttonStyle(Squish(corner: 9, fill: model.tab == t ? 0.18 : 0, seed: Double(t.help.count)))
        .foregroundStyle(.white).accessibilityLabel(t.help)
    }

    private enum Ear: Equatable { case buds(Buds.Level), plug(Plug.Out) }
    /// Показываем то, откуда идёт звук. Наушники, которые просто подключены, видно, только когда играют динамики мака.
    private var ear: Ear? {
        guard let o = plug.out else { return buds.charged.first.map { .buds($0) } }
        guard plug.wireless else { return .plug(o) }
        guard buds.seen == plug.uid else { return nil }      // ещё не спросили, наушники ли это: не мелькаем чужим значком
        guard let b = buds.all.first(where: { $0.plays(plug.uid, o.name) }) else { return .plug(o) }
        if b.ear, b.main != nil { return .buds(b) }
        return .plug(.init(kind: b.kind.contains("head") ? .head : b.kind.contains("speaker") ? .speaker : o.kind, name: o.name))
    }
    private var ears: Bool { ear != nil }
    private var musicTab: some View {
        ZStack(alignment: .trailing) {
            player.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.trailing, ears ? 106 : 0)
            // Показываем то, откуда сейчас играет. У блютуз-наушников с зарядом главное заряд.
            switch ear {
            case .plug(let o): PlugView(out: o).padding(.trailing, 30).transition(.opacity)
            case .buds(let b): BudsView(level: b).padding(.trailing, 30).transition(.opacity)
            case nil: EmptyView()
            }
        }
        .animation(.snappy(duration: 0.25), value: ear)
        .task(id: plug.out) { await buds.watch(plug.uid) }
    }

    @ViewBuilder private var player: some View {
        if let t = music.track {
            VStack(alignment: .leading, spacing: 1) {
                TypedScrawl(text: t.title, size: 15.5, weight: .heavy, since: music.changedAt).foregroundStyle(.white)
                TypedScrawl(text: t.artist, size: 12.5, weight: .semibold, since: music.changedAt).foregroundStyle(.white.opacity(0.6))
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    control(.back, "Назад", music.previous)
                    control(music.playing ? .pause : .play, music.playing ? "Пауза" : "Играть", music.playPause)
                    control(.forward, "Вперёд", music.next)
                }
                if music.denied {
                    Text("Дай доступ: Настройки → Автоматизация → Monobrow")
                        .font(.system(size: 9)).foregroundStyle(.orange)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 13, leading: 118, bottom: 12, trailing: 16))
        } else {
            VStack(spacing: 9) {
                Scrawl(text: "Тишина. Подозрительно.", size: 14).foregroundStyle(.white)
                Button(action: music.openPlayer) {
                    Scrawl(text: "Врубить музыку", size: 12.5)
                        .padding(.horizontal, 18).padding(.vertical, 8).background(TornRect(corner: 13).fill(.white)).foregroundStyle(.black)
                }.buttonStyle(Squish())
                if music.webDenied {
                    Text("Чтобы видеть музыку из браузера:\nНастройки → Автоматизация → Monobrow")
                        .font(.system(size: 9)).multilineTextAlignment(.center).foregroundStyle(.orange)
                }
            }
        }
    }

    private func control(_ kind: PlayerDoodle.Kind, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            PlayerDoodle(kind: kind)
        }.buttonStyle(Squish()).foregroundStyle(.white).accessibilityLabel(label)
    }
}

struct SettingsTab: View {
    @ObservedObject var shelf: Shelf
    let beatChanged: () -> Void
    @AppStorage("beat") private var beat = true
    @AppStorage("eco") private var eco = false
    @AppStorage("knobs") private var knobs = true
    @AppStorage("moods") private var moods = true
    @State private var auto = Autostart.on
    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                tile("Точки в такт", beat ? .yes : .no, 0.6) { beat.toggle(); beatChanged() }
                tile("Эконом", eco ? .yes : .no, 2.2) { eco.toggle() }
                tile("Автозапуск", auto ? .yes : .no, 3.1) { Autostart.set(!auto); auto = Autostart.on }
            }
            HStack(spacing: 6) {
                tile("Громк. и ярк.", knobs ? .yes : .no, 1.3) { knobs.toggle() }
                tile("Реакции", moods ? .yes : .no, 4.1) { moods.toggle() }
                tile("Папка", .folder, 2.9) { NSWorkspace.shared.open(shelf.folder) }
            }
            HStack(spacing: 6) {
                tile("Очистить", .trash, 3.7) { shelf.remove(shelf.items) }.disabled(shelf.items.isEmpty).opacity(shelf.items.isEmpty ? 0.4 : 1)
                tile("Выйти", .power, 1.5) { NSApp.terminate(nil) }
            }
        }.padding(.horizontal, 14).padding(.vertical, 9)
    }
    private func tile(_ t: String, _ icon: Doodle.Kind, _ seed: Double, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 7) { Doodle(icon).frame(width: 16, height: 16); Scrawl(text: t, size: 12.5) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.buttonStyle(Squish(fill: 0.1, seed: seed)).foregroundStyle(.white)
    }
}

struct ShelfTab: View {
    let model: NotchModel
    @ObservedObject var shelf: Shelf
    var body: some View {
        if shelf.items.isEmpty {
            VStack(spacing: 8) {
                Doodle(.inbox).frame(width: 30, height: 30).foregroundStyle(.white).opacity(0.55)
                Scrawl(text: "Пусто. Тащи файл прямо к чёлке", size: 13).foregroundStyle(.white.opacity(0.8))
            }
        } else {
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 7) {
                        ForEach(shelf.items) { i in
                            ShelfTile(item: i, model: model, shelf: shelf).transition(.scale(scale: 0.3).combined(with: .opacity))
                        }
                    }.padding(.horizontal, 4)
                }
                .animation(.spring(response: 0.4, dampingFraction: 0.65), value: shelf.items)
                VStack(spacing: 6) {
                    side("AirDrop", .air, 0.6) { shelf.airDrop(shelf.items.map(\.url)) }
                    side("Папка", .folder, 3.3) { NSWorkspace.shared.open(shelf.folder) }
                }
            }.padding(.horizontal, 14).padding(.vertical, 9)
        }
    }
    private func side(_ t: String, _ icon: Doodle.Kind, _ seed: Double, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 2) { Doodle(icon).frame(width: 18, height: 18); Scrawl(text: t, size: 10.5) }
                .frame(width: 58).frame(maxHeight: .infinity)
        }.buttonStyle(Squish(fill: 0.1, seed: seed)).foregroundStyle(.white)
    }
}

struct ShelfTile: View {
    let item: ShelfItem, model: NotchModel, shelf: Shelf
    @State private var hover = false
    var body: some View {
        VStack(spacing: 4) {
            Thumbnail(url: item.url).frame(width: 44, height: 44)
            Scrawl(text: item.url.lastPathComponent, size: 9.5, weight: .semibold, tail: min(4, item.url.pathExtension.count)).foregroundStyle(.white.opacity(0.85)).frame(width: 70)
        }
        .padding(.vertical, 8).padding(.horizontal, 6)
        .background(TornRect(corner: 10, seed: Double(item.url.lastPathComponent.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 40) * 0.3).fill(.white.opacity(hover ? 0.16 : 0.07)))
        .overlay(FileHandle(url: item.url, model: model, shelf: shelf) { hover = $0 })
        .overlay(alignment: .topTrailing) {
            if hover {
                Button { shelf.remove([item]) } label: {
                    Doodle(.cross).frame(width: 16, height: 16).foregroundStyle(.white)
                }.buttonStyle(Squish()).padding(3).accessibilityLabel("Убрать с полки")
            }
        }
        
    }
}
