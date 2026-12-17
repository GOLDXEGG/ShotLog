// スクショの保存先（アプリ専用フォルダ）と、新しいスクショの検出
import AppKit
import ImageIO

struct Shot: Identifiable, Hashable {
    let url: URL
    let date: Date
    var id: URL { url }
}

/// 取り込んだスクショの一覧。新しい順
final class ShotStore: ObservableObject {
    static let shared = ShotStore()

    @Published private(set) var shots: [Shot] = []
    let dir: URL

    private static let nameFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return f
    }()

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("ShotLog/Shots", isDirectory: true)
        // 前の名前（ShotDeck）でためていたスクショを引き継ぐ
        let old = base.appendingPathComponent("ShotDeck", isDirectory: true)
        let new = base.appendingPathComponent("ShotLog", isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: new.path) {
            try? fm.moveItem(at: old, to: new)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles])) ?? []
        shots = urls
            .filter { ScreenshotWatcher.imageExts.contains($0.pathExtension.lowercased()) }
            .map { u in
                let stem = String(u.deletingPathExtension().lastPathComponent.prefix(19))
                let d = Self.nameFormat.date(from: stem)
                    ?? (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return Shot(url: u, date: d)
            }
            .sorted { $0.date > $1.date }
    }

    /// スクショをコピーして履歴に加える（元のファイルはそのまま）
    @discardableResult
    func add(copyOf src: URL, date: Date) -> Bool {
        var name = Self.nameFormat.string(from: date)
        var dst = dir.appendingPathComponent(name).appendingPathExtension(src.pathExtension.lowercased())
        var n = 1
        while FileManager.default.fileExists(atPath: dst.path) {
            n += 1
            name = Self.nameFormat.string(from: date) + "-\(n)"
            dst = dir.appendingPathComponent(name).appendingPathExtension(src.pathExtension.lowercased())
        }
        do {
            try FileManager.default.copyItem(at: src, to: dst)
        } catch {
            NSLog("ShotLog: コピーできませんでした %@: %@", src.path, error.localizedDescription)
            return false
        }
        DispatchQueue.main.async {
            self.shots.insert(Shot(url: dst, date: date), at: 0)
            self.shots.sort { $0.date > $1.date }
        }
        return true
    }

    /// 履歴から消す（ゴミ箱へ）
    func remove(_ shot: Shot) {
        try? FileManager.default.trashItem(at: shot.url, resultingItemURL: nil)
        shots.removeAll { $0.id == shot.id }
        ImageCache.shared.forget(shot.url)
    }

    func copyToPasteboard(_ shot: Shot) {
        guard let img = NSImage(contentsOf: shot.url) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([img])
    }

    func reveal(_ shot: Shot) {
        NSWorkspace.shared.activateFileViewerSelecting([shot.url])
    }
}

/// macOS のスクショ保存先フォルダを見張って、新しいスクショを ShotStore に入れる
final class ScreenshotWatcher {
    static let imageExts: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "tif", "gif", "pdf"]

    var onImport: (() -> Void)?

    private var source: DispatchSourceFileSystemObject?
    private var watchedPath: String?
    private var timer: Timer?
    private var pending: DispatchWorkItem?
    private let queue = DispatchQueue(label: "ShotLog.watcher")
    private let defaults = UserDefaults.standard
    private var seen: Set<String>
    /// これより前に撮られたスクショは取り込まない（初回起動時刻）
    private let since: Date

    init() {
        if let d = defaults.object(forKey: "since") as? Date {
            since = d
        } else {
            since = Date()
            defaults.set(since, forKey: "since")
        }
        seen = Set(defaults.stringArray(forKey: "seen") ?? [])
    }

    /// システム設定（⌘⇧5 → オプション → 保存先）で選ばれているフォルダ
    static func screenshotFolder() -> URL {
        let sc = UserDefaults(suiteName: "com.apple.screencapture")
        if let loc = sc?.string(forKey: "location"), !loc.isEmpty {
            let path = (loc as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }

    func start() {
        rewatch()
        // 保存先の変更や取りこぼしに備えて、ときどき見直す
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            self?.rewatch()
            self?.scheduleScan(delay: 0)
        }
        scheduleScan(delay: 0)
    }

    private func rewatch() {
        let path = Self.screenshotFolder().path
        if path == watchedPath, source != nil { return }
        source?.cancel()
        source = nil
        watchedPath = path
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: queue)
        src.setEventHandler { [weak self] in self?.scheduleScan(delay: 0.4) }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    private func scheduleScan(delay: Double) {
        queue.async { [weak self] in
            guard let self else { return }
            self.pending?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.scan() }
            self.pending = work
            self.queue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private static func isScreenCapture(_ url: URL) -> Bool {
        let n = getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0)
        return n > 0
    }

    /// 書き込み途中のファイルは読めないので、画像として最後まで読めるかを見る
    private static func isComplete(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == "pdf" { return true }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceGetStatus(src) == .statusComplete && CGImageSourceGetCount(src) > 0
    }

    private func scan() {
        guard let folder = watchedPath.map({ URL(fileURLWithPath: $0, isDirectory: true) }) else { return }
        let keys: [URLResourceKey] = [.creationDateKey, .contentModificationDateKey, .isRegularFileKey]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { NSLog("ShotLog: フォルダを読めません %@", folder.path); return }
        var imported = false
        for url in items where Self.imageExts.contains(url.pathExtension.lowercased()) {
            guard let rv = try? url.resourceValues(forKeys: Set(keys)), rv.isRegularFile == true else { continue }
            let created = rv.creationDate ?? rv.contentModificationDate ?? .distantPast
            guard created >= since else { continue }
            let key = url.path + "|" + String(Int(created.timeIntervalSince1970))
            guard !seen.contains(key), Self.isScreenCapture(url) else { continue }
            guard Self.isComplete(url) else { scheduleScan(delay: 1); continue }
            if ShotStore.shared.add(copyOf: url, date: created) {
                seen.insert(key)
                imported = true
            }
        }
        if imported {
            defaults.set(Array(seen.suffix(5000)), forKey: "seen")
            DispatchQueue.main.async { self.onImport?() }
        }
    }
}

/// 縮小画像のキャッシュ
final class ImageCache {
    static let shared = ImageCache()
    private let cache = NSCache<NSString, NSImage>()
    init() { cache.countLimit = 400 }

    func forget(_ url: URL) {
        for size in [ImageCache.thumb, ImageCache.full] {
            cache.removeObject(forKey: "\(size)|\(url.path)" as NSString)
        }
    }

    static let thumb = 360
    static let full = 2800

    func cached(_ url: URL, maxPixel: Int) -> NSImage? {
        cache.object(forKey: "\(maxPixel)|\(url.path)" as NSString)
    }

    func load(_ url: URL, maxPixel: Int) async -> NSImage? {
        let key = "\(maxPixel)|\(url.path)" as NSString
        if let img = cache.object(forKey: key) { return img }
        let img: NSImage? = await Task.detached(priority: .userInitiated) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return NSImage(contentsOf: url) }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
                return NSImage(contentsOf: url)
            }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }.value
        if let img { cache.setObject(img, forKey: key) }
        return img
    }
}
