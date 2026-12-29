import AppKit
import ApplicationServices

/// Жмёт «Стоп» на уведомлении «Часов», чтобы звонок замолчал. Без «Универсального доступа» мак это не даёт.
/// Трогает только уведомления «Часов», остальные не читает и не нажимает.
enum Stopper {
    static var allowed: Bool { AXIsProcessTrusted() }

    /// Первый запуск из «Программ»: просим доступ сразу, иначе на громкость и яркость вылезает и пляма, и родная плашка мака.
    static func firstRun() {
        var here = Bundle.main.bundlePath.hasPrefix("/Applications/")
        #if DEBUG
        if ProcessInfo.processInfo.environment["MONOBROW_FIRST"] != nil { here = true }
        #endif
        guard here, Knobs.on else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { ask() }      // пусть сначала покажется пляма
    }

    /// Нет разрешения: мак один раз сам спросит, дальше не пристаём.
    static func ask() {
        guard !allowed, !UserDefaults.standard.bool(forKey: "askedAccess") else { return }
        UserDefaults.standard.set(true, forKey: "askedAccess")
        #if DEBUG
        NSLog("ASK просим доступ")
        if ProcessInfo.processInfo.environment["MONOBROW_FIRST"] != nil { return }      // проверка без настоящего окна
        #endif
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    static func stop(_ done: @escaping (Bool) -> Void = { _ in }) {
        guard allowed else { ask(); done(false); return }
        DispatchQueue.global(qos: .userInitiated).async {
            for i in 0..<16 {       // уведомление могло ещё не выехать
                if i > 0 { usleep(120_000) }
                if press() { DispatchQueue.main.async { done(true) }; return }
            }
            DispatchQueue.main.async { done(false) }
            NSLog("Monobrow timer: не нашёл «Стоп» у «Часов»")
        }
    }

    static let clock: Set<String> = ["clock", "часы", FileManager.default.displayName(atPath: "/System/Applications/Clock.app").replacingOccurrences(of: ".app", with: "").lowercased()]
    /// Это уведомление «Часов»? Имя приложения стоит первым в описании.
    static func ours(_ s: String) -> Bool { clock.contains(s.lowercased().split(whereSeparator: { ",\n".contains($0) }).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "") }
    /// Из названий действий лучшее: сначала «стоп», потом уже «закрыть».
    static func best(_ names: [String]) -> Int? {
        let rank = ["stop", "стоп", "остановить", "dismiss", "закрыть", "close"]
        return names.indices.compactMap { i in rank.firstIndex(of: names[i].lowercased().trimmingCharacters(in: .whitespaces)).map { (i, $0) } }.min { $0.1 < $1.1 }?.0
    }

    private static func press() -> Bool {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else { return false }
        let root = AXUIElementCreateApplication(app.processIdentifier); AXUIElementSetMessagingTimeout(root, 0.5)
        var left = 400
        func get(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
        func text(_ e: AXUIElement, _ k: String) -> String { get(e, k) as? String ?? "" }
        func kids(_ e: AXUIElement) -> [AXUIElement] { get(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
        func find(_ e: AXUIElement) -> AXUIElement? {
            left -= 1; guard left > 0 else { return nil }
            if text(e, kAXSubroleAttribute).hasPrefix("AXNotificationCenter"), ours(text(e, kAXDescriptionAttribute)) { return e }
            for k in kids(e) { if let f = find(k) { return f } }
            return nil
        }
        guard let note = find(root) else { return false }
        // Кнопки уведомления: либо отдельные действия у него самого, либо обычные кнопки внутри.
        var raw: CFArray?; AXUIElementCopyActionNames(note, &raw)
        let acts = raw as? [String] ?? [], names = acts.map { a -> String in var d: CFString?; AXUIElementCopyActionDescription(note, a as CFString, &d); return (d as String?) ?? a }
        if let i = best(names), AXUIElementPerformAction(note, acts[i] as CFString) == .success { return true }
        var buttons: [AXUIElement] = []
        func dig(_ e: AXUIElement) { left -= 1; guard left > 0 else { return }; if text(e, kAXRoleAttribute) == kAXButtonRole { buttons.append(e) }; kids(e).forEach(dig) }
        dig(note)
        let titles = buttons.map { b in let t = text(b, kAXTitleAttribute); return t.isEmpty ? text(b, kAXDescriptionAttribute) : t }
        if let i = best(titles), AXUIElementPerformAction(buttons[i], kAXPressAction as CFString) == .success { return true }
        NSLog("Monobrow timer: у «Часов» есть только %@ / %@", names.joined(separator: "|"), titles.joined(separator: "|"))
        return false
    }
}
