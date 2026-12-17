// 絵（白い背景の上に角丸の絵）から、背景を透明にした 1024px のアイコン PNG を作る
//   swiftc scripts/icon-from-image.swift -o build/icon-from-image
//   build/icon-from-image assets/icon-source.jpg assets/icon.png
import AppKit

let args = CommandLine.arguments
guard args.count > 2, let src = NSImage(contentsOfFile: args[1]),
      let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("使い方: icon-from-image <元の画像> <出力.png>"); exit(1)
}
let W = cg.width, H = cg.height
var px = [UInt8](repeating: 0, count: W * H * 4)
let cs = CGColorSpaceCreateDeviceRGB()
let info = CGImageAlphaInfo.premultipliedLast.rawValue
px.withUnsafeMutableBytes { buf in
    let c = CGContext(data: buf.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                      space: cs, bitmapInfo: info)!
    c.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
}

// 外側の白（つながっている部分だけ）を探す
func isPaper(_ i: Int) -> Bool {
    let r = Int(px[i * 4]), g = Int(px[i * 4 + 1]), b = Int(px[i * 4 + 2])
    return min(r, g, b) > 218 && max(r, g, b) - min(r, g, b) < 30
}
var outside = [Bool](repeating: false, count: W * H)
var stack: [Int] = []
for x in 0..<W { stack.append(x); stack.append((H - 1) * W + x) }
for y in 0..<H { stack.append(y * W); stack.append(y * W + W - 1) }
while let i = stack.popLast() {
    if outside[i] || !isPaper(i) { continue }
    outside[i] = true
    let x = i % W, y = i / W
    if x > 0 { stack.append(i - 1) }
    if x < W - 1 { stack.append(i + 1) }
    if y > 0 { stack.append(i - W) }
    if y < H - 1 { stack.append(i + W) }
}

// 縁をなめらかにする（残す部分＝1 をぼかして、外側に向かって薄くする）
var mask = outside.map { $0 ? 0.0 : 1.0 }
for _ in 0..<2 {
    var next = mask
    for y in 1..<(H - 1) {
        for x in 1..<(W - 1) {
            var s = 0.0
            for dy in -1...1 { for dx in -1...1 { s += mask[(y + dy) * W + x + dx] } }
            next[y * W + x] = s / 9
        }
    }
    mask = next
}
var minX = W, minY = H, maxX = 0, maxY = 0
for y in 0..<H {
    for x in 0..<W {
        let i = y * W + x
        let a = outside[i] ? mask[i] * 0.6 : min(1, mask[i] * 1.6)   // 内側はほぼそのまま、外側の白はほぼ消す
        let k = a
        px[i * 4] = UInt8(Double(px[i * 4]) * k)
        px[i * 4 + 1] = UInt8(Double(px[i * 4 + 1]) * k)
        px[i * 4 + 2] = UInt8(Double(px[i * 4 + 2]) * k)
        px[i * 4 + 3] = UInt8(255 * k)
        if !outside[i] { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
    }
}

let _ = px.withUnsafeMutableBytes { buf in
    CGContext(data: buf.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
              space: cs, bitmapInfo: info)!.makeImage()!
}

// macOS のアイコンの決まり：1024px の中の 824px の角丸（角の半径 185px）。
// この形どおりでないと、macOS 26 では灰色の台座に乗せられて小さく表示される。
// そこで、絵のふちの少し内側を切り出して角丸いっぱいに広げ、標準の角丸で切り抜く
let S = 1024
let out = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: info)!
out.interpolationQuality = .high
let trim = 6   // 手描きのふちのぼやけた部分は使わない
let crop = CGRect(x: minX + trim, y: minY + trim, width: maxX - minX + 1 - trim * 2, height: maxY - minY + 1 - trim * 2)
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
out.addPath(CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil))
out.clip()
out.draw(cg.cropping(to: crop)!, in: body)   // 元の絵（白い背景つき）から切り出す。角の外は角丸で落とす
let rep = NSBitmapImageRep(cgImage: out.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
print("OK: \(args[2])  切り出し \(Int(crop.width))x\(Int(crop.height)) → 824x824")
