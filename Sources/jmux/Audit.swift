import Foundation

/// `jmux sim audit`: what VoiceOver users and everyone else trip on, from the accessibility tree and a
/// screenshot: controls with no label, tap targets under 44 points, and text without enough contrast
/// against what's behind it (WCAG AA: 4.5:1, or 3:1 for large text).
enum Audit {
    struct Issue { let kind: String; let text: String }

    static func run(_ els: [SimElement], screen: CGSize, png: String?) -> [Issue] {
        var out: [Issue] = []
        let on = els.filter { $0.depth > 0 && $0.shown }
        for e in on where Sim.actionable.contains(e.role) && e.label.isEmpty && e.value.isEmpty {
            out.append(Issue(kind: "label", text: "\(e.role) at \(e.at) has no label: VoiceOver can't say what it is"))
        }
        for e in on where Sim.actionable.contains(e.role) && e.frame.width > 0 && e.frame.height > 0
            && (e.frame.width < 44 || e.frame.height < 44) {
            out.append(Issue(kind: "size", text: "\(e.name.isEmpty ? "\(e.role) at \(e.at)" : e.title) is \(Int(e.frame.width.rounded()))x\(Int(e.frame.height.rounded())) points, under 44x44"))
        }
        if let png, let img = Match.pixels(png), screen.width > 1 {
            let k = CGFloat(img.w) / screen.width
            for e in on where !e.label.isEmpty && e.frame.height >= 8 && (e.role == "StaticText" || Sim.actionable.contains(e.role)) {
                // The middle of the element: a rounded button's corners show the page behind it, not its text.
                let f = e.frame.insetBy(dx: e.frame.width * 0.2, dy: e.frame.height * 0.25)
                guard let r = contrast(img, CGRect(x: f.minX * k, y: f.minY * k, width: f.width * k, height: f.height * k)) else { continue }
                let need = e.frame.height >= 24 ? 3.0 : 4.5
                if r < need {
                    out.append(Issue(kind: "contrast", text: "\(e.title) has contrast \(String(format: "%.1f", r)):1, under \(need == 3 ? "3" : "4.5"):1"))
                }
            }
        }
        return out
    }

    /// The contrast between the commonest colour in a region (its background) and the most different
    /// colour that covers at least 0.3% of it (its text); nil when there's only one colour.
    static func contrast(_ img: (w: Int, h: Int, px: [UInt8]), _ r: CGRect) -> Double? {
        let x0 = max(0, Int(r.minX)), y0 = max(0, Int(r.minY)), x1 = min(img.w, Int(r.maxX)), y1 = min(img.h, Int(r.maxY))
        guard x1 > x0, y1 > y0 else { return nil }
        var count: [Int: Int] = [:], total = 0
        for y in y0..<y1 { for x in x0..<x1 {
            let i = (y * img.w + x) * 4
            let key = Int(img.px[i] >> 4) << 8 | Int(img.px[i + 1] >> 4) << 4 | Int(img.px[i + 2] >> 4)
            count[key, default: 0] += 1; total += 1
        } }
        guard let bg = count.max(by: { $0.value < $1.value })?.key else { return nil }
        func lum(_ k: Int) -> Double {
            func ch(_ v: Int) -> Double { let c = (Double(v) * 17) / 255; return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * ch(k >> 8 & 15) + 0.7152 * ch(k >> 4 & 15) + 0.0722 * ch(k & 15)
        }
        let lb = lum(bg)
        let ratios = count.filter { $0.key != bg && Double($0.value) >= Double(total) * 0.003 }.map { c -> Double in
            let l = lum(c.key); return (max(l, lb) + 0.05) / (min(l, lb) + 0.05)
        }
        return ratios.max()
    }
}
