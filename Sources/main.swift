// 起動処理・メニューバーのアイコン・透明な全画面ビューア
import AppKit
import ServiceManagement

import SwiftUI

/// 枠なしでもキー入力を受け取れるパネル
final class FlowPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private let watcher = ScreenshotWatcher()
    private var panel: FlowPanel?
    private let model = FlowModel()
    private var monitors: [Any] = []
    private var snapTimer: Timer?
    private var zoomSwipe = 0.0          // 拡大中のスワイプ量
    private var zoomSwipeUsed = false    // このスワイプでもう1枚進んだか
    private var flashTimer: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        setIcon(flash: false)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked(_:))
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        watcher.onImport = { [weak self] in self?.setIcon(flash: true) }
        watcher.start()

        // アップデートの自動確認（起動の少しあと、その後は1時間ごとに「1日たったか」を見る）
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { Updater.checkIfDue() }
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in Updater.checkIfDue() }
        Updater.runTestHooks()

        // 拡大表示でコピーしたあとにビューアを閉じる
        model.closeViewer = { [weak self] in self?.closeFlow() }

        // ショートカットキー：押すたびに開く／閉じる
        HotKeyCenter.shared.action = { [weak self] in
            guard let self else { return }
            if self.panel?.isVisible == true { self.closeFlow() } else { self.openFlow() }
        }
        HotKeyCenter.shared.apply()

        // 開発用: SHOTDECK_SETTINGS=<ファイル> で設定画面を開いて画像に書き出して終了する
        if let out = ProcessInfo.processInfo.environment["SHOTDECK_SETTINGS"] {
            openSettings()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-o", "-l\(self.settingsWindow?.windowNumber ?? 0)", out]
                NSLog("ShotLog: settings visible=%d level=%d", self.settingsWindow?.isVisible == true ? 1 : 0, self.settingsWindow?.level.rawValue ?? -1)
                try? p.run(); p.waitUntilExit()
                NSApp.terminate(nil)
            }
        }

        // 開発用: SHOTDECK_SNAPSHOT=<フォルダ> で起動すると、ビューアを開いて画像に書き出して終了する
        if let dir = ProcessInfo.processInfo.environment["SHOTDECK_SNAPSHOT"] { snapshot(to: URL(fileURLWithPath: dir)) }
    }

    // MARK: メニューバーのアイコン

    private func setIcon(flash: Bool) {
        statusItem.button?.image = MenuIcon.image(lit: flash)   // 取り込んだ瞬間はスマホの画面が光る
        if flash {
            flashTimer?.invalidate()
            flashTimer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: false) { [weak self] _ in
                self?.setIcon(flash: false)
            }
        }
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        let ev = NSApp.currentEvent
        if ev?.type == .rightMouseUp || ev?.modifierFlags.contains(.control) == true {
            showMenu()
            return
        }
        if panel?.isVisible == true { closeFlow() } else { openFlow() }
    }

    private func buildMenu() -> NSMenu {
        let m = NSMenu()
        let open = NSMenuItem(title: "ビューアを開く", action: #selector(openFlow), keyEquivalent: "")
        if let hk = HotKeySpec.load() { open.title += "　（\(hk.display)）" }
        m.addItem(open)
        let vertical = NSMenuItem(title: "縦に並べる", action: #selector(toggleVertical), keyEquivalent: "")
        vertical.state = UserDefaults.standard.bool(forKey: kVertical) ? .on : .off
        m.addItem(vertical)
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: "保存フォルダを開く", action: #selector(openStoreFolder), keyEquivalent: ""))
        m.addItem(NSMenuItem(title: "アップデートを確認…", action: #selector(checkUpdates), keyEquivalent: ""))
        m.addItem(NSMenuItem(title: "設定…", action: #selector(openSettings), keyEquivalent: ","))
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: "ShotLog を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        for item in m.items where item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
        return m
    }

    private func showMenu() {
        guard let button = statusItem.button else { return }
        closeFlow()
        statusItem.menu = buildMenu()
        button.performClick(nil)   // メニューを出す
        statusItem.menu = nil      // 左クリックはビューアに戻す
    }

    @objc private func toggleVertical() {
        let d = UserDefaults.standard
        d.set(!d.bool(forKey: kVertical), forKey: kVertical)
    }

    @objc private func openStoreFolder() { NSWorkspace.shared.open(ShotStore.shared.dir) }
    @objc private func checkUpdates() { Updater.check(userInitiated: true) }

    // MARK: 設定画面

    private var settingsWindow: NSWindow?

    @objc private func openSettings() {
        closeFlow()
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            w.title = "ShotLog の設定"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            settingsWindow = w
        }
        // Dock に出ないアプリのままだと、ほかのアプリの後ろに開いてしまうことがある。
        // 設定画面を出している間だけ普通のアプリにして、確実に前に出す
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        settingsWindow?.level = .floating          // 開いた直後は必ず見えるように最前面へ（選ばれたら普通に戻る）
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.orderFrontRegardless()
    }

    /// 設定画面をクリックして選んだら、普通の重なり順に戻す
    func windowDidBecomeKey(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w === settingsWindow else { return }
        w.level = .normal
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === settingsWindow else { return }
        NSApp.setActivationPolicy(.accessory)   // Dock からアイコンを消す
    }

    // MARK: ビューア（透明な全画面パネル）

    @objc private func openFlow() {
        // マウスのある画面いっぱい（メニューバーは残す）
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let frame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)

        if panel == nil {
            let p = FlowPanel(contentRect: frame, styleMask: [.borderless, .fullSizeContentView],
                              backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isReleasedWhenClosed = false
            p.delegate = self
            let host = NSHostingView(rootView: FlowView(model: model, close: { [weak self] in self?.closeFlow() }))
            host.layer?.backgroundColor = .clear
            p.contentView = host
            panel = p
        }
        guard let panel else { return }
        panel.setFrame(frame, display: false)
        model.position = 0   // いちばん新しい1枚から
        model.zoomed = nil
        installMonitors()
        panel.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 }
    }

    private func closeFlow() {
        guard let panel, panel.isVisible else { return }
        removeMonitors()
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.14; panel.animator().alphaValue = 0 },
                                             completionHandler: { panel.orderOut(nil) })
    }

    /// ほかのアプリをクリックしたら閉じる
    func windowDidResignKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === panel else { return }
        DispatchQueue.main.async { [weak self] in
            if NSApp.keyWindow == nil || !NSApp.isActive { self?.closeFlow() }
        }
    }

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] ev in
            guard let self, ev.window === self.panel else { return ev }
            return self.handleKey(ev) ? nil : ev
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] ev in
            guard let self, ev.window === self.panel else { return ev }
            self.handleScroll(ev)
            return nil
        }) { monitors.append(m) }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    /// トラックパッドは指に合わせて流し、離したら一番近い1枚に止める。マウスホイールは1目盛り1枚
    private func handleScroll(_ ev: NSEvent) {
        let dx = ev.scrollingDeltaX, dy = ev.scrollingDeltaY
        let delta = -(abs(dx) > abs(dy) ? dx : dy)
        if ev.phase == .began { zoomSwipe = 0; zoomSwipeUsed = false }   // 新しいスワイプの始まり
        if delta == 0 { return }
        if model.zoomed != nil {
            // 拡大中：トラックパッドは1スワイプで1枚（慣性では進まない）、ホイールは1目盛りで1枚
            if ev.hasPreciseScrollingDeltas {
                guard !zoomSwipeUsed, ev.momentumPhase == [] else { return }
                zoomSwipe += Double(delta)
                if abs(zoomSwipe) >= 50 { model.zoomStep(zoomSwipe > 0 ? 1 : -1); zoomSwipeUsed = true }
            } else {
                model.zoomStep(delta > 0 ? 1 : -1)
            }
            return
        }
        if ev.hasPreciseScrollingDeltas {
            model.drag(by: Double(delta) / 110)
            snapTimer?.invalidate()
            snapTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in
                self?.model.snap()
            }
        } else {
            model.step(delta > 0 ? 1 : -1)
        }
    }

    /// ←→↑↓・スペース・J/K でめくる、V で縦横、Esc で閉じる
    private func handleKey(_ ev: NSEvent) -> Bool {
        let m = model
        let cmd = ev.modifierFlags.contains(.command)
        if m.zoomed != nil {
            switch ev.keyCode {
            case 53, 49: m.zoom(nil); return true                              // Esc・Space：カバーフローに戻る
            case 124, 125, 121: m.zoomStep(1); return true                     // → ↓：次
            case 123, 126, 116: m.zoomStep(-1); return true                    // ← ↑：前
            default: break
            }
        }
        switch (ev.keyCode, ev.charactersIgnoringModifiers?.lowercased() ?? "") {
        case (125, _), (124, _), (121, _), (_, "j"): m.step(1)                  // ↓ → PageDown
        case (126, _), (123, _), (116, _), (_, "k"): m.step(-1)                 // ↑ ← PageUp
        case (49, _): if let s = m.centerShot { m.zoom(s) }                    // Space：拡大
        case (115, _): m.go(to: 0)                                              // Home（最新）
        case (119, _): m.go(to: m.count - 1)                                    // End（最古）
        case (53, _): closeFlow()                                               // Esc
        case (36, _), (76, _):                                                  // Return：プレビューで開く
            if let s = m.centerShot { NSWorkspace.shared.open(s.url) }
        case (_, "v") where !cmd: toggleVertical()
        case (_, "c") where cmd:
            if let z = m.zoomed { m.copyAndClose(z) }                        // 拡大中はコピーして閉じる
            else if let s = m.centerShot { ShotStore.shared.copyToPasteboard(s) }
        case (51, _), (117, _):                                                 // Delete
            if let s = m.centerShot {
                let i = m.centerIndex
                m.zoomed = nil
                ShotStore.shared.remove(s)
                m.position = Double(min(i, max(m.count - 1, 0)))
            }
        case (_, "w") where cmd: closeFlow()
        default: return false
        }
        return true
    }

    // MARK: 開発用

    private func snapshot(to dir: URL) {
        // 撮影（screencapture）は少し遅れて動くので、場面ごとに十分待つ
        let d = UserDefaults.standard
        let was = d.bool(forKey: kVertical)
        let mid = min(2, Double(max(model.count - 1, 0)))
        let steps: [(String, () -> Void)] = [
            ("flow-horizontal.png", { d.set(false, forKey: kVertical); self.model.position = mid }),
            ("flow-horizontal-mid.png", { self.model.position = mid + 0.5 }),
            ("flow-vertical.png", { d.set(true, forKey: kVertical); self.model.position = mid }),
            ("flow-zoom.png", { self.model.zoom(self.model.centerShot) }),
        ]
        openFlow()
        func run(_ i: Int) {
            guard i < steps.count else { d.set(was, forKey: kVertical); NSApp.terminate(nil); return }
            steps[i].1()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-o", "-l\(self.panel?.windowNumber ?? 0)", dir.appendingPathComponent(steps[i].0).path]
                try? p.run()
                p.waitUntilExit()
                run(i + 1)
            }
        }
        run(0)
    }
}

// 前の名前（ShotDeck）の設定を、初めて起動したときに一度だけ引き継ぐ
if UserDefaults.standard.object(forKey: "since") == nil,
   let old = UserDefaults(suiteName: "io.github.goldxegg.ShotDeck") {
    for key in ["since", "seen", "hotkey", kVertical, "dim", "zoomDim"] {
        if let v = old.object(forKey: key) { UserDefaults.standard.set(v, forKey: key) }
    }
}

// ShotLog --login on/off ：ログイン時に起動の登録だけして終わる（設定画面のスイッチと同じ）
if let i = CommandLine.arguments.firstIndex(of: "--login"), i + 1 < CommandLine.arguments.count {
    let svc = SMAppService.mainApp
    do {
        if CommandLine.arguments[i + 1] == "on" { try svc.register() } else { try svc.unregister() }
    } catch {
        print("失敗: \(error.localizedDescription)")
    }
    let names: [SMAppService.Status: String] = [.enabled: "オン", .notRegistered: "オフ", .requiresApproval: "システム設定での許可待ち", .notFound: "見つからない"]
    print("ログイン時に起動: \(names[svc.status] ?? "不明")")
    exit(0)
}

UserDefaults.standard.register(defaults: [kVertical: false, Updater.kAuto: true])
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
