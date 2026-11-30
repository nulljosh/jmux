// Draws the jmux icon: graphite tile, sidebar rail, and a white "j" whose dot is the blue attention ring.
// Same geometry as brand/icon.svg (1024 canvas, top-left origin). Usage: swift scripts/icon.swift out.png
import AppKit

let out = CommandLine.arguments[1]
let S: CGFloat = 1024
let blue = NSColor(srgbRed: 0.231, green: 0.545, blue: 1.0, alpha: 1)      // #3B8BFF
let img = NSImage(size: NSSize(width: S, height: S))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
ctx.translateBy(x: 0, y: S); ctx.scaleBy(x: 1, y: -1)                         // top-left origin, like the SVG

let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGraphicsContext.saveGraphicsState()
tile.addClip()
NSGradient(starting: NSColor(srgbRed: 0.165, green: 0.180, blue: 0.212, alpha: 1),  // #2A2E36 top
           ending: NSColor(srgbRed: 0.071, green: 0.078, blue: 0.094, alpha: 1))!   // #121418 bottom
    .draw(in: NSRect(x: 100, y: 100, width: 824, height: 824), angle: 90)
NSColor(white: 1, alpha: 0.06).setFill()
NSRect(x: 100, y: 100, width: 236, height: 824).fill()                          // sidebar rail
NSGraphicsContext.restoreGraphicsState()
NSColor(white: 1, alpha: 0.08).setStroke(); tile.lineWidth = 4; tile.stroke()

for (i, a) in [0.55, 0.26, 0.26].enumerated() {                                 // workspace tabs
    NSColor(white: 1, alpha: a).setFill()
    NSBezierPath(roundedRect: NSRect(x: 160, y: 300 + CGFloat(i) * 110, width: 116, height: 50), xRadius: 25, yRadius: 25).fill()
}

let j = NSBezierPath()                                                           // the j
j.move(to: NSPoint(x: 640, y: 450))
j.line(to: NSPoint(x: 640, y: 700))
j.curve(to: NSPoint(x: 470, y: 790), controlPoint1: NSPoint(x: 640, y: 780), controlPoint2: NSPoint(x: 560, y: 800))
j.lineWidth = 96; j.lineCapStyle = .round; j.lineJoinStyle = .round
NSColor(white: 0.96, alpha: 1).setStroke(); j.stroke()

blue.withAlphaComponent(0.32).setStroke()                                        // attention ring
let ring = NSBezierPath(ovalIn: NSRect(x: 640 - 96, y: 300 - 96, width: 192, height: 192)); ring.lineWidth = 20; ring.stroke()
blue.setFill()
NSBezierPath(ovalIn: NSRect(x: 640 - 60, y: 300 - 60, width: 120, height: 120)).fill()  // the dot

img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
