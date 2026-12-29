import SwiftUI
import AppKit

struct Track: Equatable {
    var id = "", title = "", artist = "", album = ""
}

/// Spotify, Apple Music и браузер (он в Web.swift). О смене трека плееры сообщают сами (уведомлениями),
/// а обложка и кнопки идут через AppleScript: для них macOS один раз спросит разрешение.
final class MusicController: ObservableObject {
    enum Player: String { case spotify = "com.spotify.client", music = "com.apple.Music", web
        var name: String { self == .spotify ? "Spotify" : self == .music ? "Music" : "Web" }
        var running: Bool { self != .web && !NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).isEmpty }
    }

    @Published var track: Track?
    @Published var playing = false
    @Published var artwork: NSImage?
    @Published var noArt = false        // у трека точно нет обложки, можно показывать нотку
    @Published var colors: [Color] = MusicController.defaultColors
    @Published var denied = false
    @Published var webDenied = false      // браузер не разрешил смотреть адреса вкладок
    static let defaultColors: [Color] = [Color(red: 1, green: 0.35, blue: 0.6), Color(red: 0.45, green: 0.4, blue: 1)]

    private(set) var changedAt = Date.distantPast      // когда сменился трек: от этого момента печатается название
    private(set) var player: Player = .spotify
    private let web = WebPlayer()
    private var browser = ""
    /// Чей звук слушать для точек.
    var sound: String { player == .web ? WebPlayer.sound(browser) : player.rawValue }
    private let queue = DispatchQueue(label: "monobrow.applescript")
    private var shownFor = ""        // от какого трека обложка сейчас на экране
    private let covers: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 20; return c }()
    var onTrackChange: (() -> Void)?

    init() {
        let c = DistributedNotificationCenter.default()
        c.addObserver(forName: .init("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main) { [weak self] in self?.handle($0, .spotify) }
        c.addObserver(forName: .init("com.apple.Music.playerInfo"), object: nil, queue: .main) { [weak self] in self?.handle($0, .music) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let self, app?.bundleIdentifier == (self.player == .web ? self.browser : self.player.rawValue) { self.clear() }
        }
        web.busy = { [weak self] in self.map { $0.playing && $0.player != .web } ?? false }
        web.onChange = { [weak self] in self?.handle($0) }
        web.onDenied = { [weak self] d in if let self, webDenied != d { webDenied = d } }
        web.onArt = { [weak self] in self?.webArt("Web|\($0)|\($1)", $2) }
        if Player.spotify.running { player = .spotify; refresh() }
        else if Player.music.running { player = .music; refresh() }
    }

    /// Браузер сообщил, что у него играет. nil: закрыли вкладку или давно тихо.
    private func handle(_ i: WebPlayer.Info?) {
        guard let i else { if player == .web { clear() }; return }
        guard player == .web || (i.playing && !playing) else { return }
        player = .web; browser = i.app
        apply(Track(id: "Web|\(i.title)|\(i.artist)", title: i.title, artist: i.artist), playing: i.playing)
    }

    private var webCover: (id: String, data: Data)?
    private func webArt(_ id: String, _ d: Data) {
        guard player == .web, track?.id == id, webCover?.id != id || webCover?.data != d || shownFor != id, let img = NSImage(data: d) else { return }
        webCover = (id, d)
        shownFor = ""      // браузер сначала может отдать картинку прошлого трека, поэтому новой разрешаем её сменить
        setArtwork(img, id)
    }

    private func clear() { playing = false; track = nil; artwork = nil; noArt = false; shownFor = ""; colors = Self.defaultColors }

    private func handle(_ n: Notification, _ p: Player) {
        let i = n.userInfo ?? [:]
        let state = i["Player State"] as? String ?? ""
        // Плеер на паузе не должен перебивать тот, что играет.
        if p != player, playing, state != "Playing" { return }
        player = p
        guard state != "Stopped", let title = i["Name"] as? String else { clear(); return }
        let artist = i["Artist"] as? String ?? ""
        let t = Track(id: "\(p.name)|\(title)|\(artist)", title: title, artist: artist, album: i["Album"] as? String ?? "")
        apply(t, playing: state == "Playing")
        refresh()
    }

    private func apply(_ t: Track, playing now: Bool) {
        let changed = t.id != track?.id
        let started = now && !playing
        if changed { changedAt = Date() }
        if t != track { track = t }
        if playing != now { playing = now }
        if changed {
            // Старую обложку держим, пока не приедет новая, иначе на миг мелькает заставка.
            if let c = covers.object(forKey: t.id as NSString) { setArtwork(c, t.id) }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + (player == .web ? 6 : 4)) { [weak self] in      // так и не приехала: у трека её нет
                if let self, track?.id == t.id, shownFor != t.id { artwork = nil; noArt = true; colors = Self.defaultColors }
            } }
        }
        if now, changed || started { onTrackChange?() }
    }

    // MARK: AppleScript

    private func run(_ body: String, _ done: ((NSAppleEventDescriptor) -> Void)? = nil) {
        let p = player
        guard p.running else { return }
        #if DEBUG
        if ProcessInfo.processInfo.environment["MONOBROW_FAKE"] != nil { return }   // тест без запроса доступа к Spotify
        #endif
        queue.async { [weak self] in
            var err: NSDictionary?
            let r = NSAppleScript(source: "tell application \"\(p.name)\"\n\(body)\nend tell")?.executeAndReturnError(&err)
            let code = err?[NSAppleScript.errorNumber] as? Int
            DispatchQueue.main.async {
                guard let self else { return }
                if code == -1743 { self.denied = true } else if err == nil { self.denied = false }
                if err == nil, let r, p == self.player { done?(r) }
            }
        }
    }

    /// Спрашивает плеер, что играет, и подтягивает обложку.
    func refresh() {
        let p = player
        run("return {name of current track, artist of current track, album of current track, (player state is playing)}") { [weak self] d in
            guard let self, d.numberOfItems >= 4, let title = d.atIndex(1)?.stringValue, !title.isEmpty else { return }
            let artist = d.atIndex(2)?.stringValue ?? ""
            let t = Track(id: "\(p.name)|\(title)|\(artist)", title: title, artist: artist, album: d.atIndex(3)?.stringValue ?? "")
            self.apply(t, playing: d.atIndex(4)?.booleanValue ?? false)
            self.loadArtwork(t.id)
        }
    }

    private func loadArtwork(_ id: String) {
        guard shownFor != id else { return }
        let p = player
        // Вместе с обложкой спрашиваем и трек: пока шёл ответ, его могли переключить.
        run("return {name of current track, artist of current track, \(p == .spotify ? "artwork url of current track" : "data of artwork 1 of current track")}") { [weak self] d in
            guard let self, d.numberOfItems >= 3, let art = d.atIndex(3), "\(p.name)|\(d.atIndex(1)?.stringValue ?? "")|\(d.atIndex(2)?.stringValue ?? "")" == id else { return }
            if p == .music { if let img = NSImage(data: art.data) { setArtwork(img, id) }; return }
            guard let s = art.stringValue, let url = URL(string: s), url.scheme == "https" else { return }
            URLSession.shared.dataTask(with: url) { data, _, _ in
                guard let data, let img = NSImage(data: data) else { return }
                DispatchQueue.main.async { self.setArtwork(img, id) }
            }.resume()
        }
    }

    private func setArtwork(_ img: NSImage, _ id: String) {
        covers.setObject(img, forKey: id as NSString)      // вернулся на трек назад: обложка уже тут
        guard track?.id == id, shownFor != id || artwork == nil else { return }
        shownFor = id
        artwork = img; noArt = false
        colors = Self.palette(img)
    }
    #if DEBUG
    func fakeWeb(_ v: [String]) { web.fake(v[0], v[1], v[2], v[3] == "1") }
    func fakeArt(_ path: String) { if let t = track, let i = NSImage(contentsOfFile: path) { setArtwork(i, t.id) } }
    #endif

    func playPause() {
        guard track != nil else { return }
        playing.toggle()
        if player == .web { web.press(playing ? .play : .pause) } else { run("playpause") }
    }
    func next() { if player == .web { web.press(.next) } else { run("next track") } }
    func previous() { if player == .web { web.press(.back) } else { run("previous track") } }
    func openPlayer() {
        let p: Player = track != nil ? player : (NSWorkspace.shared.urlForApplication(withBundleIdentifier: Player.spotify.rawValue) != nil ? .spotify : .music)
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: p.rawValue) {
            NSWorkspace.shared.openApplication(at: u, configuration: .init())
        }
    }

    // MARK: Цвета из обложки

    static func palette(_ img: NSImage) -> [Color] {
        let n = 20
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return defaultColors }
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return defaultColors }
        var hsb: [(h: CGFloat, s: CGFloat, b: CGFloat)] = []
        for i in stride(from: 0, to: px.count, by: 4) {
            let c = NSColor(deviceRed: CGFloat(px[i]) / 255, green: CGFloat(px[i + 1]) / 255, blue: CGFloat(px[i + 2]) / 255, alpha: 1)
            hsb.append((c.hueComponent, c.saturationComponent, c.brightnessComponent))
        }
        let sorted = hsb.sorted { $0.s * $0.b > $1.s * $1.b }
        guard let a = sorted.first else { return defaultColors }
        func make(_ c: (h: CGFloat, s: CGFloat, b: CGFloat)) -> Color { Color(hue: c.h, saturation: min(c.s, 0.8), brightness: max(c.b, 0.8)) }
        func dist(_ x: CGFloat, _ y: CGFloat) -> CGFloat { let d = abs(x - y); return min(d, 1 - d) }
        let second = sorted.prefix(sorted.count / 2).first { dist($0.h, a.h) > 0.1 && $0.s > 0.2 } ?? (h: (a.h + 0.08).truncatingRemainder(dividingBy: 1), s: a.s * 0.8, b: a.b)
        return [make(a), make(second)]
    }
}
