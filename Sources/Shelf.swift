import SwiftUI
import AppKit
import QuickLookThumbnailing

struct ShelfItem: Identifiable, Equatable { let url: URL; var id: String { url.path } }

/// Полка хранит копии файлов, оригиналы не трогает.
final class Shelf: ObservableObject {
    @Published var items: [ShelfItem] = []
    let folder: URL

    init() {
        var dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Monobrow/Shelf", isDirectory: true)
        #if DEBUG
        if let p = ProcessInfo.processInfo.environment["MONOBROW_SHELF"] { dir = URL(fileURLWithPath: p, isDirectory: true) }     // чтобы проверки не трогали настоящую полку
        #endif
        folder = dir
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.addedToDirectoryDateKey], options: .skipsHiddenFiles)) ?? []
        func added(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate ?? .distantPast }
        items = urls.sorted { added($0) > added($1) }.map(ShelfItem.init)
    }

    /// Копирует в фоне; на диске APFS копия не занимает лишнего места.
    func add(_ urls: [URL], done: @escaping (Int) -> Void = { _ in }) {
        DispatchQueue.global(qos: .userInitiated).async {
            var n = 0
            for u in urls {
                do { try FileManager.default.copyItem(at: u, to: self.freeName(u.lastPathComponent)); n += 1 }
                catch { NSLog("Monobrow: не скопировал \(u.lastPathComponent): \(error)") }
            }
            DispatchQueue.main.async { self.reload(); done(n) }
        }
    }

    func freeName(_ name: String) -> URL {
        var u = folder.appendingPathComponent(name)
        let base = u.deletingPathExtension().lastPathComponent, ext = u.pathExtension
        var i = 2
        while FileManager.default.fileExists(atPath: u.path) {
            u = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(i)" : "\(base) \(i).\(ext)")
            i += 1
        }
        return u
    }

    /// Не удаляет насовсем, а кладёт копию в Корзину.
    func remove(_ list: [ShelfItem]) {
        for i in list { try? FileManager.default.trashItem(at: i.url, resultingItemURL: nil) }
        reload()
    }

    func airDrop(_ urls: [URL]) {
        guard !urls.isEmpty, let s = NSSharingService(named: .sendViaAirDrop), s.canPerform(withItems: urls) else { NSSound.beep(); return }
        NSApp.activate()
        s.perform(withItems: urls)
    }
}

struct Thumbnail: View {
    let url: URL
    @State private var image: NSImage?
    var body: some View {
        Image(nsImage: image ?? NSWorkspace.shared.icon(forFile: url.path))
            .resizable().aspectRatio(contentMode: .fit)
            .clipShape(TornRect(corner: 6, seed: 2.6))
            .task(id: url) {
                let r = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 64, height: 64), scale: 2, representationTypes: .thumbnail)
                if let t = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: r) { image = t.nsImage }
            }
    }
}

/// Прозрачный слой поверх файла: вытаскивание мышкой, двойной клик, правый клик.
struct FileHandle: NSViewRepresentable {
    let url: URL
    let model: NotchModel
    let shelf: Shelf
    let onHover: (Bool) -> Void
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) { v.h = self; v.glow = false; v.onHover = onHover; v.toolTip = url.lastPathComponent }

    final class V: HoverView, NSDraggingSource {
        var h: FileHandle!
        private var down: NSPoint?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { frame.contains(p) ? self : nil }
        override func mouseDown(with e: NSEvent) { down = e.locationInWindow }
        override func mouseUp(with e: NSEvent) { down = nil; if e.clickCount == 2 { NSWorkspace.shared.open(h.url) } }
        override func mouseDragged(with e: NSEvent) {
            guard let d = down, hypot(e.locationInWindow.x - d.x, e.locationInWindow.y - d.y) > 4 else { return }
            down = nil
            let item = NSDraggingItem(pasteboardWriter: h.url as NSURL)
            let p = convert(e.locationInWindow, from: nil)
            item.setDraggingFrame(CGRect(x: p.x - 28, y: p.y - 28, width: 56, height: 56), contents: NSWorkspace.shared.icon(forFile: h.url.path))
            h.model.draggingOut = true
            beginDraggingSession(with: [item], event: e, source: self)
        }
        func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { .copy }
        func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) { h.model.draggingOut = false }

        override func rightMouseDown(with e: NSEvent) {
            let m = NSMenu()
            for (t, a) in [("Открыть", #selector(open)), ("Показать в Finder", #selector(reveal)), ("Отправить по AirDrop", #selector(air)), ("Убрать с полки", #selector(trash))] {
                m.addItem(withTitle: t, action: a, keyEquivalent: "").target = self
            }
            h.model.menuOpen = true
            NSMenu.popUpContextMenu(m, with: e, for: self)
            h.model.menuOpen = false
        }
        @objc func open() { NSWorkspace.shared.open(h.url) }
        @objc func reveal() { NSWorkspace.shared.activateFileViewerSelecting([h.url]) }
        @objc func air() { h.shelf.airDrop([h.url]) }
        @objc func trash() { h.shelf.remove([ShelfItem(url: h.url)]) }
    }
}
