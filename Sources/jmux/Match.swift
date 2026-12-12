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
