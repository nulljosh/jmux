import AppKit
import ImageIO

/// Visual checks: `jmux sim match home.png` compares the screen with a saved picture. The first run saves
/// it; later runs pass when little enough changed, and otherwise write what changed beside it:
/// home.diff.png (the screen dimmed, changed pixels in pink) and home.new.png (the screen now).
/// The iPhone's status bar (clock, battery) is left out unless --all.
enum Match {
    struct Options {
        var tolerance = 0.5     // percent of the screen that may change
        var update = false
        var all = false
        /// "--tolerance 2% --update --all", as the CLI sends it.
        init(_ s: String) {
            let w = s.split(separator: " ").map(String.init)
            for (i, x) in w.enumerated() {
                if x == "--update" { update = true }
                if x == "--all" { all = true }
                if x == "--tolerance", i + 1 < w.count, let t = Double(w[i + 1].replacingOccurrences(of: "%", with: "")) { tolerance = max(0, min(100, t)) }
            }
        }
    }

    /// A picture's pixels as RGBA bytes.
    static func pixels(_ path: String) -> (w: Int, h: Int, px: [UInt8])? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? (w, h, px) : nil
    }

    static func writePNG(_ px: [UInt8], w: Int, h: Int, to path: String) {
        var px = px
        px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let img = ctx.makeImage() else { return }
            try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }

    static func pct(_ r: Double) -> String { String(format: r > 0 && r < 1 ? "%.2f%%" : "%.1f%%", r) }

    /// Compare a fresh picture (`now`, which this removes) with the baseline; the reply for the CLI.
    /// skipTop: the share of the height to leave out at the top (the status bar).
    static func check(now: String, baseline: String, _ o: Options, skipTop: Double) -> String {
        let fm = FileManager.default
        let stem = (baseline as NSString).deletingPathExtension
        let diffPath = stem + ".diff.png", newPath = stem + ".new.png"
        let name = (baseline as NSString).lastPathComponent
        defer { try? fm.removeItem(atPath: now) }
        if o.update || !fm.fileExists(atPath: baseline) {
            let existed = fm.fileExists(atPath: baseline)
            try? fm.createDirectory(atPath: (baseline as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? fm.removeItem(atPath: baseline)
            guard (try? fm.copyItem(atPath: now, toPath: baseline)) != nil else { return "error: can't write \(baseline)" }
            try? fm.removeItem(atPath: diffPath); try? fm.removeItem(atPath: newPath)
            return existed ? "updated \(name)" : "saved \(name) as the baseline: the next match compares with it"
        }
        guard let a = pixels(baseline) else { return "error: can't read \(baseline) as a picture" }
        guard let b = pixels(now) else { return "error: the screenshot didn't come out" }
        guard a.w == b.w, a.h == b.h else { return "error: the screen is \(b.w)x\(b.h) and \(name) is \(a.w)x\(a.h): match it on the same device, or --update" }
        let top = o.all ? 0 : Int((Double(b.h) * skipTop).rounded())
        var out = [UInt8](repeating: 255, count: b.px.count)
        var changed = 0
        for y in 0..<b.h {
            for x in 0..<b.w {
                let i = (y * b.w + x) * 4
                let d = max(abs(Int(a.px[i]) - Int(b.px[i])), abs(Int(a.px[i + 1]) - Int(b.px[i + 1])), abs(Int(a.px[i + 2]) - Int(b.px[i + 2])))
                if y >= top, d > 24 {
                    changed += 1
                    out[i] = 255; out[i + 1] = 45; out[i + 2] = 140
                } else {
                    let g = UInt8(40 + (Int(b.px[i]) + Int(b.px[i + 1]) + Int(b.px[i + 2])) / 3 * 35 / 100)
                    out[i] = g; out[i + 1] = g; out[i + 2] = g
                }
            }
        }
        let ratio = Double(changed) / Double(max(1, b.w * (b.h - top))) * 100
        if ratio <= o.tolerance {
            try? fm.removeItem(atPath: diffPath); try? fm.removeItem(atPath: newPath)
            return "matches \(name) (\(pct(ratio)) differs)"
        }
        writePNG(out, w: b.w, h: b.h, to: diffPath)
        try? fm.removeItem(atPath: newPath)
        try? fm.copyItem(atPath: now, toPath: newPath)
        return "error: \(pct(ratio)) of the screen differs from \(name), more than \(pct(o.tolerance)) (diff: \(diffPath), now: \(newPath)); --update accepts it"
    }

    /// A temporary file for a fresh picture.
    static func scratch(_ st: AppState) -> String {
        let dir = st.supportDir.appendingPathComponent("match")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(UUID().uuidString + ".png").path
    }

    /// Run check off the main thread; the reply comes back on it.
    static func checkAsync(now: String, baseline: String, _ o: Options, skipTop: Double, done: @escaping (String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let r = check(now: now, baseline: baseline, o, skipTop: skipTop)
            DispatchQueue.main.async { done(r) }
        }
    }
}

/// The device matrix's contact sheet: every screen a run ended on, in a grid, captioned with the flow and
/// the setup, failures marked in pink.
enum Sheet {
    struct Item { let caption: String; let detail: String; let path: String; let failed: Bool }

    static func draw(_ items: [Item], title: String, to path: String) -> String {
        let shots = items.compactMap { i -> (Item, NSImage)? in NSImage(contentsOfFile: i.path).map { (i, $0) } }
        guard !shots.isEmpty else { return "error: no screens to put on the sheet" }
        let th: CGFloat = 560, pad: CGFloat = 40, cap: CGFloat = 70, head: CGFloat = 96
        let widths = shots.map { s -> CGFloat in let z = s.1.size; return z.height > 0 ? (th * z.width / z.height).rounded() : th / 2 }
        let cellW = (widths.max() ?? th / 2)
        let cols = min(shots.count, max(1, Int((3600 - pad) / (cellW + pad))))
        let rows = (shots.count + cols - 1) / cols
        let W = Int(pad + CGFloat(cols) * (cellW + pad)), H = Int(head + CGFloat(rows) * (th + cap + pad) + pad / 2)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return "error: can't draw the sheet" }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ctx
        NSColor(red: 0.06, green: 0.067, blue: 0.082, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: W, height: H).fill()
        func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, at p: NSPoint, width: CGFloat) {
            let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail
            NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: para])
                .draw(with: NSRect(x: p.x, y: p.y, width: width, height: size * 1.4), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        let failed = items.filter(\.failed).count
        text(title, 34, .semibold, .white, at: NSPoint(x: pad, y: CGFloat(H) - 64), width: CGFloat(W) - 2 * pad)
        let pink = NSColor(red: 1, green: 0.18, blue: 0.55, alpha: 1), grey = NSColor(white: 0.62, alpha: 1)
        text(failed == 0 ? "\(items.count) screens, all passed" : "\(failed) of \(items.count) failed", 20, .regular, failed == 0 ? grey : pink,
             at: NSPoint(x: pad, y: CGFloat(H) - 92), width: CGFloat(W) - 2 * pad)
        for (n, (item, img)) in shots.enumerated() {
            let c = n % cols, r = n / cols, w = widths[n]
            let x = pad + CGFloat(c) * (cellW + pad) + (cellW - w) / 2
            let y = CGFloat(H) - head - CGFloat(r + 1) * (th + cap + pad) + cap + pad / 2
            let frame = NSRect(x: x, y: y, width: w, height: th)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: frame, xRadius: 28, yRadius: 28).addClip()
            img.draw(in: frame)
            NSGraphicsContext.restoreGraphicsState()
            if item.failed {
                pink.setStroke(); let b = NSBezierPath(roundedRect: frame.insetBy(dx: -3, dy: -3), xRadius: 30, yRadius: 30); b.lineWidth = 5; b.stroke()
            }
            let cx = pad + CGFloat(c) * (cellW + pad)
            text((item.failed ? "✗ " : "") + item.caption, 19, .semibold, item.failed ? pink : .white, at: NSPoint(x: cx, y: y - 34), width: cellW)
            text(item.detail, 16, .regular, grey, at: NSPoint(x: cx, y: y - 60), width: cellW)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else { return "error: can't write the sheet" }
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        do { try data.write(to: URL(fileURLWithPath: path)) } catch { return "error: can't write \(path)" }
        return path
    }
}

/// `jmux shots`: an App Store screenshot with its caption above the screen, at the screen's own pixel size
/// (a simulator's screenshot is already an App Store size), on a dark field with the screen in a rounded frame.
enum StoreFrame {
    static func draw(_ input: String, caption: String, to path: String) -> String {
        guard let img = NSImage(contentsOfFile: input), let src = img.representations.first,
              src.pixelsWide > 0, src.pixelsHigh > 0 else { return "error: can't read \(input)" }
        let W = src.pixelsWide, H = src.pixelsHigh, w = CGFloat(W), h = CGFloat(H)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return "error: can't draw the frame" }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ctx
        NSGradient(starting: NSColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1), ending: NSColor(red: 0.09, green: 0.16, blue: 0.32, alpha: 1))?
            .draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: 90)
        // The caption: up to three lines, centred, in the top fifth.
        let short = min(w, h), top = h * 0.2
        let para = NSMutableParagraphStyle(); para.alignment = .center; para.lineBreakMode = .byWordWrapping
        let attr = NSAttributedString(string: caption, attributes: [.font: NSFont.systemFont(ofSize: short * 0.075, weight: .bold),
                                                                    .foregroundColor: NSColor.white, .paragraphStyle: para])
        let box = NSRect(x: w * 0.08, y: h - top, width: w * 0.84, height: top * 0.86)
        let need = attr.boundingRect(with: box.size, options: [.usesLineFragmentOrigin]).height
        attr.draw(with: NSRect(x: box.minX, y: box.minY + max(0, (box.height - need) / 2), width: box.width, height: need),
                  options: [.usesLineFragmentOrigin])
        // The screen, scaled to fit below the caption, with a thin bezel.
        let room = NSRect(x: w * 0.08, y: h * 0.03, width: w * 0.84, height: h - top - h * 0.05)
        let s = min(room.width / w, room.height / h), sw = w * s, sh = h * s
        let screen = NSRect(x: (w - sw) / 2, y: room.minY + (room.height - sh) / 2, width: sw, height: sh)
        let r = sw * 0.09
        NSColor(white: 0.02, alpha: 1).setFill()
        NSBezierPath(roundedRect: screen.insetBy(dx: -sw * 0.025, dy: -sw * 0.025), xRadius: r * 1.2, yRadius: r * 1.2).fill()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: screen, xRadius: r, yRadius: r).addClip()
        img.draw(in: screen)
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else { return "error: can't write the frame" }
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        do { try data.write(to: URL(fileURLWithPath: path)) } catch { return "error: can't write \(path)" }
        return path
    }
}
