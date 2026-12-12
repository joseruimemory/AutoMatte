// Draws the app icon and writes Resources/AppIcon.icns.
// Run from the repository root:  swift Scripts/make-icon.swift
import AppKit
import CoreGraphics

func draw(_ s: CGFloat) -> CGImage {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: Int(s), height: Int(s), bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let u = s / 1024
    func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
    }
    // The tile.
    let tile = CGRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
    let squircle = CGPath(roundedRect: tile, cornerWidth: 185 * u, cornerHeight: 185 * u, transform: nil)
    ctx.saveGState()
    ctx.addPath(squircle); ctx.clip()
    ctx.drawLinearGradient(CGGradient(colorsSpace: cs, colors: [rgb(0x4B5D8C), rgb(0x232A44)] as CFArray, locations: [0, 1])!,
                           start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: 0), options: [])
    // The photo: white on the upper left, transparency (checkerboard) on the lower right.
    let photo = CGRect(x: 230 * u, y: 230 * u, width: 564 * u, height: 564 * u)
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: photo, cornerWidth: 40 * u, cornerHeight: 40 * u, transform: nil)); ctx.clip()
    ctx.setFillColor(rgb(0xD9DCE3)); ctx.fill(photo)
    let cell = 47 * u
    ctx.setFillColor(rgb(0xF4F5F8))
    for r in 0..<13 { for c in 0..<13 where (r + c) % 2 == 0 {
        ctx.fill(CGRect(x: photo.minX + CGFloat(c) * cell, y: photo.minY + CGFloat(r) * cell, width: cell, height: cell))
    } }
    let diagonal = CGMutablePath()
    diagonal.move(to: CGPoint(x: photo.minX, y: photo.maxY))
    diagonal.addLine(to: CGPoint(x: photo.maxX, y: photo.maxY))
    diagonal.addLine(to: CGPoint(x: photo.minX, y: photo.minY))
    diagonal.closeSubpath()
    ctx.addPath(diagonal); ctx.setFillColor(rgb(0xFFFFFF)); ctx.fillPath()
    ctx.restoreGState()
    // The object: a box set, front and side.
    let front = CGRect(x: 360 * u, y: 330 * u, width: 230 * u, height: 330 * u)
    let side = CGMutablePath()
    side.move(to: CGPoint(x: front.maxX, y: front.minY))
    side.addLine(to: CGPoint(x: front.maxX + 80 * u, y: front.minY + 40 * u))
    side.addLine(to: CGPoint(x: front.maxX + 80 * u, y: front.maxY + 40 * u))
    side.addLine(to: CGPoint(x: front.maxX, y: front.maxY))
    side.closeSubpath()
    ctx.addPath(side); ctx.setFillColor(rgb(0xA33A1F)); ctx.fillPath()
    let top = CGMutablePath()
    top.move(to: CGPoint(x: front.minX, y: front.maxY))
    top.addLine(to: CGPoint(x: front.maxX, y: front.maxY))
    top.addLine(to: CGPoint(x: front.maxX + 80 * u, y: front.maxY + 40 * u))
    top.addLine(to: CGPoint(x: front.minX + 80 * u, y: front.maxY + 40 * u))
    top.closeSubpath()
    ctx.addPath(top); ctx.setFillColor(rgb(0xF08A5D)); ctx.fillPath()
    ctx.setFillColor(rgb(0xE4572E)); ctx.fill(front)
    ctx.setFillColor(rgb(0xFFFFFF, 0.85)); ctx.fill(CGRect(x: front.minX + 40 * u, y: front.minY + 210 * u, width: 150 * u, height: 22 * u))
    ctx.setFillColor(rgb(0xFFFFFF, 0.55)); ctx.fill(CGRect(x: front.minX + 40 * u, y: front.minY + 175 * u, width: 105 * u, height: 14 * u))
    // The cut line around it.
    let outline = CGMutablePath()
    let o = 26 * u
    outline.move(to: CGPoint(x: front.minX - o, y: front.minY - o))
    outline.addLine(to: CGPoint(x: front.maxX + o * 0.6, y: front.minY - o))
    outline.addLine(to: CGPoint(x: front.maxX + 80 * u + o, y: front.minY + 40 * u - o * 0.4))
    outline.addLine(to: CGPoint(x: front.maxX + 80 * u + o, y: front.maxY + 40 * u + o))
    outline.addLine(to: CGPoint(x: front.minX + 80 * u - o * 0.4, y: front.maxY + 40 * u + o))
    outline.addLine(to: CGPoint(x: front.minX - o, y: front.maxY + o * 0.4))
    outline.closeSubpath()
    ctx.addPath(outline)
    ctx.setStrokeColor(rgb(0x232A44)); ctx.setLineWidth(9 * u); ctx.setLineDash(phase: 0, lengths: [26 * u, 16 * u])
    ctx.setLineJoin(.round); ctx.strokePath()
    ctx.restoreGState()
    return ctx.makeImage()!
}

let fm = FileManager.default
let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let rep = NSBitmapImageRep(cgImage: draw(CGFloat(px)))
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try rep.representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent(name))
    }
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try task.run(); task.waitUntilExit()
let png = NSBitmapImageRep(cgImage: draw(512)).representation(using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: "Resources/AppIcon.png"))
print(task.terminationStatus == 0 ? "Resources/AppIcon.icns" : "iconutil failed")
