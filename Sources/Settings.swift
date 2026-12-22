// 設定画面
import AppKit
import ServiceManagement
import SwiftUI

let kDim = "dim"          // ビューアの背景の暗さ（0〜0.9）
let kZoomDim = "zoomDim"  // 拡大したときに足す暗さ

struct SettingsView: View {
    @ObservedObject var store = ShotStore.shared
    @AppStorage(kVertical) private var vertical = false
    @AppStorage(kDim) private var dim = 0.5
    @AppStorage(kZoomDim) private var zoomDim = 0.55
    @AppStorage(Updater.kAuto) private var autoUpdate = true
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("ビューアを開く") {
                LabeledContent("ショートカット") {
                    HotKeyRecorder()
                }
                Text("どのアプリを使っていても、このキーでビューアが開きます（もう一度押すと閉じます）。メニューバーのアイコンをクリックしても開けます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("見た目") {
                Picker("並べ方", selection: $vertical) {
                    Label("横", systemImage: "arrow.left.arrow.right").tag(false)
                    Label("縦", systemImage: "arrow.up.arrow.down").tag(true)
                }
                .pickerStyle(.segmented)
                LabeledContent("背景の暗さ") {
                    HStack {
                        Slider(value: $dim, in: 0...0.9)
                        Text("\(Int(dim * 100))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                }
                LabeledContent("拡大したときの暗さ") {
                    HStack {
                        Slider(value: $zoomDim, in: 0...0.9)
                        Text("+\(Int(zoomDim * 100))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                }
            }

            Section("起動") {
                Toggle("ログイン時に起動", isOn: Binding(get: { login }, set: setLogin))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }

            Section("アップデート") {
                Toggle("アップデートを自動で確認する（1日1回）", isOn: $autoUpdate)
                LabeledContent("バージョン \(Updater.currentVersion)") {
                    Button("今すぐ確認") { Updater.check(userInitiated: true) }
                }
            }

            Section("保存") {
                LabeledContent("スクショの保存先") {
                    HStack {
                        Text(ScreenshotWatcher.screenshotFolder().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .lineLimit(1).truncationMode(.middle)
                        Button("開く") { NSWorkspace.shared.open(ScreenshotWatcher.screenshotFolder()) }
                    }
                }
                LabeledContent("ためたスクショ") {
                    HStack {
                        Text("\(store.shots.count)枚").monospacedDigit()
                        Button("開く") { NSWorkspace.shared.open(store.dir) }
                    }
                }
                HStack {
                    Spacer()
                    Button("履歴をすべて削除…", role: .destructive, action: confirmClear)
                        .disabled(store.shots.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "変更できませんでした: \(error.localizedDescription)（/Applications に置くと設定できます）"
        }
        login = SMAppService.mainApp.status == .enabled
    }

    private func confirmClear() {
        let a = NSAlert()
        a.messageText = "履歴のスクショ \(store.shots.count)枚をすべて削除しますか？"
        a.informativeText = "ゴミ箱に移します。デスクトップなどにある元のスクショは消えません。"
        a.addButton(withTitle: "削除")
        a.addButton(withTitle: "キャンセル")
        a.buttons[0].hasDestructiveAction = true
        if a.runModal() == .alertFirstButtonReturn {
            for s in store.shots { store.remove(s) }
        }
    }
}

/// クリックしてキーを押すと、そのキーをショートカットにする
struct HotKeyRecorder: View {
    @State private var spec = HotKeySpec.load()
    @State private var recording = false
    @State private var monitor: Any?
    @State private var failed = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                Text(recording ? "キーを押してください…" : (spec?.display ?? "なし"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .frame(minWidth: 130)
            }
            .buttonStyle(.bordered)
            .tint(recording ? .accentColor : nil)
            .help("クリックしてから、使いたいキーを押してください（Esc でやめる）")

            if spec != nil && !recording {
                Button { set(nil) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("ショートカットを使わない")
            }
            if spec != HotKeySpec.defaultSpec && !recording {
                Button("元に戻す") { set(HotKeySpec.defaultSpec) }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if failed {
                Text("このキーはほかのアプリが使っています")
                    .font(.caption2).foregroundStyle(.red)
                    .offset(y: 16)
            }
        }
        .onDisappear(perform: stop)
    }

    private func toggle() { recording ? stop() : start() }

    private func start() {
        recording = true
        failed = false
        HotKeyCenter.shared.paused = true   // 今のショートカットが反応しないように
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 && e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                stop()   // Esc だけならやめる
                return nil
            }
            if let s = HotKeySpec(event: e) {
                stop()   // 先に止めてから登録する（止めている間は登録されないため）
                set(s)
            } else {
                NSSound.beep()   // 修飾キーが足りない
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        HotKeyCenter.shared.paused = false
    }

    private func set(_ s: HotKeySpec?) {
        spec = s
        HotKeySpec.save(s)
        failed = !HotKeyCenter.shared.apply()
    }
}
