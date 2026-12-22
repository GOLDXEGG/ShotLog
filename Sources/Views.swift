// 画面：メニューバーから開く、カバーフロー風のビューア
import AppKit
import SwiftUI

/// 縦に流すか横に流すか
let kVertical = "vertical"

struct AsyncShotImage: View {
    let url: URL
    let maxPixel: Int
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Color.white.opacity(0.08)
            }
        }
        .task(id: url) {
            image = ImageCache.shared.cached(url, maxPixel: maxPixel)
            if image == nil { image = await ImageCache.shared.load(url, maxPixel: maxPixel) }
        }
    }
}

// MARK: - 位置の管理

final class FlowModel: ObservableObject {
    /// 真ん中にある1枚の番号（スクロール中は小数）
    @Published var position: Double = 0
    let store = ShotStore.shared

    var count: Int { store.shots.count }
    var centerIndex: Int { min(max(Int(position.rounded()), 0), max(count - 1, 0)) }
    var centerShot: Shot? { count > 0 ? store.shots[centerIndex] : nil }

    func go(to i: Int) {
        guard count > 0 else { return }
        let n = min(max(i, 0), count - 1)
        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { position = Double(n) }
    }

    func step(_ d: Int) { go(to: centerIndex + d) }

    /// スクロール中は指に合わせて動かす（端は少しだけはみ出せる）
    func drag(by delta: Double) {
        guard count > 0 else { return }
        position = min(max(position + delta, -0.4), Double(count - 1) + 0.4)
    }

    func snap() { go(to: centerIndex) }

    /// 拡大表示中の1枚（nil ならカバーフロー）
    @Published var zoomed: Shot?

    /// コピーボタンを押した直後（「コピーしました」を見せる）
    @Published var copied = false
    /// ビューアを閉じる処理（AppDelegate が入れる）
    var closeViewer: () -> Void = {}

    /// コピーして、少しだけ「コピーしました」を見せてからビューアを閉じる
    func copyAndClose(_ shot: Shot) {
        guard !copied else { return }
        store.copyToPasteboard(shot)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            self.closeViewer()
            self.copied = false
        }
    }

    func zoom(_ shot: Shot?) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { zoomed = shot }
    }

    /// 拡大中に前後の1枚へ
    func zoomStep(_ d: Int) {
        guard count > 0 else { return }
        let n = min(max(centerIndex + d, 0), count - 1)
        position = Double(n)
        withAnimation(.easeOut(duration: 0.18)) { zoomed = store.shots[n] }
    }
}

// MARK: - カバーフロー

struct FlowView: View {
    @ObservedObject var model: FlowModel
    @ObservedObject var store = ShotStore.shared
    @AppStorage(kVertical) private var vertical = false
    @AppStorage(kDim) private var dim = 0.5
    @AppStorage(kZoomDim) private var zoomDim = 0.55
    var close: () -> Void

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "yyyy年M月d日 (E)  H:mm:ss"
        return f
    }()

    var body: some View {
        GeometryReader { geo in
            let card = cardSize(geo.size)
            ZStack {
                // 後ろが透けて見える暗幕（カードウインドウ風）。クリックで閉じる
                Color.black.opacity(dim)
                    .contentShape(Rectangle())
                    .onTapGesture { close() }

                if store.shots.isEmpty {
                    emptyView
                } else {
                    flow(card: card)
                        .offset(vertical ? .zero : CGSize(width: 0, height: -card * 0.12))
                    caption
                        // 横: 映り込みの下　縦: 真ん中の1枚の右
                        .offset(x: vertical ? card * 0.5 + 170 : 0, y: vertical ? 0 : card * 0.5 + card * 0.35 - card * 0.12 + 34)
                        .allowsHitTesting(false)
                }
                controls
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 28)

                if let z = model.zoomed {
                    zoomView(z, size: geo.size)
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                        .zIndex(10)
                }
            }
        }
    }

    /// 拡大表示。画像以外のところを押すとカバーフローに戻る
    private func zoomView(_ shot: Shot, size: CGSize) -> some View {
        ZStack {
            Color.black.opacity(zoomDim)
                .contentShape(Rectangle())
                .onTapGesture { model.zoom(nil) }
            VStack(spacing: 18) {
                AsyncShotImage(url: shot.url, maxPixel: ImageCache.full)
                    .frame(maxWidth: size.width - 120, maxHeight: size.height - 190)
                    .shadow(color: .black.opacity(0.6), radius: 24, y: 8)
                    // 画像の上のクリックでは戻らない。ドラッグでほかのアプリへ渡せる
                    .overlay(DragOutView(shot: shot, onDropped: close, menu: {
                        let m = NSMenu()
                        m.addItem(MenuAction.item("プレビューで開く") { NSWorkspace.shared.open(shot.url) })
                        m.addItem(MenuAction.item("コピー") { model.copyAndClose(shot) })
                        m.addItem(MenuAction.item("Finder で表示") { store.reveal(shot) })
                        return m
                    }))
                    .help("ドラッグでほかのアプリに渡せます")
                    .id(shot.id)

                // コピーしたらビューアを閉じる
                Button { model.copyAndClose(shot) } label: {
                    Label(model.copied ? "コピーしました" : "コピー",
                          systemImage: model.copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 9)
                        .background(model.copied ? Color.green.opacity(0.85) : Color.white.opacity(0.18), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.3), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("クリップボードにコピーして閉じる（⌘C）")
                .animation(.easeOut(duration: 0.15), value: model.copied)
            }
        }
    }

    private func cardSize(_ s: CGSize) -> CGFloat {
        vertical ? min(s.height * 0.36, s.width * 0.42) : min(s.height * 0.52, s.width * 0.34)
    }

    // MARK: 並べ方

    private func flow(card: CGFloat) -> some View {
        let first = max(0, Int(model.position.rounded(.down)) - 7)
        let last = min(store.shots.count - 1, Int(model.position.rounded(.up)) + 7)
        let visible = first <= last ? Array(store.shots[first...last].enumerated()).map { ($0.offset + first, $0.element) } : []
        return ZStack {
            ForEach(visible, id: \.1.id) { i, shot in
                cover(shot, index: i, card: card)
            }
        }
    }

    private func cover(_ shot: Shot, index i: Int, card: CGFloat) -> some View {
        let d = Double(i) - model.position          // 真ん中からのずれ（負＝手前側）
        let a = abs(d)
        let near = min(a, 1)
        // 真ん中の1枚から隣までは大きく離し、その先は詰めて重ねる
        let gap1 = card * (vertical ? 0.66 : 0.78), gap2 = card * (vertical ? 0.13 : 0.2)
        let dist = a <= 1 ? a * gap1 : gap1 + (a - 1) * gap2
        let shift = CGFloat(d < 0 ? -dist : dist)
        let angle = -(d < 0 ? -near : near) * (vertical ? 58 : 68)
        let scale = 1 - 0.18 * near
        let fade = a > 6 ? max(0, 1 - (a - 6)) : 1

        return CoverCard(shot: shot, card: card, vertical: vertical)
            .scaleEffect(scale)
            .rotation3DEffect(.degrees(angle),
                              axis: vertical ? (x: -1, y: 0, z: 0) : (x: 0, y: 1, z: 0),
                              anchor: .center, perspective: 0.45)
            .offset(x: vertical ? 0 : shift, y: vertical ? shift : 0)
            .zIndex(-a)
            .opacity(fade)
            // 真ん中の1枚は拡大、ほかは真ん中へ寄せる
            .onTapGesture { if i == model.centerIndex { model.zoom(shot) } else { model.go(to: i) } }
            .contextMenu {
                Button("プレビューで開く") { NSWorkspace.shared.open(shot.url) }
                Button("コピー") { store.copyToPasteboard(shot) }
                Button("Finder で表示") { store.reveal(shot) }
                Divider()
                Button("履歴から削除") { remove(shot) }
            }
    }

    // MARK: 文字・ボタン

    private var caption: some View {
        VStack(spacing: 4) {
            if let s = model.centerShot {
                Text(Self.fmt.string(from: s.date))
                    .font(.system(size: 15, weight: .semibold))
                Text("\(model.centerIndex + 1) / \(store.shots.count)")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .opacity(0.75)
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.8), radius: 4)
        .frame(width: 260)
    }

    private var controls: some View {
        HStack(spacing: 14) {
            Button { vertical.toggle() } label: {
                Image(systemName: vertical ? "arrow.left.arrow.right" : "arrow.up.arrow.down")
            }
            .help(vertical ? "横に並べる（V）" : "縦に並べる（V）")

            if store.shots.count > 1 {
                Slider(value: Binding(
                    get: { min(max(model.position, 0), Double(store.shots.count - 1)) },
                    set: { model.position = $0 }),
                       in: 0...Double(store.shots.count - 1),
                       onEditingChanged: { editing in if !editing { model.snap() } })
                    .frame(width: 260)
                    .controlSize(.small)
            }

            Button { close() } label: { Image(systemName: "xmark") }
                .help("閉じる（Esc）")
        }
        .buttonStyle(.borderless)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
    }

    private var emptyView: some View {
        VStack(spacing: 10) {
            Image(systemName: "camera.viewfinder").font(.system(size: 54))
            Text("まだスクショがありません").font(.title3.bold())
            Text("⌘⇧3 / ⌘⇧4 / ⌘⇧5 で撮ると、ここに自動でたまります").font(.callout).opacity(0.8)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.8), radius: 6)
        .allowsHitTesting(false)
    }

    func remove(_ shot: Shot) {
        let i = store.shots.firstIndex(of: shot) ?? 0
        store.remove(shot)
        model.position = Double(min(i, max(store.shots.count - 1, 0)))
    }
}

/// 1枚分。横に流すときは床に映り込みを付ける
struct CoverCard: View {
    let shot: Shot
    let card: CGFloat
    let vertical: Bool

    var body: some View {
        VStack(spacing: 2) {
            AsyncShotImage(url: shot.url, maxPixel: 1600)
                .frame(width: card, height: card, alignment: vertical ? .center : .bottom)
                .shadow(color: .black.opacity(0.55), radius: 14, y: 6)
            if !vertical {
                // 映り込み
                AsyncShotImage(url: shot.url, maxPixel: 1600)
                    .frame(width: card, height: card, alignment: .bottom)
                    .scaleEffect(x: 1, y: -1)
                    .frame(height: card * 0.35, alignment: .top)
                    .clipped()
                    .mask(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                    .allowsHitTesting(false)
            }
        }
        .frame(height: vertical ? card : card * 1.35 + 2, alignment: .top)
        .offset(y: vertical ? 0 : card * 0.175)
        .contentShape(Rectangle())
    }
}

// MARK: - 拡大した画像をほかのアプリへドラッグ

/// 画像の上に重ねる透明なビュー。ドラッグするとファイル（コピー）を渡す。
/// ビューアは画面全体を覆っているので、ドラッグ中は見えなくしてクリックを通し、後ろのアプリに落とせるようにする
struct DragOutView: NSViewRepresentable {
    let shot: Shot
    var onDropped: () -> Void
    var menu: () -> NSMenu

    func makeNSView(context: Context) -> DragOutNSView { DragOutNSView() }
    func updateNSView(_ v: DragOutNSView, context: Context) {
        v.shot = shot
        v.onDropped = onDropped
        v.makeMenu = menu
    }
}

final class DragOutNSView: NSView, NSDraggingSource {
    var shot: Shot?
    var onDropped: () -> Void = {}
    var makeMenu: () -> NSMenu = { NSMenu() }
    private var downAt: NSPoint?

    override func mouseDown(with event: NSEvent) { downAt = convert(event.locationInWindow, from: nil) }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downAt, let shot else { return }
        let p = convert(event.locationInWindow, from: nil)
        guard hypot(p.x - start.x, p.y - start.y) > 4 else { return }
        downAt = nil

        let item = NSDraggingItem(pasteboardWriter: shot.url as NSURL)
        // 指の下に小さな縮小画像を出す
        let preview = ImageCache.shared.cached(shot.url, maxPixel: ImageCache.full)
            ?? NSImage(contentsOf: shot.url) ?? NSImage()
        let w: CGFloat = 220
        let h = preview.size.width > 0 ? w * preview.size.height / preview.size.width : w
        item.setDraggingFrame(NSRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), contents: preview)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) { downAt = nil }

    override func menu(for event: NSEvent) -> NSMenu? { makeMenu() }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        guard let w = window else { return }
        w.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; w.animator().alphaValue = 0 }
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard let w = window else { return }
        w.ignoresMouseEvents = false
        if operation.isEmpty {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; w.animator().alphaValue = 1 }   // やめたら戻す
        } else {
            onDropped()   // 渡せたらビューアを閉じる
        }
    }
}

/// メニューの項目を閉じ込めて呼ぶための入れ物
final class MenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }

    static func item(_ title: String, _ run: @escaping () -> Void) -> NSMenuItem {
        let a = MenuAction(run)
        let i = NSMenuItem(title: title, action: #selector(fire), keyEquivalent: "")
        i.target = a
        i.representedObject = a   // 消えないように持たせておく
        return i
    }
}
