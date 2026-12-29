import AppKit
import CoreAudio

/// Музыка из браузера: SoundCloud, YouTube Music и другие музыкальные сайты (какие, решает Site.swift).
/// Что играет, спрашиваем через системный osascript. Он работает, только пока браузер звучит (и немного после паузы).
final class WebPlayer {
    struct Info: Equatable { var app = "", title = "", artist = "", playing = false }
    static let browsers = ["com.google.Chrome", "com.apple.Safari", "org.mozilla.firefox", "company.thebrowser.Browser", "company.thebrowser.dia", "com.brave.Browser",
                           "com.microsoft.edgemac", "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "ru.yandex.desktop.yandex-browser", "org.chromium.Chromium"]
    /// К какому браузеру относится процесс или установленное из него приложение.
    static func browser(_ id: String) -> String? {
        if id.hasPrefix("com.apple.WebKit") { return "com.apple.Safari" }
        return browsers.first { id == $0 || id.hasPrefix($0 + ".") }
    }
    /// Чей звук слушать, чтобы точки прыгали в такт: у Safari его играет отдельный процесс.
    static func sound(_ app: String) -> String { app == "com.apple.Safari" ? "com.apple.WebKit" : app }

    var onChange: ((Info?) -> Void)?
    var onArt: ((_ title: String, _ artist: String, _ image: Data) -> Void)?
    var onDenied: ((Bool) -> Void)?
    var busy: () -> Bool = { false }      // уже играет Spotify или Apple Music, браузер не нужен
    private var helper: Process?, tail = Data(), last: Info?, quiet = Date(), timer: Timer?

    init() {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["MONOBROW_FAKE"] != nil, env["MONOBROW_WEB"] == nil { return }
        #endif
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.check() }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common); timer = t
    }

    private func check() {
        let loud = !busy() && Self.loud()
        if loud || last?.playing == true { quiet = Date() }
        if loud, helper == nil { start() }
        else if helper != nil || last != nil, busy() || Date().timeIntervalSince(quiet) > 300 { stop() }      // пять минут тишины: забываем
    }

    /// Есть ли сейчас звук из браузера.
    private static func loud() -> Bool {
        guard NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier.flatMap(browser) != nil }) else { return false }
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), n: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &n) == noErr else { return false }
        var ids = [AudioObjectID](repeating: 0, count: Int(n) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(sys, &a, 0, nil, &n, &ids) == noErr else { return false }
        return ids.contains { id in
            var p = a, on: UInt32 = 0, s = UInt32(4)
            p.mSelector = kAudioProcessPropertyIsRunningOutput
            guard AudioObjectGetPropertyData(id, &p, 0, nil, &s, &on) == noErr, on == 1 else { return false }
            var name: Unmanaged<CFString>?; s = UInt32(MemoryLayout<CFString?>.size); p.mSelector = kAudioProcessPropertyBundleID
            guard AudioObjectGetPropertyData(id, &p, 0, nil, &s, &name) == noErr, let b = name?.takeRetainedValue() as String? else { return false }
            return browser(b) != nil
        }
    }

    // MARK: Помощник

    private static let head = """
    ObjC.import('Foundation'); ObjC.import('unistd');
    $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;
    const R = $.NSClassFromString('MRNowPlayingRequest');
    function app() { try { const c = R.localNowPlayingPlayerPath.client; return ObjC.unwrap(c.parentApplicationBundleIdentifier) || ObjC.unwrap(c.bundleIdentifier) || '' } catch (e) { return '' } }

    """
    /// Обложку отдают отдельно и чуть позже названия, поэтому первые секунды после смены трека переспрашиваем.
    private static let watch = head + """
    const K = n => $.NSClassFromString(n);
    function cover(title) {
      const q = K('MRPlaybackQueueRequest').defaultPlaybackQueueRequest; q.setArtworkWidth(300); q.setArtworkHeight(300);
      const f = K('MRNowPlayingControllerConfiguration').alloc.initWithDestination(K('MRDestination').localDestination);
      f.setRequestPlaybackQueue(true); f.setPlaybackQueueRequest(q); f.setLabel($('monobrow'));
      const c = K('MRNowPlayingController').alloc.initWithConfiguration(f); let got = '';
      c.beginLoadingUpdates;
      for (let i = 0; i < 8 && !got; i++) {
        $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.1));
        try { const it = c.response.playbackQueue.contentItems.objectAtIndex(0);
          if (ObjC.unwrap(it.metadata.title) != title) continue;
          const d = it.artwork.imageData; if (Number(d.length) > 0 && Number(d.length) < 3000000) got = ObjC.unwrap(d.base64EncodedStringWithOptions(0)) } catch (e) {}
      }
      try { c.endLoadingUpdates } catch (e) {}
      return got;
    }
    function read() {
      const o = { app: app(), title: '', artist: '', playing: false };
      try { const d = R.localNowPlayingItem.nowPlayingInfo, g = k => ObjC.unwrap(d.objectForKey('kMRMediaRemoteNowPlayingInfo' + k)) || '';
        o.title = '' + g('Title'); o.artist = '' + g('Artist'); o.playing = !!R.localIsPlaying } catch (e) {}
      return o;
    }
    function run(argv) {
      const ours = argv[0].split(' '); let was = '', key = '', tries = 0, sent = '', prev = ''; const out = $.NSFileHandle.fileHandleWithStandardOutput;
      for (let i = 0; i < 900 && $.getppid() != 1; i++) {
        let o = read();
        // Название меняется чуть раньше исполнителя: даём им договориться.
        if (o.title + '|' + o.artist != key) { $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.4)); o = read() }
        const s = JSON.stringify(o);
        const say = x => out.writeData($(x + '\\n').dataUsingEncoding(4));
        if (s != was) { was = s; say(s) }
        const k = o.title + '|' + o.artist;
        if (k != key) { key = k; tries = 0; if (sent) prev = sent; sent = '' }
        if (o.title && o.artist && tries < 6 && ours.some(b => o.app.startsWith(b))) {
          const a = cover(o.title); tries++;
          // Та же картинка, что у прошлого трека: может, новая ещё едет. Верим ей не сразу.
          if (a && a != sent && (a != prev || tries > 3)) { sent = a; say(JSON.stringify({ art: a, title: o.title, artist: o.artist })) }
        }
        $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(1));
      }
    }
    """
    private static func send(_ code: Int, _ app: String) -> String { head + """
    function run() {
      if (!app().startsWith('\(app)')) return;      // сейчас главный другой плеер, чужое не трогаем
      ObjC.bindFunction('MRMediaRemoteSendCommand', ['bool', ['int', 'id']]); $.MRMediaRemoteSendCommand(\(code), $()); delay(0.2);
    }
    """ }

    private static func script(_ s: String, _ more: [String] = []) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-l", "JavaScript", "-e", s] + more
        p.standardError = Foundation.FileHandle.nullDevice; p.standardOutput = Foundation.FileHandle.nullDevice
        return p
    }

    private func start() {
        let p = Self.script(Self.watch, [(Self.browsers + ["com.apple.WebKit"]).joined(separator: " ")]), out = Pipe()
        p.standardOutput = out; tail = Data()
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { if let self, self.helper === p { self.read(d) } }
        }
        p.terminationHandler = { [weak self] p in DispatchQueue.main.async { if let self, self.helper === p { self.helper = nil } } }      // сам закончился: если музыка играет, запустим снова
        guard (try? p.run()) != nil else { return }
        helper = p
    }

    private func stop() {
        let h = helper; helper = nil; h?.terminate(); now = nil; asking = ""
        tell(nil)
    }

    private func read(_ d: Data) {
        tail.append(d)
        while let i = tail.firstIndex(of: 10) {
            let line = tail[tail.startIndex..<i]; tail = Data(tail[tail.index(after: i)...])
            guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            let t = o["title"] as? String ?? "", a = o["artist"] as? String ?? ""
            if let b64 = o["art"] as? String {
                if let d = Data(base64Encoded: b64) { art = (t + "|" + a, d); if last?.title == t, last?.artist == a { onArt?(t, a, d) } }
                continue
            }
            // Без исполнителя это не музыка, а какой-нибудь ролик или звонок.
            guard let b = Self.browser(o["app"] as? String ?? ""), !t.isEmpty, !a.isEmpty else { now = nil; tell(nil); continue }
            sift(o["app"] as? String ?? "", Info(app: b, title: t, artist: a, playing: o["playing"] as? Bool ?? false))
        }
    }

    // MARK: Музыка или просто ролик

    private let queue = DispatchQueue(label: "monobrow.site")
    private var now: Info?, good: [String] = [], bad = "", asking = "", art: (key: String, data: Data)?
    private func sift(_ id: String, _ i: Info) {
        now = i
        let key = id + "|" + i.title + "|" + i.artist
        // Узнанные треки помним: на паузе сайт убирает название из заголовка вкладки.
        if good.contains(key) { asking = ""; tell(i); return }
        if bad == key { tell(nil); return }
        guard asking != key, i.playing || last != nil else { return }      // чужая пауза нам не интересна
        asking = key; ask(id, i, key, 0)
    }
    private func ask(_ id: String, _ i: Info, _ key: String, _ n: Int) {
        queue.async { [weak self] in
            let a = Site.ask(id, i.app, i.title, last: n >= 4)
            #if DEBUG
            NSLog("SITE %@ попытка %d: %@", i.title, n, "\(a)")
            #endif
            DispatchQueue.main.async {
                guard let self, self.asking == key else { return }
                guard let now = self.now, now.title == i.title, now.artist == i.artist else { self.asking = ""; return }
                if a == .unsure { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if self.asking == key { self.ask(id, i, key, n + 1) } }; return }
                self.asking = ""
                self.onDenied?(a == .denied)
                // Не разрешили или спросили на паузе: это ещё не ответ, спросим снова при следующем событии.
                if a == .music { self.good = (self.good + [key]).suffix(50) } else if a == .other, now.playing { self.bad = key }
                self.tell(a == .music ? now : nil)
                if a == .music, let p = self.art, p.key == now.title + "|" + now.artist { self.onArt?(now.title, now.artist, p.data) }
            }
        }
    }

    #if DEBUG
    /// Как будто браузер сообщил, что играет. Вкладки при этом спрашиваются настоящие.
    func fake(_ id: String, _ title: String, _ artist: String, _ on: Bool) { helper?.terminate(); helper = nil; sift(id, Info(app: Self.browser(id) ?? id, title: title, artist: artist, playing: on)) }
    #endif

    private func tell(_ i: Info?) { if i != last { last = i; onChange?(i) } }

    enum Key: Int { case play = 0, pause = 1, next = 4, back = 5 }
    func press(_ k: Key) {
        guard let a = last?.app else { return }
        try? Self.script(Self.send(k.rawValue, a)).run()
        // Не послушался: показываем то, что есть на самом деле.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in if let self, let l = self.last { self.onChange?(l) } }
    }
}
