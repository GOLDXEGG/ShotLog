// メニューバーのアイコン：アプリのアイコンの絵（カラー）をそのまま小さくしたもの
//   画像は build.sh が assets/icon.png から MenuIcon.png / MenuIcon@2x.png として作る
import AppKit

enum MenuIcon {
    private static let size = NSSize(width: 18, height: 18)

    private static let base: NSImage = {
        let img = NSImage(named: "MenuIcon")
            ?? NSImage(systemSymbolName: "photo.stack", accessibilityDescription: nil)!   // 画像が無いとき（開発中など）
        img.size = size
        return img
    }()

    /// lit: スクショを取り込んだ瞬間（絵が明るく光る）
    static func image(lit: Bool = false) -> NSImage {
        let img: NSImage
        if lit {
            img = NSImage(size: size, flipped: false) { r in
                base.draw(in: r)
                NSColor(white: 1, alpha: 0.45).set()
                r.fill(using: .sourceAtop)   // 絵のあるところだけ白く光らせる
                return true
            }
        } else {
            img = base
        }
        img.isTemplate = false   // カラーのまま出す
        img.accessibilityDescription = "ShotLog"
        return img
    }
}
