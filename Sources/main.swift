import SwiftUI
import AppKit
import Combine
import IOKit.ps

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }   // разрешаем вылезать на строку меню
}

final class ClickHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Ловит всё, что кидают в чёлку: файлы, картинки из браузера, ссылки, текст.
final class DropView: NSView {
    var model: NotchModel!, shelf: Shelf!
    private let promiseQueue = OperationQueue()

    func setup(_ m: NotchModel, _ s: Shelf) {
        model = m; shelf = s
        registerForDraggedTypes([.fileURL, .URL, .string, .png, .tiff] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) })
    }
    func op() -> NSDragOperation {
        guard !model.draggingOut, model.hitRect(padding: 6).contains(cursor()) else { return [] }
        if !model.dragActive { model.dragActive = true }
        return .copy
    }
    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { op() }
    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation { op() }

    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        let pb = i.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            shelf.add(urls)
        } else if let ps = pb.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !ps.isEmpty {
            for p in ps { p.receivePromisedFiles(atDestination: shelf.folder, operationQueue: promiseQueue) { [weak self] _, _ in DispatchQueue.main.async { self?.shelf.reload() } } }
        } else if let img = NSImage(pasteboard: pb), let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            save(png, "Картинка.png")
        } else if let s = pb.string(forType: .URL) ?? pb.string(forType: .string), !s.isEmpty {
            if let u = URL(string: s), let host = u.host(), ["http", "https"].contains(u.scheme),
               let d = try? PropertyListSerialization.data(fromPropertyList: ["URL": s], format: .xml, options: 0) { save(d, "\(host).webloc") }
            else { save(Data(s.utf8), "Текст.txt") }
        } else { return false }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        model.munch {}
        return true
    }
    private func save(_ d: Data, _ name: String) { try? d.write(to: shelf.freeName(name)); shelf.reload() }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = NotchModel(), music = MusicController(), shelf = Shelf()
    let guy = Guy(), timing = Timing()
    private var panel: NotchPanel!
    private var bag = Set<AnyCancellable>()
    private var timer: Timer?, quick = false
    private var activity: NSObjectProtocol?
    private var insideSince: Date?, outsideSince: Date?, holdUntil = Date.distantPast
    private let clip = Clip()
    private let dragBoard = NSPasteboard(name: .drag)
    private var dragCount = 0, fileDrag = false, dragEnd = 0
    private var wingsWork: DispatchWorkItem?
    private var plugged: Bool?, lowStep = 100
    private var screenAsleep = false

    func applicationDidFinishLaunching(_ n: Notification) {
        panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .init(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.ignoresMouseEvents = true

        let drop = DropView()
        drop.setup(model, shelf)
        let host = ClickHost(rootView: RootView(model: model, music: music, shelf: shelf, guy: guy, timing: timing, clip: clip, beatChanged: { [weak self] in self?.updateBeat() }))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        drop.addSubview(host)
        panel.contentView = drop
        place()
        host.frame = drop.bounds
        panel.orderFrontRegardless()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.place() }

        dragCount = dragBoard.changeCount
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp]
        NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] in self?.mouse($0.type) }
        NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] e in self?.mouse(e.type); return e }

        music.onTrackChange = { [weak self] in DispatchQueue.main.async { self?.updateBeat(); if let m = self?.model, !m.tucked { m.show(.track) } } }
        music.$playing.combineLatest(music.$track).sink { [weak self] p, t in self?.updateWings(playing: p, has: t != nil) }.store(in: &bag)
        music.$playing.removeDuplicates().sink { [weak self] _ in DispatchQueue.main.async { self?.updateBeat() } }.store(in: &bag)
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.screenAsleep = true; Pulse.shared.dark = true; self?.updateBeat() }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.screenAsleep = false; Pulse.shared.dark = false; self?.updateBeat() }
        model.$expanded.combineLatest(model.$dragActive, model.$munchStart).map { $0 || $1 || $2 != nil }.removeDuplicates().sink { [weak self] on in if let v = self?.panel.contentView { HoverTracker.shared.run(on, in: v) } }.store(in: &bag)
        music.$playing.removeDuplicates().sink { [weak self] in self?.guy.playing = $0 }.store(in: &bag)
        timing.onRing = { [weak self] on in
            guard let self else { return }
            if on { model.expanded = false; model.toast = nil; model.hovering = false }
            model.ringing = on; insideSince = nil; tick()
        }
        timing.$left.sink { [weak self] l in
            guard let self else { return }
            if model.counting != (l != nil) { model.counting = l != nil }
            if l == nil, model.tab == .timer { model.tab = .face }
            model.hurry = l.map { $0 <= 10 } ?? false
        }.store(in: &bag)
        let front = NSWorkspace.shared.frontmostApplication
        model.gaming = Game.check(front)
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, a != .current else { return }
            self?.model.gaming = Game.check(a)
        }
        Pulse.shared.onRest = { [weak self] in self?.updateBeat() }
        timing.watch()
        clip.watch()
        Knobs.shared.onVolume = { [weak self] v, mute in self?.model.show(.volume, level: v, muted: mute) }
        Knobs.shared.onLight = { [weak self] v in self?.model.show(.light, level: v) }
        Knobs.shared.free = { [weak self] in self.map { !$0.model.eating && !$0.model.ringing && !$0.screenAsleep } ?? false }
        Knobs.shared.watch()
        Mac.shared.onHot = { [weak self] in self?.model.show(.hot, for: 3.5) }
        Mac.shared.watch()
        watchPower()
        Autostart.firstRun(); Stopper.firstRun()
        if !Autostart.byLogin { peek() }
        #if DEBUG
        debugHooks()
        #endif
    }

    /// Открыли прогу руками: чёлка на пару секунд раскрывается, чтобы было видно, что живая.
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { peek(); return false }
    private func peek() {
        guard !model.gaming else { return }
        holdUntil = Date().addingTimeInterval(2.5)
        if !model.expanded { expand() }
        tick()
    }

    private func place() {
        guard let s = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        if let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            model.notch = CGSize(width: r.minX - l.maxX, height: s.safeAreaInsets.top)
        }
        let f = CGRect(x: s.frame.midX - 350, y: s.frame.maxY - 260, width: 700, height: 260)
        panel.setFrame(f, display: true)
        model.windowFrame = f
    }

    // MARK: Мышь

    private func mouse(_ type: NSEvent.EventType) {
        Pulse.shared.wake()
        switch type {
        case .leftMouseDown: dragCount = dragBoard.changeCount; fileDrag = false; awake(false); knock()
        case .leftMouseDragged:
            if !fileDrag, !model.draggingOut, dragBoard.changeCount != dragCount { fileDrag = true; dragEnd += 1; awake(true) }
        case .leftMouseUp:
            // Даём системе доставить файл, прежде чем закрывать рот.
            let id = dragEnd
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, id == dragEnd else { return }
                fileDrag = false; awake(false)
                dragCount = dragBoard.changeCount
                if model.munchStart == nil { model.dragActive = false }
            }
        default: break
        }
        tick()
    }

    private var knocks = 0, lastKnock = Date.distantPast, held = false      // held: только что спрятали или вернули, не раскрываться, пока мышка не уйдёт
    /// Пять быстрых кликов по мелкому пляме или по самой чёлке прячут его, ещё пять возвращают.
    private func knock() {
        let p = cursor(), f = model.windowFrame, n = model.notch, now = Date()
        let zone = CGRect(x: f.midX - n.width / 2 - NotchModel.wing - 6, y: f.maxY - n.height - 2, width: n.width + NotchModel.wing + 6, height: n.height + 6)
        guard zone.contains(p), !model.eating, !model.ringing else { knocks = 0; return }
        knocks = now.timeIntervalSince(lastKnock) < 0.6 ? knocks + 1 : 1; lastKnock = now
        guard knocks >= 5 else { return }
        knocks = 0
        guard model.tucked || model.wings else { return }      // музыки нет, прятать некого
        held = true
        model.tucked.toggle(); model.toast = nil; model.hovering = false; model.expanded = false
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        updateBeat()
    }

    /// Пока тащат файл, просим систему не усыплять нас и не копить события мыши.
    private func awake(_ on: Bool) {
        if on, activity == nil { activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "тащат файл") }
        else if !on, let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
    }

    private func tick() {
        let p = cursor(), now = Date()
        if fileDrag, model.munchStart == nil {
            let d = hypot(p.x - model.windowFrame.midX, p.y - (model.windowFrame.maxY - 60))
            if d < 260 { set(\.dragActive, true) } else if d > 330 { set(\.dragActive, false) }
        }
        let inside = model.hitRect(padding: model.expanded ? 8 : 0).contains(p)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }

        if inside {
            outsideSince = nil
            if insideSince == nil {
                insideSince = now
                if !model.expanded, !model.gaming { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            }
            if !held, !model.expanded, !model.eating, !model.ringing, !model.knob, !model.gaming, NSEvent.pressedMouseButtons == 0 {
                set(\.hovering, true)
                if now.timeIntervalSince(insideSince!) > 0.16 { expand() }
            }
        } else {
            insideSince = nil; held = false
            set(\.hovering, false)
            if model.expanded, now > holdUntil, !model.menuOpen, !model.draggingOut, !model.eating, !model.knob {
                if outsideSince == nil { outsideSince = now }
                if now.timeIntervalSince(outsideSince!) > 0.3 { model.expanded = false; outsideSince = nil }
            }
        }
        // Таймер нужен, только пока что-то происходит; в покое приложение спит.
        let busy = inside || model.expanded || model.dragActive || fileDrag
        if timer != nil, quick != fileDrag { timer?.invalidate(); timer = nil }      // файл в воздухе: смотрим чаще
        if busy, timer == nil {
            quick = fileDrag
            let t = Timer(timeInterval: quick ? 1 / 60 : 0.05, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !busy { timer?.invalidate(); timer = nil }
    }

    private func set<T: Equatable>(_ k: ReferenceWritableKeyPath<NotchModel, T>, _ v: T) { if model[keyPath: k] != v { model[keyPath: k] = v } }

    private func expand() {
        if music.playing { model.tab = .music } else if model.counting { model.tab = .timer } else if model.tab == .settings { model.tab = .face }
        model.toast = nil
        model.hovering = false
        model.expanded = true
        shelf.reload()
    }

    /// Слушаем плеер, только пока он играет и экран не спит.
    private func updateBeat() {
        Beat.shared.listen(to: music.playing && Beat.enabled && !screenAsleep && !model.tucked && !Pulse.shared.resting ? music.sound : nil)
    }

    /// На паузе сворачиваемся. Полсекунды запаса, чтобы не дёргаться при переключении трека.
    private func updateWings(playing: Bool, has: Bool) {
        wingsWork?.cancel()
        if playing && has { model.wings = true; return }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            model.wings = false
            if model.toast == .track { model.toast = nil }
        }
        wingsWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }

    // MARK: Зарядка

    private func watchPower() {
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        guard let src = IOPSNotificationCreateRunLoopSource({ c in
            Unmanaged<AppDelegate>.fromOpaque(c!).takeUnretainedValue().power()
        }, ctx)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        power()
    }
    private func power() {
        let blob = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        guard let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef], let s = list.first,
              let d = IOPSGetPowerSourceDescription(blob, s)?.takeUnretainedValue() as? [String: Any],
              let pct = d[kIOPSCurrentCapacityKey] as? Int else { return }
        let now = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        if let was = plugged, was != now { Knobs.shared.cabled(); model.show(now ? .charging(pct) : .unplugged(pct)) }
        plugged = now
        let m = Mac.shared, step = [5, 10, 20].first { pct <= $0 } ?? 100      // садится: на 20, 10 и 5 процентах вылезает полудохлый
        m.battery = pct; m.plugged = now; Pulse.shared.tune()
        if now { lowStep = 100 } else if step < lowStep { lowStep = step; if Mac.moods { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.model.show(.low(pct), for: 4) } } }
    }

    #if DEBUG
    /// Тащит выдуманный файл к чёлке, водит над ртом, бросает. Меряет, как ровно всё идёт.
    private func dragTest(_ file: String) {
        let f = model.windowFrame, drop = panel.contentView as! DropView, t0 = CACurrentMediaTime()
        bodyRuns = 0; frames = []
        var late: [(Double, Double)] = [], dropped = false, marks: [Int] = []
        final class Flag: @unchecked Sendable { var on = true }
        let flag = Flag()
        Thread.detachNewThread {       // как часто главный поток отвечает
            while flag.on { let a = CACurrentMediaTime(); DispatchQueue.main.sync { late.append((a - t0, (CACurrentMediaTime() - a) * 1000)) }; usleep(2000) }
        }
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] tm in
            guard let self else { return }
            let t = CACurrentMediaTime() - t0
            if t < 4 {
                let k = min(1, t / 0.9), out = NSPoint(x: f.midX - 420, y: f.maxY - 420), side = 125 * sin(max(0, t - 0.9) * 2)
                fakeCursor = NSPoint(x: out.x + (f.midX + side - out.x) * k, y: out.y + (f.maxY - 70 - out.y) * k)
                fileDrag = true; mouse(.leftMouseDragged); _ = drop.op()
            } else if !dropped { dropped = true; marks.append(bodyRuns); fileDrag = false; dragEnd += 1
                shelf.add([URL(fileURLWithPath: file)]); model.munch {}
            } else if t > 6.5 {
                tm.invalidate(); flag.on = false; fakeCursor = nil
                func top(_ a: Double, _ b: Double) -> String { let l = late.filter { $0.0 >= a && $0.0 < b }.map(\.1).sorted(); return String(format: "p99 %.0f, макс %.0f мс", l[Int(Double(l.count) * 0.99)], l.last!) }
                let fr = frames.map { ($0.0 - frames[0].0, $0.1, $0.2) }, hov = fr.filter { $0.0 < 2.7 }
                var turns = 0, path = 0.0; for i in 2..<hov.count { let a = hov[i - 1].1 - hov[i - 2].1, b = hov[i].1 - hov[i - 1].1; path += abs(b); if a * b < 0, abs(b) > 0.03 { turns += 1 } }
                let gaps = zip(fr.dropFirst(), fr).map { ($0.0 - $1.0) * 1000 }.sorted()
                let tail = fr.filter { $0.0 > fr.last!.0 - 0.35 }.map { String(format: "%.0f", $0.2) }.enumerated().filter { $0.offset % 4 == 0 }.map(\.element).joined(separator: " ")
                NSLog("DRAG пересборок вида пока тащим: %d; рывков близости: %d, путь %.1f; кадров %d, пауза p99 %.0f макс %.0f мс; отклик: тащим %@ | жуёт %@ | полка %@; макушка в конце: %@", marks[0], turns, path, fr.count, gaps[Int(Double(gaps.count) * 0.99)], gaps.last!, top(0, 4), top(4, 5.1), top(5.1, 6.5), tail)
                model.expanded = false; model.dragActive = false
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }
    private func hoverTest() {
        model.menuOpen = true; model.tab = .settings; model.expanded = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        func find(_ v: NSView) -> [HoverView] { ((v as? HoverView).map { [$0] } ?? []) + v.subviews.flatMap(find) }
        let all = find(panel.contentView!).filter { $0.bounds.width > 100 }
        guard !all.isEmpty else { NSLog("HOVER кнопок нет"); return }
        var ms: [Double] = []
        for k in 0..<60 {
            let v = all[k % all.count], r = v.convert(v.bounds, to: nil), a = CACurrentMediaTime()
            HoverTracker.shared.fake = NSPoint(x: r.midX, y: r.midY)
            while !v.hovering, CACurrentMediaTime() - a < 0.3 { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.002)) }
            ms.append((CACurrentMediaTime() - a) * 1000)
            if all.filter(\.hovering).count != 1 { NSLog("HOVER горит не одна кнопка") }
        }
        ms.sort()
        NSLog("HOVER кнопок %d, загорается p50=%.1f max=%.1f мс", all.count, ms[ms.count / 2], ms.last!)
    }
    /// Только для проверки: насильно ставит состояние и держит его.
    private func debugHooks() {
        DistributedNotificationCenter.default().addObserver(forName: .init("monobrow.debug"), object: nil, queue: .main) { [weak self] n in
            guard let self, let c = n.object as? String else { return }
            if c.hasPrefix("shot:"), let v = panel.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: r)
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: String(c.dropFirst(5))))
                return
            }
            if c.hasPrefix("hour:") { guy.hour = Int(c.dropFirst(5)); return }
            if c.hasPrefix("gait:") { let v = c.dropFirst(5).split(separator: ",").map { Double($0)! }; guy.gait(Int(v[0]), v[1]); return }
            if c.hasPrefix("pose:") { let v = c.dropFirst(5).split(separator: ","); guy.pose(Act(rawValue: String(v[0]))!, Int(v[1])!, Double(v[2])!); return }
            if c.hasPrefix("idle:") { guy.idle(Double(c.dropFirst(5))!); return }
            if c == "hovertest" {
                // Курсор прыгает между кнопками; меряем, через сколько каждая загорается.
                RunLoop.main.add(Timer(timeInterval: 0.01, repeats: false) { [weak self] _ in self?.hoverTest() }, forMode: .common)
                return
            }
            if c.hasPrefix("dots:") {
                func find(_ l: CALayer) -> [CALayer] { (l.name == "dot" ? [l] : []) + (l.sublayers ?? []).flatMap(find) }
                let ys = find(panel.contentView!.layer!).map { l in let b = l.presentation()?.bounds ?? .zero; return String(format: "%.0fx%.1f", b.width, b.height) }
                let f = String(c.dropFirst(5)), old = (try? String(contentsOfFile: f, encoding: .utf8)) ?? ""
                try? (old + ys.joined(separator: " ") + "\n").write(toFile: f, atomically: true, encoding: .utf8)
                return
            }
            if c.hasPrefix("timer:") { timing.fake = [ClockTimer(id: "a", ends: Date().addingTimeInterval(Double(c.dropFirst(6))!), left: 0)]; timing.check(); return }
            if c.hasPrefix("tpause:") { timing.fake = [ClockTimer(id: "a", left: Double(c.dropFirst(7))!)]; timing.check(); return }
            if c == "tnone" { timing.fake = []; timing.check(); return }
            if c == "tdismiss" { timing.fake = [ClockTimer(id: "a", left: 0, dismissed: Date())]; timing.check(); return }
            if c.hasPrefix("click:") {      // настоящий клик через окно, координаты от верхней середины
                let v = c.dropFirst(6).split(separator: ",").map { Double($0)! }, f = panel.frame, at = NSPoint(x: f.width / 2 + v[0], y: f.height - v[1])
                fakeCursor = NSPoint(x: f.minX + at.x, y: f.minY + at.y); tick()
                NSLog("CLICK окно пропускает клики: %@", panel.ignoresMouseEvents ? "да" : "нет")
                for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { panel.sendEvent(NSEvent.mouseEvent(with: t, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!) }
                NSLog("CLICK орёт: %@, вкладка %@", model.ringing ? "да" : "нет", String(describing: model.tab)); return
            }
            if c.hasPrefix("knock:") {      // x, y от верхней середины, сколько раз, пауза: клики идут обычной дорогой через очередь событий
                let v = c.dropFirst(6).split(separator: ",").map { Double($0)! }, f = panel.frame
                fakeCursor = NSPoint(x: f.midX + v[0], y: f.maxY - v[1]); tick()
                for i in 0..<Int(v[2]) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4 + v[3] * Double(i)) { [weak self] in guard let self else { return }
                    for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { NSApp.postEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: f.width / 2 + v[0], y: f.height - v[1]), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!, atStart: false) } } }
                return
            }
            if c == "swap" { Knobs.shared.swap(); return }
            if c.hasPrefix("held:") { NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: 0xA00), timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: Int(c.dropFirst(5))! << 16 | 0xA01, data2: -1)?.cgEvent?.post(tap: .cghidEventTap); return }      // автоповтор зажатой кнопки
            if c == "away" { fakeCursor = NSPoint(x: 5, y: 5); tick(); return }
            if c.hasPrefix("state") { NSLog("STATE %@ спрятан=%@ открыта=%@ трек=%@ слушает=%@ вкладка=%@ тост=%@", String(c.dropFirst(5)), model.tucked ? "да" : "нет", model.expanded ? "да" : "нет", "\(music.player)|\(music.track?.title ?? "-")|\(music.track?.artist ?? "-")|\(music.playing ? "играет" : "пауза")|обложка \(music.artwork.map { "\(Int($0.size.width))" } ?? (music.noArt ? "нотка" : "ждём"))", music.playing && Beat.enabled && !model.tucked ? "да" : "нет", String(describing: model.tab), model.toast.map { "\($0)" } ?? "нет"); return }
            if c.hasPrefix("key:") {      // как будто нажали кнопку на клавиатуре
                for st in [0xA, 0xB] { NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(st) << 8), timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: Int(c.dropFirst(4))! << 16 | st << 8, data2: -1)?.cgEvent?.post(tap: .cghidEventTap) }
                return
            }
            if c == "tap" { NSLog("TAP %@", Knobs.shared.tapped ? "да" : "нет"); return }
            if c == "plug" { Knobs.shared.cabled(); model.show(.charging(80)); return }
            if c == "plugfirst" { let p = Mac.shared.plugged; Knobs.shared.outlet = { !p }; return }      // мак уже от розетки, а нам ещё не сказали
            if c == "toast" { NSLog("TOAST %@", model.toast.map { "\($0)" } ?? "нет"); return }
            if c == "clipdump" { NSLog("CLIP %d: %@", clip.items.count, clip.items.map { i in switch i.what { case .text(let t): "т:" + t.prefix(20); case .files(let u): "ф:" + u.map(\.lastPathComponent).joined(separator: "+") } }.joined(separator: " | ")); return }
            if c == "trust" { NSLog("TRUST %@", Stopper.allowed ? "да" : "нет"); return }
            if c == "shut" { timing.shut(); return }
            if c.hasPrefix("game:") { model.gaming = c.hasSuffix("1"); return }
            if c.hasPrefix("idle!") { Pulse.shared.fakeIdle = Double(c.dropFirst(5)); return }
            if c == "poke" { guy.poke(); return }
            if c.hasPrefix("vol:") { model.show(.volume, level: Double(c.dropFirst(4))!); return }
            if c == "mute" { model.show(.volume, level: 0.5, muted: true); return }
            if c.hasPrefix("light:") { model.show(.light, level: Double(c.dropFirst(6))!); return }
            if c == "hot" { model.show(.hot, for: 3); return }
            if c == "low" { model.show(.low(9), for: 3); return }
            if c.hasPrefix("heat:") { Mac.shared.fakeHeat = Double(c.dropFirst(5)); return }
            if c.hasPrefix("tired:") { Mac.shared.fakeTired = Double(c.dropFirst(6)); return }
            if c.hasPrefix("burst:") {      // 24 кадра подряд через 45 мс
                let to = String(c.dropFirst(6)); var n = 0
                RunLoop.main.add(Timer(timeInterval: 0.045, repeats: true) { [weak self] t in
                    guard n < 24, let v = self?.panel.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { t.invalidate(); return }
                    v.cacheDisplay(in: v.bounds, to: r)
                    try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: String(format: "%@%02d.png", to, n))); n += 1
                }, forMode: .common)
                return
            }
            if c.hasPrefix("web:") { music.fakeWeb(c.dropFirst(4).split(separator: "~", omittingEmptySubsequences: false).map(String.init)); return }
            if c.hasPrefix("art:") { music.fakeArt(String(c.dropFirst(4))); return }
            if c.hasPrefix("dragtest:") { dragTest(String(c.dropFirst(9))); return }
            if c.hasPrefix("add:") { shelf.add([URL(fileURLWithPath: String(c.dropFirst(4)))]); return }
            model.menuOpen = c != "off"
            switch c {
            case "face": model.tab = .face; model.expanded = true
            case "timer": model.tab = .timer; model.expanded = true
            case "settings": model.tab = .settings; model.expanded = true
            case "clip": model.tab = .clip; model.expanded = true
            case "music": model.tab = .music; model.expanded = true
            case "shelf": shelf.reload(); model.tab = .shelf; model.expanded = true
            case "drag": fakeCursor = NSPoint(x: model.windowFrame.midX + 40, y: model.windowFrame.maxY - 70); model.dragActive = true
            case "munch": model.munch {}
            case "charge": model.show(.charging(80))
            default: model.expanded = false; model.dragActive = false
            }
        }
    }
    #endif
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
