// アプリのアイコン（1024px の PNG）を描く
//   swiftc scripts/make-icon.swift -o build/make-icon && build/make-icon assets/icon.png
import AppKit

let S: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
// 上が 0 の座標で描く
ctx.translateBy(x: 0, y: S)
ctx.scaleBy(x: 1, y: -1)

let space = CGColorSpaceCreateDeviceRGB()
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}
func linear(_ colors: [CGColor], from a: CGPoint, to b: CGPoint) {
    let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
    ctx.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
func quad(_ p: [CGPoint]) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: p)
    path.closeSubpath()
    return path
}

// MARK: 土台（macOS の角丸）
let inset: CGFloat = 100
let body = CGRect(x: inset, y: inset, width: S - inset * 2, height: S - inset * 2)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: rgb(0x000000, 0.45))
ctx.addPath(bodyPath); ctx.setFillColor(rgb(0x14163A)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
linear([rgb(0x3A3F9E), rgb(0x1B1D52), rgb(0x0B0C22)], from: CGPoint(x: 0, y: body.minY), to: CGPoint(x: 0, y: body.maxY))
// 真ん中のほのかな光
let glow = CGGradient(colorsSpace: space, colors: [rgb(0x8FA8FF, 0.35), rgb(0x8FA8FF, 0)] as CFArray, locations: nil)!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 470), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 470), endRadius: 380, options: [])

// MARK: カード
let base: CGFloat = 640          // 床の高さ（カードの下端）

/// 1枚のカード。左右のカードは台形（奥に傾いている）
struct Card {
    var pts: [CGPoint]           // 左上・右上・右下・左下
    var colors: [CGColor]
    var front = false
}

func drawCardFace(_ c: Card) {
    let path = quad(c.pts)
    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    let minY = c.pts.map(\.y).min()!, maxY = c.pts.map(\.y).max()!
    linear(c.colors, from: CGPoint(x: 0, y: minY), to: CGPoint(x: 0, y: maxY))
    ctx.restoreGState()
    ctx.addPath(path); ctx.setStrokeColor(rgb(0xFFFFFF, 0.35)); ctx.setLineWidth(3); ctx.strokePath()
}

/// 真ん中の1枚：スクショ風（窓のバーと、撮影枠のカギ括弧）
func drawFront(_ r: CGRect) {
    let path = CGPath(roundedRect: r, cornerWidth: 26, cornerHeight: 26, transform: nil)
    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    linear([rgb(0x7FD3FF), rgb(0x3F7BFF), rgb(0x6A3DF0)], from: CGPoint(x: r.minX, y: r.minY), to: CGPoint(x: r.maxX, y: r.maxY))
    // 山の形（スクショの中身っぽく）
    let hill = CGMutablePath()
    hill.move(to: CGPoint(x: r.minX, y: r.maxY))
    hill.addLine(to: CGPoint(x: r.minX, y: r.maxY - 70))
    hill.addLine(to: CGPoint(x: r.minX + 120, y: r.maxY - 150))
    hill.addLine(to: CGPoint(x: r.minX + 200, y: r.maxY - 95))
    hill.addLine(to: CGPoint(x: r.minX + 285, y: r.maxY - 175))
    hill.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 80))
    hill.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
    hill.closeSubpath()
    ctx.addPath(hill); ctx.setFillColor(rgb(0x1E2A78, 0.55)); ctx.fillPath()
    // 太陽
    ctx.setFillColor(rgb(0xFFE07A, 0.95))
    ctx.fillEllipse(in: CGRect(x: r.maxX - 120, y: r.minY + 92, width: 58, height: 58))
    // 窓のバー
    ctx.setFillColor(rgb(0xFFFFFF, 0.92))
    ctx.fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: 46))
    for (i, col) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
        ctx.setFillColor(rgb(UInt32(col)))
        ctx.fillEllipse(in: CGRect(x: r.minX + 22 + CGFloat(i) * 30, y: r.minY + 14, width: 18, height: 18))
    }
    ctx.restoreGState()
    ctx.addPath(path); ctx.setStrokeColor(rgb(0xFFFFFF, 0.9)); ctx.setLineWidth(5); ctx.strokePath()

    // 撮影枠（四隅のカギ括弧）
    let f = r.insetBy(dx: 34, dy: 34).offsetBy(dx: 0, dy: 22).insetBy(dx: 0, dy: 11)
    let l: CGFloat = 52
    ctx.setStrokeColor(rgb(0xFFFFFF)); ctx.setLineWidth(11); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    for (cx, cy, sx, sy) in [(f.minX, f.minY, 1.0, 1.0), (f.maxX, f.minY, -1.0, 1.0),
                             (f.minX, f.maxY, 1.0, -1.0), (f.maxX, f.maxY, -1.0, -1.0)] {
        ctx.move(to: CGPoint(x: cx, y: cy + sy * l))
        ctx.addLine(to: CGPoint(x: cx, y: cy))
        ctx.addLine(to: CGPoint(x: cx + sx * l, y: cy))
        ctx.strokePath()
    }
}

// 奥のカードから順に描く
let farL = Card(pts: [CGPoint(x: 168, y: 368), CGPoint(x: 236, y: 400), CGPoint(x: 236, y: 610), CGPoint(x: 168, y: base)],
                colors: [rgb(0x5C64C8), rgb(0x2E3384)])
let farR = Card(pts: [CGPoint(x: 788, y: 400), CGPoint(x: 856, y: 368), CGPoint(x: 856, y: base), CGPoint(x: 788, y: 610)],
                colors: [rgb(0x5C64C8), rgb(0x2E3384)])
let nearL = Card(pts: [CGPoint(x: 214, y: 330), CGPoint(x: 352, y: 382), CGPoint(x: 352, y: 600), CGPoint(x: 214, y: base)],
                 colors: [rgb(0xA6B4FF), rgb(0x5865D8)])
let nearR = Card(pts: [CGPoint(x: 672, y: 382), CGPoint(x: 810, y: 330), CGPoint(x: 810, y: base), CGPoint(x: 672, y: 600)],
                 colors: [rgb(0xFFB3E0), rgb(0xB65AD8)])
let front = CGRect(x: 322, y: 330, width: 380, height: base - 330)

func drawAll() {
    for c in [farL, farR, nearL, nearR] { drawCardFace(c) }
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 28, color: rgb(0x000000, 0.55))
    ctx.addPath(CGPath(roundedRect: front, cornerWidth: 26, cornerHeight: 26, transform: nil))
    ctx.setFillColor(rgb(0x3F7BFF)); ctx.fillPath()
    ctx.restoreGState()
    drawFront(front)
}

// MARK: 床の映り込み
ctx.saveGState()
ctx.clip(to: CGRect(x: 0, y: base + 6, width: S, height: S))
ctx.translateBy(x: 0, y: base * 2 + 12)
ctx.scaleBy(x: 1, y: -1)
ctx.setAlpha(0.28)
drawAll()
ctx.restoreGState()
// 映り込みを下に向かって消す
ctx.saveGState()
ctx.clip(to: CGRect(x: 0, y: base + 6, width: S, height: S))
linear([rgb(0x0B0C22, 0.1), rgb(0x0B0C22, 1)], from: CGPoint(x: 0, y: base), to: CGPoint(x: 0, y: base + 200))
ctx.restoreGState()

drawAll()

// 上のつや
ctx.saveGState()
let shine = CGMutablePath()
shine.addRect(CGRect(x: body.minX, y: body.minY, width: body.width, height: body.height * 0.45))
ctx.addPath(shine); ctx.clip()
linear([rgb(0xFFFFFF, 0.10), rgb(0xFFFFFF, 0)], from: CGPoint(x: 0, y: body.minY), to: CGPoint(x: 0, y: body.minY + body.height * 0.45))
ctx.restoreGState()

ctx.restoreGState()   // 土台のクリップ

// 縁取り
ctx.addPath(bodyPath); ctx.setStrokeColor(rgb(0xFFFFFF, 0.12)); ctx.setLineWidth(3); ctx.strokePath()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("OK: \(out)")
