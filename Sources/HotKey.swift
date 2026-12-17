// どのアプリを使っていても効くショートカットキー（アクセシビリティの許可は不要）
import AppKit
import Carbon.HIToolbox

/// ショートカットの中身。keyCode は Carbon の仮想キーコード、modifiers は Carbon の修飾キー
struct HotKeySpec: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let defaultSpec = HotKeySpec(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(controlKey | optionKey))   // ⌃⌥S

    private static let defaultsKey = "hotkey"

    /// 保存しているショートカット。nil なら「なし」
    static func load() -> HotKeySpec? {
        let d = UserDefaults.standard
        guard let dict = d.dictionary(forKey: defaultsKey) else { return defaultSpec }
        if dict["none"] as? Bool == true { return nil }
        guard let k = dict["key"] as? Int, let m = dict["mods"] as? Int else { return defaultSpec }
        return HotKeySpec(keyCode: UInt32(k), modifiers: UInt32(m))
    }

    static func save(_ spec: HotKeySpec?) {
        let d = UserDefaults.standard
        if let spec {
            d.set(["key": Int(spec.keyCode), "mods": Int(spec.modifiers)], forKey: defaultsKey)
        } else {
            d.set(["none": true], forKey: defaultsKey)
        }
        NotificationCenter.default.post(name: .hotKeyChanged, object: nil)
    }

    /// キー入力から作る。修飾キーなしは F キーだけ認める
    init?(event: NSEvent) {
        let f = event.modifierFlags
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        let code = UInt32(event.keyCode)
        let isFKey = Self.fKeys[Int(code)] != nil
        if m == 0 && !isFKey { return nil }
        if m == UInt32(shiftKey) && !isFKey { return nil }   // ⇧だけだと文字入力とぶつかる
        self.init(keyCode: code, modifiers: m)
    }

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// 「⌃⌥S」のような表示
    var display: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + Self.keyName(Int(keyCode))
    }

    private static let fKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18",
        kVK_F19: "F19", kVK_F20: "F20",
    ]

    private static let special: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_JIS_Eisu: "英数", kVK_JIS_Kana: "かな",
    ]

    /// キーボード配列に合わせたキーの名前
    static func keyName(_ code: Int) -> String {
        if let f = fKeys[code] { return f }
        if let s = special[code] { return s }
        guard let src = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return "#\(code)" }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var len = 0
        let status = data.withUnsafeBytes { raw -> OSStatus in
            let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!
            return UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
        }
        guard status == noErr, len > 0 else { return "#\(code)" }
        return String(utf16CodeUnits: chars, count: len).uppercased()
    }
}

extension Notification.Name {
    static let hotKeyChanged = Notification.Name("ShotLog.hotKeyChanged")
}

/// ショートカットを OS に登録して、押されたら action を呼ぶ
final class HotKeyCenter {
    static let shared = HotKeyCenter()
    var action: () -> Void = {}
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    /// 設定画面でキーを記録している間は止めておく
    var paused = false { didSet { apply() } }

    private init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotKeyCenter.shared.action() }
            return noErr
        }, 1, &type, nil, &handler)
        NotificationCenter.default.addObserver(forName: .hotKeyChanged, object: nil, queue: .main) { _ in
            HotKeyCenter.shared.apply()
        }
    }

    /// 登録できなかった（ほかのアプリが使っている）ときは false
    @discardableResult
    func apply() -> Bool {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        guard !paused, let spec = HotKeySpec.load() else { return true }
        let id = EventHotKeyID(signature: OSType(0x5348_444B), id: 1)   // 'SHDK'
        let status = RegisterEventHotKey(spec.keyCode, spec.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status != noErr { NSLog("ShotLog: ショートカットを登録できませんでした (%d)", status) }
        return status == noErr
    }
}
