import Foundation

/// The preview pane: markdown rendered, images shown, other text files with line numbers.
/// The page follows the file: saving it refreshes the pane.
enum Preview {
    static let markdownExts: Set<String> = ["md", "markdown", "mdown", "mkd"]
    static let imageExts: Set<String> = ["png", "jpg", "jpeg", "gif", "svg", "webp", "heic", "bmp", "tiff", "ico"]

    static func html(for path: String) -> String {
        let name = (path as NSString).lastPathComponent
        let ext = (path as NSString).pathExtension.lowercased()
        let base = URL(fileURLWithPath: (path as NSString).deletingLastPathComponent, isDirectory: true).absoluteString
        var body: String
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
            body = folder(path)
        } else if imageExts.contains(ext) {
            body = "<div class=img><img src=\"\(Review.esc(URL(fileURLWithPath: path).absoluteString))?\(Int(Date().timeIntervalSince1970))\"></div>"
        } else if let data = FileManager.default.contents(atPath: path) {
            if data.prefix(8000).contains(0) {
                body = "<p class=empty>\(Review.esc(name)) is a binary file (\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))).</p>"
            } else {
                let text = String(decoding: data.prefix(2_000_000), as: UTF8.self)
                if markdownExts.contains(ext) {
                    body = "<article>\(markdown(text))</article>"
                } else {
                    let rows = text.components(separatedBy: "\n").enumerated().map { i, l in
                        "<tr><td class=n>\(i + 1)</td><td class=code>\(Review.esc(l).isEmpty ? " " : Review.esc(l))</td></tr>"
                    }
                    body = "<table class=src>\(rows.joined())</table>"
                }
            }
        } else {
            body = "<p class=empty>\(Review.esc(path)) is gone.</p>"
        }
        return """
        <!DOCTYPE html><html><head><meta charset=utf-8><base href="\(Review.esc(base))"><title>\(Review.esc(name))</title><style>
        :root{color-scheme:dark}
        body{margin:0;background:#1e1f29;color:#d7d9e0;font:15px/1.6 -apple-system,system-ui,sans-serif}
        article{max-width:760px;margin:0 auto;padding:28px 32px 60px}
        h1,h2,h3,h4{line-height:1.25;margin:1.6em 0 .5em;color:#f1f2f6}
        h1{font-size:1.9em;margin-top:.4em}h2{font-size:1.45em;padding-bottom:.25em;border-bottom:1px solid #34364a}h3{font-size:1.15em}
        a{color:#7aa7ff;text-decoration:none}a:hover{text-decoration:underline}
        code{font:.88em ui-monospace,Menlo,monospace;background:#2a2c3b;padding:.12em .35em;border-radius:4px}
        pre{background:#262733;border:1px solid #34364a;border-radius:8px;padding:12px 14px;overflow:auto}
        pre code{background:none;padding:0;font-size:13px;line-height:1.5}
        blockquote{margin:1em 0;padding:.1em 1em;border-left:3px solid #3b82f6;color:#a9adbf}
        table.md{border-collapse:collapse;margin:1em 0}table.md td,table.md th{border:1px solid #34364a;padding:5px 10px}table.md th{background:#262733}
        hr{border:0;border-top:1px solid #34364a;margin:2em 0}
        img{max-width:100%}
        li{margin:.2em 0}input[type=checkbox]{margin-right:.4em}
        .img{display:flex;align-items:center;justify-content:center;min-height:100vh;padding:20px;box-sizing:border-box}
        .img img{max-height:calc(100vh - 40px);box-shadow:0 4px 24px rgba(0,0,0,.4)}
        table.src{border-collapse:collapse;width:100%;font:12px/1.5 ui-monospace,Menlo,monospace;margin:8px 0}
        td.n{width:1%;min-width:36px;padding:0 10px;text-align:right;color:#6b6f85;user-select:none}
        td.code{white-space:pre-wrap;word-break:break-all;padding:0 10px}
        .files{padding:14px 18px 40px;font:13px/1.5 ui-monospace,Menlo,monospace}
        .files input{width:100%;box-sizing:border-box;margin:8px 0 10px;padding:6px 9px;border:1px solid #34364a;border-radius:6px;background:#262733;color:inherit;font:inherit}
        .files button{display:flex;width:100%;gap:10px;padding:3px 9px;border:0;border-radius:5px;background:none;color:inherit;font:inherit;text-align:left}
        .files button:hover,.files button:focus{background:#2a2c3b;outline:0}.files button[hidden]{display:none}
        .files .d{color:#7aa7ff}.files b{margin-left:auto;font-weight:500;color:#e8a33d}.files .ign{color:#6b6f85}
        .empty{padding:40px;text-align:center;color:#8b8fa3}
        </style></head><body>\(body)</body></html>
        """
    }

    // MARK: folders (40.0)

    /// A folder's entries, folders first, each with its git state. A click asks jmux to open it.
    static func folder(_ path: String) -> String {
        let fm = FileManager.default
        guard let all = try? fm.contentsOfDirectory(atPath: path) else { return "<p class=empty>jmux can't read this folder.</p>" }
        let marks = gitMarks(path)
        func isFolder(_ n: String) -> Bool {
            var d: ObjCBool = false
            return fm.fileExists(atPath: (path as NSString).appendingPathComponent(n), isDirectory: &d) && d.boolValue
        }
        let names = all.filter { $0 != ".git" && $0 != ".DS_Store" }.map { ($0, isFolder($0)) }
            .sorted { $0.1 != $1.1 ? $0.1 : $0.0.localizedStandardCompare($1.0) == .orderedAscending }
        func row(_ label: String, _ full: String, dir: Bool, mark: String = "") -> String {
            "<button data-path=\"\(Review.esc(full))\" data-name=\"\(Review.esc(label.lowercased()))\"><span class=\"\(dir ? "d" : "")\(mark == "!" ? " ign" : "")\">\(Review.esc(label))\(dir ? "/" : "")</span>\(mark.isEmpty || mark == "!" ? "" : "<b>\(Review.esc(mark))</b>")</button>"
        }
        // ponytail: first 2000 entries; page them if anyone browses a folder bigger than that
        let rows = names.prefix(2000).map { n, d in row(n, (path as NSString).appendingPathComponent(n), dir: d, mark: marks[n] ?? "") }.joined()
        let up = path == "/" ? "" : row("..", (path as NSString).deletingLastPathComponent, dir: true)
        return """
        <div class=files><div>\(Review.esc((path as NSString).abbreviatingWithTildeInPath))</div><input placeholder="Filter" aria-label="Filter files" autofocus>\(up)\(rows)\(names.isEmpty ? "<p class=empty>Empty folder.</p>" : "")</div>
        <script>
        const q=document.querySelector('.files input'),rows=[...document.querySelectorAll('.files button')];
        const open=b=>webkit.messageHandlers.jmux.postMessage({type:'files',path:b.dataset.path});
        rows.forEach(b=>b.onclick=()=>open(b));
        q.oninput=()=>rows.forEach(b=>b.hidden=b.dataset.name!='..'&&!b.dataset.name.includes(q.value.toLowerCase()));
        q.onkeydown=e=>{if(e.key=='Enter'){const b=rows.find(b=>!b.hidden&&(q.value==''||b.dataset.name!='..'));b&&open(b)}};
        </script>
        """
    }

    /// Entry name → its git letters (M, A, ??), or • for a folder with changes inside.
    static func gitMarks(_ path: String) -> [String: String] {
        guard let out = AppState.run("/usr/bin/git", ["-C", path, "status", "--porcelain", "-z", "--ignored", "--no-renames", "."]),
              let prefix = AppState.run("/usr/bin/git", ["-C", path, "rev-parse", "--show-prefix"])?.trimmingCharacters(in: .newlines) else { return [:] }
        var marks: [String: String] = [:]
        for e in out.split(separator: "\0") where e.count > 3 {
            let full = String(e.dropFirst(3))
            guard full.hasPrefix(prefix) else { continue }
            let parts = full.dropFirst(prefix.count).split(separator: "/")
            guard let name = parts.first.map(String.init) else { continue }
            let code = e.prefix(2).trimmingCharacters(in: .whitespaces)
            if parts.count > 1 {
                if code != "!!" { marks[name] = "•" }
            } else { marks[name] = code == "!!" ? "!" : code == "??" ? "new" : code }
        }
        return marks
    }

    // MARK: markdown (CommonMark's everyday subset: headings, lists, tasks, code, quotes, tables, rules, links, images)

    static func markdown(_ src: String) -> String {
        var out = ""
        let lines = src.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var i = 0
        var para: [String] = []
        func flush() { if !para.isEmpty { out += "<p>\(inline(para.joined(separator: "\n")))</p>\n"; para = [] } }
        while i < lines.count {
            let line = lines[i]
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                flush()
                let fence = String(t.prefix(3)); let lang = t.dropFirst(3).trimmingCharacters(in: .whitespaces)
                var code: [String] = []; i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) { code.append(lines[i]); i += 1 }
                out += "<pre><code\(lang.isEmpty ? "" : " class=\"language-\(Review.esc(lang))\"")>\(Review.esc(code.joined(separator: "\n")))</code></pre>\n"
                i += 1; continue
            }
            if t.isEmpty { flush(); i += 1; continue }
            if let h = t.firstIndex(where: { $0 != "#" }), t.hasPrefix("#"), t.distance(from: t.startIndex, to: h) <= 6, t[h] == " " {
                flush()
                let n = t.distance(from: t.startIndex, to: h)
                let text = t[h...].trimmingCharacters(in: .whitespaces)
                let id = text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }.replacingOccurrences(of: " ", with: "-")
                out += "<h\(n) id=\"\(Review.esc(id))\">\(inline(text))</h\(n)>\n"; i += 1; continue
            }
            if ["---", "***", "___"].contains(t.replacingOccurrences(of: " ", with: "")) && para.isEmpty {
                out += "<hr>\n"; i += 1; continue
            }
            if t.hasPrefix(">") {
                flush()
                var q: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    q.append(String(lines[i].trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(in: .init(charactersIn: " "))); i += 1
                }
                out += "<blockquote>\(markdown(q.joined(separator: "\n")))</blockquote>\n"; continue
            }
            if t.hasPrefix("|"), i + 1 < lines.count, lines[i + 1].trimmingCharacters(in: .whitespaces).hasPrefix("|"),
               lines[i + 1].contains("-"), lines[i + 1].allSatisfy({ "|-: ".contains($0) }) {
                flush()
                func cells(_ s: String) -> [String] {
                    var c = s.trimmingCharacters(in: .whitespaces)
                    if c.hasPrefix("|") { c.removeFirst() }
                    if c.hasSuffix("|") { c.removeLast() }
                    return c.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                }
                out += "<table class=md><tr>" + cells(t).map { "<th>\(inline($0))</th>" }.joined() + "</tr>"
                i += 2
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    out += "<tr>" + cells(lines[i]).map { "<td>\(inline($0))</td>" }.joined() + "</tr>"; i += 1
                }
                out += "</table>\n"; continue
            }
            if listMarker(t) != nil {
                flush()
                let ordered = listMarker(t)!
                out += ordered ? "<ol>" : "<ul>"
                while i < lines.count {
                    let l = lines[i].trimmingCharacters(in: .whitespaces)
                    guard let o = listMarker(l), o == ordered else { break }
                    var item = String(l.drop(while: { $0 != " " }).dropFirst())
                    i += 1
                    // continuation lines and nested items, indented
                    var sub: [String] = []
                    while i < lines.count, lines[i].hasPrefix("  ") || lines[i].hasPrefix("\t"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        sub.append(lines[i].trimmingCharacters(in: .whitespaces).isEmpty ? "" : String(lines[i].drop(while: { $0 == " " || $0 == "\t" }))); i += 1
                    }
                    var box = ""
                    if item.hasPrefix("[ ] ") { box = "<input type=checkbox disabled>"; item.removeFirst(4) }
                    else if item.lowercased().hasPrefix("[x] ") { box = "<input type=checkbox checked disabled>"; item.removeFirst(4) }
                    let nested = sub.contains { listMarker($0) != nil }
                    out += "<li>\(box)\(inline(item))" + (sub.isEmpty ? "" : nested ? markdown(sub.joined(separator: "\n")) : " " + inline(sub.joined(separator: " "))) + "</li>"
                }
                out += ordered ? "</ol>\n" : "</ul>\n"; continue
            }
            para.append(t); i += 1
        }
        flush()
        return out
    }

    /// true for "1. ", false for "- " / "* " / "+ ", nil otherwise.
    static func listMarker(_ t: String) -> Bool? {
        if t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("+ ") { return false }
        let digits = t.prefix(while: \.isNumber)
        if !digits.isEmpty, digits.count < 10, t.dropFirst(digits.count).hasPrefix(". ") || t.dropFirst(digits.count).hasPrefix(") ") { return true }
        return nil
    }

    static func inline(_ s: String) -> String {
        // Code spans first, so nothing inside them is touched.
        var out = "", rest = Substring(s)
        while let a = rest.firstIndex(of: "`") {
            out += spans(String(rest[..<a]))
            let after = rest[rest.index(after: a)...]
            guard let b = after.firstIndex(of: "`") else { out += spans(String(rest[a...])); rest = ""; break }
            out += "<code>\(Review.esc(String(after[..<b])))</code>"
            rest = after[after.index(after: b)...]
        }
        return out + spans(String(rest))
    }

    private static func spans(_ s: String) -> String {
        var h = Review.esc(s)
        func sub(_ pattern: String, _ template: String) {
            h = (try? NSRegularExpression(pattern: pattern)).map {
                $0.stringByReplacingMatches(in: h, range: NSRange(h.startIndex..., in: h), withTemplate: template)
            } ?? h
        }
        sub(#"!\[([^\]]*)\]\(([^)\s]+)\)"#, "<img alt=\"$1\" src=\"$2\">")
        sub(#"\[([^\]]+)\]\(([^)\s]+)\)"#, "<a href=\"$2\">$1</a>")
        // A link may be web, mail or a file beside this one, never javascript: or data:.
        sub(#"(?i)<a href="(?!https?:|mailto:)[^"/?#]*:[^"]*">"#, "<a href=\"#\">")
        sub(#"(?<![\"=>])\b(https?://[^\s<]+[^\s<.,;:!?)])"#, "<a href=\"$1\">$1</a>")
        sub(#"\*\*([^*]+)\*\*"#, "<strong>$1</strong>")
        sub(#"__([^_]+)__"#, "<strong>$1</strong>")
        sub(#"(?<![\w*])\*([^*\s][^*]*)\*(?![\w*])"#, "<em>$1</em>")
        sub(#"(?<![\w_])_([^_\s][^_]*)_(?![\w_])"#, "<em>$1</em>")
        sub(#"~~([^~]+)~~"#, "<del>$1</del>")
        return h.replacingOccurrences(of: "\n", with: " ")
    }
}
