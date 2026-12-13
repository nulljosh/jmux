import Foundation

/// `jmux sim audit`: what VoiceOver users and everyone else trip on, from the accessibility tree and a
/// screenshot: controls with no label, tap targets under 44 points, and text without enough contrast
/// against what's behind it (WCAG AA: 4.5:1, or 3:1 for large text).
enum Audit {
    struct Issue { let kind: String; let text: String }

    static let fields: Set<String> = ["TextField", "SecureTextField", "SearchField", "TextArea"]

    static func run(_ els: [SimElement], screen: CGSize, png: String?) -> [Issue] {
        var out: [Issue] = []
        let on = els.filter { $0.depth > 0 && $0.shown }
        for (n, e) in els.enumerated() where e.depth > 0 && e.shown && Sim.actionable.contains(e.role) && e.label.isEmpty {
            // A field needs a name whatever's typed in it; a row is named by the text inside it.
            if !fields.contains(e.role), !e.value.isEmpty { continue }
            if e.role == "Cell" || e.role == "Row",
               els[(n + 1)...].prefix(while: { $0.depth > e.depth }).contains(where: { !$0.label.isEmpty }) { continue }
            out.append(Issue(kind: "label", text: "\(e.role) at \(e.at) has no label: VoiceOver can't say what it is"))
        }
        // Disabled controls are exempt from target size and contrast (WCAG 2.5.8, 1.4.3).
        for e in on where e.enabled && Sim.actionable.contains(e.role) && e.frame.width > 0 && e.frame.height > 0
            && (e.frame.width < 44 || e.frame.height < 44) {
            out.append(Issue(kind: "size", text: "\(e.name.isEmpty ? "\(e.role) at \(e.at)" : e.title) is \(Int(e.frame.width.rounded()))x\(Int(e.frame.height.rounded())) points, under 44x44"))
        }
        if let png, let img = Match.pixels(png), screen.width > 1 {
            let k = CGFloat(img.w) / screen.width
            for e in on where e.enabled && !e.label.isEmpty && e.frame.height >= 8 && (e.role == "StaticText" || Sim.actionable.contains(e.role)) {
                // Colours from the middle of the element (a rounded button's corners show the page behind it),
                // then how tall the text is, from its rows across the whole frame.
                let f = e.frame.insetBy(dx: e.frame.width * 0.2, dy: e.frame.height * 0.25)
                let px = { (r: CGRect) in CGRect(x: r.minX * k, y: r.minY * k, width: r.width * k, height: r.height * k) }
                guard let c = contrast(img, px(f), extent: px(e.frame.insetBy(dx: e.frame.width * 0.2, dy: 0))) else { continue }
                // WCAG large text is 18 pt, or 14 pt bold; its glyphs stand about 17 pt from ascender to descender.
                let need = c.textHeight / k >= 17 ? 3.0 : 4.5
                if c.ratio < need {
                    out.append(Issue(kind: "contrast", text: "\(e.title) has contrast \(String(format: "%.1f", (c.ratio * 10).rounded(.down) / 10)):1, under \(need == 3 ? "3" : "4.5"):1"))
                }
            }
        }
        return out
    }

    /// The contrast between the commonest colour in a region (its background) and the most different
    /// colour that covers at least 0.3% of it (its text), measured on the real pixels of each colour bucket,
    /// and how many pixel rows of `extent` hold that text colour. Nil when there's only one colour.
    static func contrast(_ img: (w: Int, h: Int, px: [UInt8]), _ r: CGRect, extent: CGRect) -> (ratio: Double, textHeight: CGFloat)? {
        let x0 = max(0, Int(r.minX)), y0 = max(0, Int(r.minY)), x1 = min(img.w, Int(r.maxX)), y1 = min(img.h, Int(r.maxY))
        guard x1 > x0, y1 > y0 else { return nil }
        func key(_ i: Int) -> Int { Int(img.px[i] >> 4) << 8 | Int(img.px[i + 1] >> 4) << 4 | Int(img.px[i + 2] >> 4) }
        var count: [Int: Int] = [:], sum: [Int: (Double, Double, Double)] = [:], total = 0
        for y in y0..<y1 { for x in x0..<x1 {
            let i = (y * img.w + x) * 4, k = key(i)
            count[k, default: 0] += 1; total += 1
            let s = sum[k] ?? (0, 0, 0)
            sum[k] = (s.0 + Double(img.px[i]), s.1 + Double(img.px[i + 1]), s.2 + Double(img.px[i + 2]))
        } }
        guard let bg = count.max(by: { $0.value < $1.value })?.key else { return nil }
        func lum(_ k: Int) -> Double {
            let n = Double(count[k] ?? 1), s = sum[k] ?? (0, 0, 0)
            func ch(_ v: Double) -> Double { let c = v / n / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * ch(s.0) + 0.7152 * ch(s.1) + 0.0722 * ch(s.2)
        }
        let lb = lum(bg)
        guard let text = count.filter({ $0.key != bg && Double($0.value) >= Double(total) * 0.003 })
            .map({ c -> (Int, Double) in let l = lum(c.key); return (c.key, (max(l, lb) + 0.05) / (min(l, lb) + 0.05)) })
            .max(by: { $0.1 < $1.1 }) else { return nil }
        let ex0 = max(0, Int(extent.minX)), ex1 = min(img.w, Int(extent.maxX)), ey0 = max(0, Int(extent.minY)), ey1 = min(img.h, Int(extent.maxY))
        var top = Int.max, bottom = Int.min
        if ex1 > ex0 { for y in max(0, ey0)..<max(ey0, ey1) where (ex0..<ex1).contains(where: { key((y * img.w + $0) * 4) == text.0 }) {
            top = min(top, y); bottom = max(bottom, y)
        } }
        return (text.1, bottom >= top ? CGFloat(bottom - top + 1) : 0)
    }
}
