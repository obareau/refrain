// Icône Refrain : lignes de paroles, celle du refrain en orange.
import AppKit
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor(white: 0.04, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 180, yRadius: 180).fill()
for (i, w) in [380, 270, 540, 330].enumerated() {
    let y = 690 - CGFloat(i) * 130
    (i == 2 ? NSColor(red: 0.976, green: 0.451, blue: 0.086, alpha: 1) : NSColor(white: 0.95, alpha: 1)).setFill()
    NSBezierPath(rect: NSRect(x: 242, y: y, width: CGFloat(w), height: 58)).fill()
}
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
