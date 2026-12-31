// Draws the app icon: the live dot, and the dock at its right. Run: swift icon/draw.swift <out.png> <pixels>
import AppKit
let out = CommandLine.arguments[1], px = Int(CommandLine.arguments[2])!
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
NSColor.black.setFill()
NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185).fill()   // Apple's 824 grid
NSColor(srgbRed: 0.984, green: 0.173, blue: 0.212, alpha: 1).setFill()
NSBezierPath(ovalIn: NSRect(x: 302, y: 407, width: 210, height: 210)).fill()
NSColor.white.setFill()
NSBezierPath(roundedRect: NSRect(x: 592, y: 302, width: 130, height: 420), xRadius: 65, yRadius: 65).fill()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
