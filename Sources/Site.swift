import AppKit

/// С какого сайта играет браузер. Маку он сообщает только название и автора, поэтому музыку от роликов отличаем по адресу вкладки.
enum Site {
    enum Answer: Equatable { case music, other, unsure, denied }
    struct Tab { var url: String, title: String }

    /// Тут в заголовке вкладки всегда название трека, которое сейчас играет.
    private static let clear = ["music.youtube.com", "soundcloud.com", "open.spotify.com"]
    private static let rest = ["music.apple.com", "music.yandex.ru", "music.yandex.com", "music.yandex.kz", "music.yandex.by", "bandcamp.com", "deezer.com", "tidal.com",
                               "music.amazon.com", "music.amazon.de", "music.amazon.co.uk", "mixcloud.com", "audiomack.com"]
    private static func on(_ url: String, _ list: [String]) -> Bool {
        guard let h = URL(string: url)?.host?.lowercased() else { return false }
        return list.contains { h == $0 || h.hasSuffix("." + $0) }
    }
    static func musical(_ url: String) -> Bool { on(url, clear + rest) }
    private static func plain(_ s: String) -> String { s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// last: ждать больше нечего, пора решать.
    static func judge(_ title: String, _ tabs: [Tab], last: Bool) -> Answer {
        let t = plain(title), music = tabs.filter { musical($0.url) }
        guard !t.isEmpty, !music.isEmpty else { return .other }
        if music.contains(where: { plain($0.title).contains(t) }) { return .music }
        if tabs.contains(where: { !musical($0.url) && plain($0.title).contains(t) }) { return .other }
        guard last else { return .unsure }      // заголовок вкладки мог ещё не смениться
        return music.contains { on($0.url, rest) } ? .music : .other
    }

    /// Сайт, поставленный отдельной программой, узнаём по ней самой: разрешение не нужно.
    private static func installed(_ id: String) -> Answer? {
        guard let u = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.bundleURL,
              let s = NSDictionary(contentsOf: u.appendingPathComponent("Contents/Info.plist"))?["CrAppModeShortcutURL"] as? String else { return nil }
        return musical(s) ? .music : .other
    }

    /// Долгая: ждёт ответа браузера, а в первый раз и человека. Звать не с главного потока. Вкладки нигде не сохраняются.
    static func ask(_ id: String, _ browser: String, _ title: String, last: Bool) -> Answer {
        if id != browser, let a = installed(id) { return a }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: browser).isEmpty else { return .other }
        let safari = browser == "com.apple.Safari", name = safari ? "name" : "title"
        // Окна инкогнито не трогаем.
        let from = safari || browser.hasPrefix("company.") ? "windows" : "(windows whose mode is \"normal\")"
        var err: NSDictionary?
        let r = NSAppleScript(source: "tell application id \"\(browser)\" to return {URL of tabs of \(from), \(name) of tabs of \(from)}")?.executeAndReturnError(&err)
        if let c = err?[NSAppleScript.errorNumber] as? Int { return c == -1743 ? .denied : last ? .other : .unsure }
        guard let r, r.numberOfItems == 2, let u = r.atIndex(1), let n = r.atIndex(2) else { return .other }
        func flat(_ d: NSAppleEventDescriptor) -> [String] {
            d.descriptorType == typeAEList ? (0..<d.numberOfItems).flatMap { d.atIndex($0 + 1).map(flat) ?? [] } : [d.stringValue ?? ""]
        }
        return judge(title, zip(flat(u), flat(n)).map { Tab(url: $0, title: $1) }, last: last)
    }
}
