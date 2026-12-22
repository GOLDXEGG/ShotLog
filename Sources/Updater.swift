// アップデート：GitHub のリリースに新しい版があれば、ダウンロードして入れ替える
//   ・最新リリースの番号（タグ v1.2.0 など）と、このアプリの CFBundleShortVersionString を比べる
//   ・リリースに添付された ShotLog の zip を落として展開し、
//     今のアプリと同じ開発者の証明書で署名されているかを確かめてから入れ替える
import AppKit
import Security

enum Updater {
    static let repo = "GOLDXEGG/ShotLog"
    static let kAuto = "autoCheckUpdates"      // 自動で確認する（1日1回）
    static let kLastCheck = "lastUpdateCheck"
    static let kSkip = "skipUpdateVersion"     // 「このバージョンはスキップ」

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    struct Release {
        let version: String
        let notes: String
        let page: URL
        let asset: URL?
    }

    enum UpdateError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let s) = self { return s }; return nil }
    }

    // MARK: 確認

    /// 最新リリース。リリースがまだ無ければ nil
    static func fetchLatest() async throws -> Release? {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("ShotLog-Updater", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard status == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let page = (json["html_url"] as? String).flatMap(URL.init(string:)) else {
            throw UpdateError.message("GitHub から情報を受け取れませんでした（\(status)）")
        }
        let assets = json["assets"] as? [[String: Any]] ?? []
        let zip = assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(".zip") == true }
        let asset = (zip?["browser_download_url"] as? String).flatMap(URL.init(string:))
        return Release(version: tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV")),
                       notes: (json["body"] as? String) ?? "", page: page, asset: asset)
    }

    /// "1.10.0" > "1.9.2" のように数字ごとに比べる
    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// 自動確認がオンで、前回から1日たっていれば確認する
    static func checkIfDue() {
        let d = UserDefaults.standard
        guard d.bool(forKey: kAuto) else { return }
        if let last = d.object(forKey: kLastCheck) as? Date, Date().timeIntervalSince(last) < 24 * 3600 { return }
        check(userInitiated: false)
    }

    /// userInitiated: メニューや設定から押したとき（「最新です」や失敗も知らせる）
    static func check(userInitiated: Bool) {
        Task { @MainActor in
            do {
                let latest = try await fetchLatest()
                UserDefaults.standard.set(Date(), forKey: kLastCheck)
                guard let latest, isNewer(latest.version, than: currentVersion) else {
                    if userInitiated { info("ShotLog は最新です", "今のバージョン: \(currentVersion)") }
                    return
                }
                if !userInitiated && UserDefaults.standard.string(forKey: kSkip) == latest.version { return }
                offer(latest)
            } catch {
                if userInitiated { info("アップデートを確認できませんでした", error.localizedDescription) }
            }
        }
    }

    // MARK: 知らせる

    @MainActor
    private static func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
    }

    @MainActor
    private static func info(_ title: String, _ text: String) {
        bringToFront()
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.window.level = .floating
        a.runModal()
    }

    @MainActor
    private static func offer(_ r: Release) {
        bringToFront()
        let a = NSAlert()
        a.messageText = "新しい ShotLog \(r.version) があります"
        var notes = r.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if notes.count > 600 { notes = String(notes.prefix(600)) + "…" }
        a.informativeText = "今のバージョン: \(currentVersion)" + (notes.isEmpty ? "" : "\n\n" + notes)
        let canInstall = r.asset != nil
        a.addButton(withTitle: canInstall ? "アップデート" : "リリースページを開く")
        a.addButton(withTitle: "あとで")
        a.addButton(withTitle: "このバージョンはスキップ")
        a.window.level = .floating
        switch a.runModal() {
        case .alertFirstButtonReturn:
            if canInstall { install(r) } else { NSWorkspace.shared.open(r.page) }
        case .alertThirdButtonReturn:
            UserDefaults.standard.set(r.version, forKey: kSkip)
        default: break
        }
    }

    // MARK: 入れ替え

    private static var progress: NSPanel?

    @MainActor
    private static func showProgress(_ text: String?) {
        progress?.orderOut(nil)
        progress = nil
        guard let text else { return }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 70), styleMask: [.titled, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.title = "ShotLog のアップデート"
        p.level = .floating
        let spin = NSProgressIndicator(frame: NSRect(x: 20, y: 24, width: 20, height: 20))
        spin.style = .spinning
        spin.startAnimation(nil)
        let label = NSTextField(labelWithString: text)
        label.frame = NSRect(x: 52, y: 25, width: 230, height: 18)
        p.contentView?.addSubview(spin)
        p.contentView?.addSubview(label)
        p.center()
        p.orderFrontRegardless()
        progress = p
    }

    @MainActor
    static func install(_ r: Release) {
        guard let asset = r.asset else { return }
        showProgress("ダウンロードしています…")
        Task {
            do {
                let newApp = try await download(asset, expecting: r.version)
                await MainActor.run { showProgress(nil) }
                try relaunch(replacingWith: newApp)
            } catch {
                await MainActor.run {
                    showProgress(nil)
                    let a = NSAlert()
                    a.messageText = "アップデートできませんでした"
                    a.informativeText = error.localizedDescription
                    a.addButton(withTitle: "OK")
                    a.addButton(withTitle: "リリースページを開く")
                    a.window.level = .floating
                    if a.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(r.page) }
                }
            }
        }
    }

    /// zip を落として展開し、中の ShotLog.app を確かめて返す
    static func download(_ url: URL, expecting version: String) async throws -> URL {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("ShotLog-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let (tmp, resp) = try await URLSession.shared.download(from: url)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: work)
            throw UpdateError.message("ダウンロードに失敗しました")
        }
        let zip = work.appendingPathComponent("update.zip")
        try FileManager.default.moveItem(at: tmp, to: zip)
        return try unpack(zip, in: work, expecting: version)
    }

    /// zip を展開して、中の ShotLog.app を確かめて返す
    static func unpack(_ zip: URL, in work: URL, expecting version: String) throws -> URL {
        do {
            let out = work.appendingPathComponent("out")
            try run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path])
            guard let app = findApp(in: out) else { throw UpdateError.message("zip の中に ShotLog.app が見つかりません") }
            try verify(app, expecting: version)
            return app
        } catch {
            try? FileManager.default.removeItem(at: work)   // 失敗したら一時フォルダを片づける
            throw error
        }
    }

    private static func findApp(in dir: URL) -> URL? {
        let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)
        while let u = e?.nextObject() as? URL {
            if u.pathExtension == "app" {
                e?.skipDescendants()
                if Bundle(url: u)?.bundleIdentifier == Bundle.main.bundleIdentifier { return u }
            }
        }
        return nil
    }

    /// 同じアプリ（バンドルID）で、新しいバージョンで、今のアプリと同じ開発者の署名があるか
    static func verify(_ app: URL, expecting version: String) throws {
        guard let b = Bundle(url: app), b.bundleIdentifier == Bundle.main.bundleIdentifier else {
            throw UpdateError.message("別のアプリが入っていました")
        }
        let v = b.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        guard isNewer(v, than: currentVersion) else {
            throw UpdateError.message("ダウンロードした版（\(v)）が今の版より新しくありません")
        }
        guard let team = selfTeamID() else {
            throw UpdateError.message("このアプリには開発者の署名がないため、自動では入れ替えられません。リリースページから入れてください。")
        }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else {
            throw UpdateError.message("ダウンロードしたアプリの署名を読めません")
        }
        // 同じチーム（開発者）の証明書で署名された、同じバンドルIDのアプリであること
        let reqText = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and identifier \"\(Bundle.main.bundleIdentifier!)\""
        var req: SecRequirement?
        guard SecRequirementCreateWithString(reqText as CFString, [], &req) == errSecSuccess else {
            throw UpdateError.message("署名の確認の準備に失敗しました")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        let status = SecStaticCodeCheckValidity(code, flags, req)
        guard status == errSecSuccess else {
            throw UpdateError.message("ダウンロードしたアプリの署名が、今のアプリの開発者と一致しません（\(status)）。安全のため入れ替えませんでした。")
        }
    }

    /// 今動いているアプリの署名のチームID（アドホック署名なら nil）
    static func selfTeamID() -> String? {
        var me: SecCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me else { return nil }
        var st: SecStaticCode?
        guard SecCodeCopyStaticCode(me, [], &st) == errSecSuccess, let st else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(st, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// このアプリが終わるのを待って入れ替え、新しい版を起動する小さなスクリプトを走らせて、自分は終わる
    static func relaunch(replacingWith newApp: URL) throws {
        let current = Bundle.main.bundleURL
        let parent = current.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            throw UpdateError.message("\(parent.path) に書き込めないため入れ替えられません")
        }
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = """
        while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done
        APP=\(q(current.path))
        NEW=\(q(newApp.path))
        rm -rf "$APP.old"
        if mv "$APP" "$APP.old" && ditto "$NEW" "$APP"; then
            rm -rf "$APP.old"
        else
            rm -rf "$APP"; mv "$APP.old" "$APP"
        fi
        xattr -dr com.apple.quarantine "$APP" 2>/dev/null
        open "$APP"
        rm -rf \(q(workDir(of: newApp).path))
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        if let log = ProcessInfo.processInfo.environment["SHOTLOG_UPDATE_LOG"] {   // 試験用
            FileManager.default.createFile(atPath: log, contents: nil)
            p.standardOutput = FileHandle(forWritingAtPath: log); p.standardError = p.standardOutput
            p.arguments = ["-xc", script]
        }
        try p.run()
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    @discardableResult
    private static func run(_ exe: String, _ args: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw UpdateError.message("\(exe) が失敗しました（\(p.terminationStatus)）") }
        return p.terminationStatus
    }

    /// 展開に使った一時フォルダ（ShotLog-update-…）
    private static func workDir(of app: URL) -> URL {
        var u = app
        while u.pathComponents.count > 1 {
            u = u.deletingLastPathComponent()
            if u.lastPathComponent.hasPrefix("ShotLog-update-") { return u }
        }
        return app.deletingLastPathComponent()
    }

    /// 試験用（環境変数から）：SHOTLOG_TEST_CHECK=1 で最新リリースを表示、
    /// SHOTLOG_TEST_UPDATE=<zip> でその zip を確かめて入れ替える
    static func runTestHooks() {
        let env = ProcessInfo.processInfo.environment
        if env["SHOTLOG_TEST_CHECK"] != nil {
            Task {
                do {
                    if let r = try await fetchLatest() {
                        print("TEST latest=\(r.version) newer=\(isNewer(r.version, than: currentVersion)) asset=\(r.asset?.absoluteString ?? "なし")")
                    } else { print("TEST latest=なし（リリースがまだ無い）") }
                } catch { print("TEST error=\(error.localizedDescription)") }
                fflush(stdout)
            }
        }
        if let zip = env["SHOTLOG_TEST_UPDATE"] {
            do {
                let work = FileManager.default.temporaryDirectory.appendingPathComponent("ShotLog-update-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                let app = try unpack(URL(fileURLWithPath: zip), in: work, expecting: "")
                print("TEST verify=OK team=\(selfTeamID() ?? "なし")"); fflush(stdout)
                try relaunch(replacingWith: app)
            } catch { print("TEST verify=NG \(error.localizedDescription)"); fflush(stdout) }
        }
    }
}
