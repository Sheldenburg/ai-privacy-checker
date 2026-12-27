// Draws the app icon and writes an .icns. Usage: swift scripts/make-icon.swift <out.icns>
import AppKit

let out = CommandLine.arguments[1], set = NSTemporaryDirectory() + "aiprivacy-\(getpid()).iconset"
try FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.30, blue: 0.34, alpha: 1), ending: NSColor(srgbRed: 0.05, green: 0.15, blue: 0.19, alpha: 1))!.draw(in: tile, angle: -90)
    let eye = NSBezierPath()
    eye.move(to: NSPoint(x: 232, y: 512))
    eye.curve(to: NSPoint(x: 792, y: 512), controlPoint1: NSPoint(x: 370, y: 742), controlPoint2: NSPoint(x: 654, y: 742))
    eye.curve(to: NSPoint(x: 232, y: 512), controlPoint1: NSPoint(x: 654, y: 282), controlPoint2: NSPoint(x: 370, y: 282))
    eye.close()
    NSColor(srgbRed: 0.95, green: 0.97, blue: 0.95, alpha: 1).setFill(); eye.fill()
    NSColor(srgbRed: 0.07, green: 0.20, blue: 0.24, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: 402, y: 402, width: 220, height: 220)).fill()
    NSColor(srgbRed: 1.0, green: 0.62, blue: 0.26, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: 466, y: 466, width: 92, height: 92)).fill()
    return rep.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] {
    try draw(s).write(to: URL(fileURLWithPath: "\(set)/icon_\(s)x\(s).png"))
    try draw(s * 2).write(to: URL(fileURLWithPath: "\(set)/icon_\(s)x\(s)@2x.png"))
}
let p = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set, "-o", out])
p.waitUntilExit()
try? FileManager.default.removeItem(atPath: set)
exit(p.terminationStatus)
