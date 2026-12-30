// Dessine l'icône : une maison dont la fenêtre éclaire la nuit. `swift tools/icon.swift <dossier .appiconset>`
import AppKit
func draw(_ px: Int, mac: Bool) -> Data {
    let s = CGFloat(px), c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: mac ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)!
    func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    let k = mac ? s * 0.804 : s, o = (s - k) / 2
    c.translateBy(x: o, y: o)
    if mac { c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: k, height: k), cornerWidth: k * 0.225, cornerHeight: k * 0.225, transform: nil)); c.clip() }
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    c.drawLinearGradient(CGGradient(colorsSpace: space, colors: [rgb(0.99, 0.62, 0.30), rgb(0.55, 0.24, 0.36), rgb(0.15, 0.13, 0.29)] as CFArray, locations: [0, 0.45, 1])!, start: .zero, end: CGPoint(x: 0, y: k), options: [])
    let house = CGMutablePath()
    house.move(to: CGPoint(x: k * 0.5, y: k * 0.80)); house.addLine(to: CGPoint(x: k * 0.82, y: k * 0.53)); house.addLine(to: CGPoint(x: k * 0.75, y: k * 0.53))
    house.addLine(to: CGPoint(x: k * 0.75, y: k * 0.22)); house.addLine(to: CGPoint(x: k * 0.25, y: k * 0.22)); house.addLine(to: CGPoint(x: k * 0.25, y: k * 0.53)); house.addLine(to: CGPoint(x: k * 0.18, y: k * 0.53)); house.closeSubpath()
    c.setLineJoin(.round); c.setLineWidth(k * 0.05); c.setFillColor(rgb(1, 0.97, 0.93)); c.setStrokeColor(rgb(1, 0.97, 0.93))
    c.addPath(house); c.drawPath(using: .fillStroke)
    let w = CGRect(x: k * 0.39, y: k * 0.31, width: k * 0.22, height: k * 0.24)
    c.saveGState(); c.setShadow(offset: .zero, blur: k * 0.09, color: rgb(1, 0.65, 0.15)); c.setFillColor(rgb(1, 0.72, 0.25))
    c.addPath(CGPath(roundedRect: w, cornerWidth: k * 0.045, cornerHeight: k * 0.045, transform: nil)); c.fillPath(); c.restoreGState()
    c.setStrokeColor(rgb(1, 0.97, 0.93)); c.setLineWidth(k * 0.022)
    c.move(to: CGPoint(x: w.midX, y: w.minY)); c.addLine(to: CGPoint(x: w.midX, y: w.maxY)); c.move(to: CGPoint(x: w.minX, y: w.midY)); c.addLine(to: CGPoint(x: w.maxX, y: w.midY)); c.strokePath()
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
try draw(1024, mac: false).write(to: dir.appending(path: "ios.png"))
var images = ["{\"filename\":\"ios.png\",\"idiom\":\"universal\",\"platform\":\"ios\",\"size\":\"1024x1024\"}"]
for (p, x) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    try draw(p * x, mac: true).write(to: dir.appending(path: "mac\(p)@\(x).png"))
    images.append("{\"filename\":\"mac\(p)@\(x).png\",\"idiom\":\"mac\",\"scale\":\"\(x)x\",\"size\":\"\(p)x\(p)\"}")
}
try "{\"images\":[\(images.joined(separator: ","))],\"info\":{\"author\":\"xcode\",\"version\":1}}".write(to: dir.appending(path: "Contents.json"), atomically: true, encoding: .utf8)
