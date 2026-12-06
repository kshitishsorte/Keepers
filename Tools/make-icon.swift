// Draws the app icon (two interlocking gold rings over a photo) and writes Resources/AppIcon.icns,
// Resources/AppIcon.png and Resources/AppIcon.ico (Windows).
// Run: swift Tools/make-icon.swift   (from the project folder)
import AppKit
import CoreGraphics
import ImageIO

let S: CGFloat = 1024
let cs = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}
func gradient(_ colors: [CGColor], _ locs: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locs)!
}

// Background tile (macOS icon grid: 824pt tile inside 1024 canvas).
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: rgb(0x000000, 0.45))
ctx.addPath(tilePath); ctx.setFillColor(rgb(0x1A1520)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0x3A2C3F), rgb(0x16111B)], [0, 1]),
                       start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
// soft glow behind the rings
ctx.drawRadialGradient(gradient([rgb(0xF2C46B, 0.22), rgb(0xF2C46B, 0)], [0, 1]),
                       startCenter: CGPoint(x: 512, y: 470), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 470), endRadius: 380, options: [])
ctx.restoreGState()

// Photo print, slightly tilted, behind the rings.
ctx.saveGState()
ctx.translateBy(x: 512, y: 600)
ctx.rotate(by: -7 * .pi / 180)
let card = CGRect(x: -235, y: -185, width: 470, height: 370)
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: rgb(0x000000, 0.5))
ctx.addPath(CGPath(roundedRect: card, cornerWidth: 22, cornerHeight: 22, transform: nil))
ctx.setFillColor(rgb(0xFBF6EE)); ctx.fillPath()
ctx.setShadow(offset: .zero, blur: 0, color: nil)
let photo = card.insetBy(dx: 26, dy: 26)
ctx.addPath(CGPath(roundedRect: photo, cornerWidth: 10, cornerHeight: 10, transform: nil))
ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0xF6C9B8), rgb(0xE9A2A6), rgb(0xB98AA8)], [0, 0.55, 1]),
                       start: CGPoint(x: 0, y: photo.maxY), end: CGPoint(x: 0, y: photo.minY), options: [])
// gentle hills + sun so it reads as a photo
ctx.setFillColor(rgb(0xFFF1D6, 0.9))
ctx.fillEllipse(in: CGRect(x: 95, y: 45, width: 70, height: 70))
let hills = CGMutablePath()
hills.move(to: CGPoint(x: photo.minX, y: photo.minY))
hills.addLine(to: CGPoint(x: photo.minX, y: -40))
hills.addCurve(to: CGPoint(x: 40, y: -55), control1: CGPoint(x: -140, y: 30), control2: CGPoint(x: -40, y: 10))
hills.addCurve(to: CGPoint(x: photo.maxX, y: -10), control1: CGPoint(x: 110, y: -100), control2: CGPoint(x: 170, y: -20))
hills.addLine(to: CGPoint(x: photo.maxX, y: photo.minY))
hills.closeSubpath()
ctx.addPath(hills); ctx.setFillColor(rgb(0x8C6A8F, 0.75)); ctx.fillPath()
ctx.restoreGState()

// Two interlocking gold rings.
let r: CGFloat = 128, w: CGFloat = 44
let left = CGPoint(x: 428, y: 400), right = CGPoint(x: 596, y: 400)
let gold = gradient([rgb(0xFFF0B0), rgb(0xE8B84A), rgb(0xB07A1E), rgb(0xF5D27A), rgb(0xC8912C)],
                    [0, 0.3, 0.55, 0.8, 1])

func ring(_ c: CGPoint, clipTo clip: CGRect? = nil, shadow: Bool) {
    ctx.saveGState()
    if let clip { ctx.clip(to: clip) }
    let circle = CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
    let band = circle.copy(strokingWithWidth: w, lineCap: .butt, lineJoin: .round, miterLimit: 10)
    if shadow {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 18, color: rgb(0x000000, 0.55))
        ctx.addPath(band); ctx.setFillColor(rgb(0xB07A1E)); ctx.fillPath()
        ctx.restoreGState()
    }
    ctx.addPath(band); ctx.clip()
    ctx.drawLinearGradient(gold, start: CGPoint(x: c.x - r, y: c.y + r), end: CGPoint(x: c.x + r, y: c.y - r), options: [])
    // highlight along the top-left of the band
    ctx.setStrokeColor(rgb(0xFFFBE6, 0.55)); ctx.setLineWidth(5)
    ctx.addArc(center: c, radius: r + w / 2 - 6, startAngle: .pi * 0.55, endAngle: .pi * 1.05, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()
}

ring(left, shadow: true)
ring(right, shadow: true)
// Left ring passes over the right one at the top crossing → interlocked.
ring(left, clipTo: CGRect(x: 512 - 60, y: 400 + 40, width: 120, height: 200), shadow: false)

// Write PNG, build iconset, convert to icns.
let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath)
let tmp = fm.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
let master = NSBitmapImageRep(cgImage: ctx.makeImage()!)

func write(_ px: Int, _ name: String) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.imageInterpolation = .high
    master.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: tmp.appendingPathComponent(name))
}
for s in [16, 32, 128, 256, 512] {
    try write(s, "icon_\(s)x\(s).png")
    try write(s * 2, "icon_\(s)x\(s)@2x.png")
}
let res = root.appendingPathComponent("Resources")
try fm.createDirectory(at: res, withIntermediateDirectories: true)
try master.representation(using: .png, properties: [:])!.write(to: res.appendingPathComponent("AppIcon.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", tmp.path, "-o", res.appendingPathComponent("AppIcon.icns").path]
try p.run(); p.waitUntilExit()
try? fm.removeItem(at: tmp)

// Windows icon: several sizes in one .ico.
let ico = CGImageDestinationCreateWithURL(res.appendingPathComponent("AppIcon.ico") as CFURL,
                                          "com.microsoft.ico" as CFString, 6, nil)!
for s in [16, 24, 32, 48, 64, 256] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: s, pixelsHigh: s, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.imageInterpolation = .high
    master.draw(in: NSRect(x: 0, y: 0, width: s, height: s))
    NSGraphicsContext.restoreGraphicsState()
    CGImageDestinationAddImage(ico, rep.cgImage!, nil)
}
CGImageDestinationFinalize(ico)
print(p.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
