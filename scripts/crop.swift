import AppKit
// crop <in.png> <out.png> <x> <y> <w> <h>   (pixels, from the top-left)
let a = CommandLine.arguments
guard a.count == 7, let img = NSImage(contentsOfFile: a[1]), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil),
      let x = Int(a[3]), let y = Int(a[4]), let w = Int(a[5]), let h = Int(a[6]),
      let c = cg.cropping(to: CGRect(x: x, y: y, width: w, height: h)),
      let png = NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:]) else { print("crop failed"); exit(1) }
try! png.write(to: URL(fileURLWithPath: a[2])); print("wrote \(w)x\(h)")
