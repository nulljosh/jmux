// Draws the vmux app icon: graphite squircle, vertical tab rail, prompt, blue attention dot.
import AppKit
let out = CommandLine.arguments[1]
let S: CGFloat = 1024
let img = NSImage(size: NSSize(width: S, height: S))
img.lockFocus()
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let sq = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(srgbRed: 0.20, green: 0.22, blue: 0.26, alpha: 1),
           ending: NSColor(srgbRed: 0.07, green: 0.08, blue: 0.10, alpha: 1))!.draw(in: sq, angle: -90)
NSColor(white: 1, alpha: 0.08).setStroke(); sq.lineWidth = 4; sq.stroke()
// sidebar rail
let rail = NSRect(x: 100, y: 100, width: 250, height: 824)
NSGraphicsContext.saveGraphicsState(); sq.addClip()
NSColor(white: 1, alpha: 0.06).setFill(); rail.fill()
NSGraphicsContext.restoreGraphicsState()
for (i, a) in [0.95, 0.35, 0.35, 0.35].enumerated() {
    let r = NSRect(x: 160, y: 720 - CGFloat(i) * 120, width: 130, height: 56)
    NSColor(white: 1, alpha: a * 0.5).setFill()
    NSBezierPath(roundedRect: r, xRadius: 18, yRadius: 18).fill()
}
// blue attention dot on the second tab
NSColor(srgbRed: 0.25, green: 0.56, blue: 1, alpha: 1).setFill()
NSBezierPath(ovalIn: NSRect(x: 300, y: 610, width: 48, height: 48)).fill()
// prompt chevron + caret
let chev = NSBezierPath()
chev.move(to: NSPoint(x: 440, y: 620)); chev.line(to: NSPoint(x: 560, y: 520)); chev.line(to: NSPoint(x: 440, y: 420))
chev.lineWidth = 56; chev.lineCapStyle = .round; chev.lineJoinStyle = .round
NSColor(white: 0.94, alpha: 1).setStroke(); chev.stroke()
NSColor(srgbRed: 0.25, green: 0.56, blue: 1, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 610, y: 420, width: 190, height: 56), xRadius: 28, yRadius: 28).fill()
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
