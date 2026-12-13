import Foundation

/// The review pane (⌥⌘D): the workspace's uncommitted changes as a page. Click a line to comment on it;
/// "Send to agent" hands the comments to the workspace's agent as one message.
enum Review {
    struct Line { let kind: Character; let old: Int?; let new: Int?; let text: String }
    struct File { let path: String; var lines: [Line] = []; var added = 0; var removed = 0 }

    /// What a review covers: everything uncommitted, only what's staged, or the whole branch since it left its base.
    enum Scope: Equatable { case uncommitted, staged, branch(String) }

    /// The branch a pull request would merge into: the remote's default, else main or master, whichever exists.
    static func base(in dir: String) -> String? {
        let git = { (a: [String]) in (AppState.run("/usr/bin/git", ["-C", dir] + a) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let head = git(["symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD"])
        return ([head] + ["main", "master"]).first { !$0.isEmpty && !git(["rev-parse", "--verify", "--quiet", $0 + "^{commit}"]).isEmpty }
    }

    /// The scope's changes, parsed per file. nil when the base branch isn't there.
    static func files(in dir: String, scope: Scope) -> [File]? {
        let diff = ["-C", dir, "diff", "--no-color", "--no-ext-diff", "-U3"]
        switch scope {
        case .uncommitted: return files(in: dir)
        case .staged: return parse(AppState.run("/usr/bin/git", diff + ["--cached"]) ?? "")
        case .branch(let base):
            // From where the branch left its base to the working tree, so uncommitted work counts too.
            guard !base.hasPrefix("-") else { return nil }
            let from = (AppState.run("/usr/bin/git", ["-C", dir, "merge-base", base, "HEAD"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !from.isEmpty else { return nil }
            return parse(AppState.run("/usr/bin/git", diff + [from]) ?? "") + untracked(in: dir)
        }
    }

    /// `git diff HEAD` plus untracked files, parsed per file.
    static func files(in dir: String) -> [File] {
        var out = AppState.run("/usr/bin/git", ["-C", dir, "diff", "HEAD", "--no-color", "--no-ext-diff", "-U3"]) ?? ""
        if out.isEmpty { out = AppState.run("/usr/bin/git", ["-C", dir, "diff", "--no-color", "--no-ext-diff", "-U3"]) ?? "" }  // no commits yet
        return parse(out) + untracked(in: dir)
    }

    private static func untracked(in dir: String) -> [File] {
        var files: [File] = []
        let untracked = (AppState.run("/usr/bin/git", ["-C", dir, "ls-files", "--others", "--exclude-standard"]) ?? "")
            .split(separator: "\n").map(String.init)
        for path in untracked.prefix(50) {
            guard let data = FileManager.default.contents(atPath: (dir as NSString).appendingPathComponent(path)),
                  !data.prefix(8000).contains(0) else { continue }
            var f = File(path: path)
            for (i, l) in String(decoding: data, as: UTF8.self).components(separatedBy: "\n").prefix(2000).enumerated() {
                f.lines.append(Line(kind: "+", old: nil, new: i + 1, text: l)); f.added += 1
            }
            if f.lines.last?.text == "" { f.lines.removeLast(); f.added -= 1 }
            files.append(f)
        }
        return files
    }

    static func parse(_ diff: String) -> [File] {
        var files: [File] = []
        var cur: File?
        var o = 0, n = 0
        for raw in diff.components(separatedBy: "\n") {
            if raw.hasPrefix("diff --git ") {
                if let c = cur { files.append(c) }
                // "diff --git a/x b/x": the b/ side names the file as it is now.
                let path = raw.components(separatedBy: " b/").last ?? raw
                cur = File(path: path)
                continue
            }
            guard cur != nil else { continue }
            if raw.hasPrefix("+++ ") || raw.hasPrefix("--- ") || raw.hasPrefix("index ") || raw.hasPrefix("new file") || raw.hasPrefix("deleted file") { continue }
            if raw.hasPrefix("@@") {
                // @@ -o,len +n,len @@ context
                let parts = raw.split(separator: " ")
                if parts.count > 2 {
                    o = Int(parts[1].dropFirst().split(separator: ",").first ?? "") ?? 0
                    n = Int(parts[2].dropFirst().split(separator: ",").first ?? "") ?? 0
                }
                cur!.lines.append(Line(kind: "@", old: nil, new: nil, text: raw))
                continue
            }
            switch raw.first {
            case "+": cur!.lines.append(Line(kind: "+", old: nil, new: n, text: String(raw.dropFirst()))); n += 1; cur!.added += 1
            case "-": cur!.lines.append(Line(kind: "-", old: o, new: nil, text: String(raw.dropFirst()))); o += 1; cur!.removed += 1
            case " ": cur!.lines.append(Line(kind: " ", old: o, new: n, text: String(raw.dropFirst()))); o += 1; n += 1
            default: break
            }
        }
        if let c = cur { files.append(c) }
        return files
    }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func html(_ files: [File], title: String, empty: String = "No uncommitted changes.") -> String {
        var body = ""
        for (fi, f) in files.enumerated() {
            body += "<section><h2><span class=path>\(esc(f.path))</span><span class=stat><b class=a>+\(f.added)</b> <b class=r>−\(f.removed)</b></span></h2><table>"
            for (li, l) in f.lines.enumerated() {
                if l.kind == "@" { body += "<tr class=hunk><td colspan=3>\(esc(l.text))</td></tr>"; continue }
                let cls = l.kind == "+" ? "add" : l.kind == "-" ? "del" : "ctx"
                let ref = l.new.map { "\(f.path):\($0)" } ?? "\(f.path) (removed line \(l.old ?? 0))"
                body += "<tr class=\(cls) id=l\(fi)-\(li) data-ref=\"\(esc(ref))\"><td class=n>\(l.old.map(String.init) ?? "")</td><td class=n>\(l.new.map(String.init) ?? "")</td><td class=code>\(esc(l.text).isEmpty ? " " : esc(l.text))</td></tr>"
            }
            body += "</table></section>"
        }
        if files.isEmpty { body = "<p class=empty>\(esc(empty))</p>" }
        let added = files.reduce(0) { $0 + $1.added }, removed = files.reduce(0) { $0 + $1.removed }
        return """
        <!DOCTYPE html><html><head><meta charset=utf-8><title>Review · \(esc(title))</title><style>
        :root{color-scheme:dark}
        body{margin:0;background:#1e1f29;color:#d7d9e0;font:13px -apple-system,system-ui,sans-serif}
        header{position:sticky;top:0;z-index:2;display:flex;gap:12px;align-items:center;padding:10px 16px;background:#262733;border-bottom:1px solid #34364a}
        header h1{font-size:13px;margin:0;font-weight:600;flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis}
        header>*{white-space:nowrap}
        header .stat{color:#8b8fa3}
        button{font:inherit;border:0;border-radius:6px;padding:5px 12px;background:#3b82f6;color:#fff;cursor:pointer}
        button.ghost{background:#34364a;color:#d7d9e0}
        button:disabled{opacity:.4;cursor:default}
        section{margin:12px 16px;border:1px solid #34364a;border-radius:8px;overflow:hidden}
        h2{display:flex;justify-content:space-between;margin:0;padding:8px 12px;background:#262733;font:600 12px ui-monospace,Menlo,monospace}
        .a{color:#4ade80}.r{color:#f87171}
        table{border-collapse:collapse;width:100%;font:12px/1.5 ui-monospace,Menlo,monospace}
        td.n{width:1%;min-width:36px;padding:0 8px;text-align:right;color:#6b6f85;user-select:none;cursor:pointer}
        td.code{white-space:pre-wrap;word-break:break-all;padding:0 10px}
        tr.add{background:rgba(74,222,128,.10)} tr.del{background:rgba(248,113,113,.10)}
        tr.hunk td{color:#7c82a6;background:#23243a;padding:2px 10px}
        tr:not(.hunk):hover td.n{color:#d7d9e0}
        tr.comment td{background:#262733;padding:8px 10px}
        textarea{width:100%;box-sizing:border-box;min-height:52px;background:#1e1f29;color:#d7d9e0;border:1px solid #3b82f6;border-radius:6px;padding:6px;font:13px -apple-system,system-ui,sans-serif}
        .empty{padding:40px;text-align:center;color:#8b8fa3}
        #toast{color:#8b8fa3}
        </style></head><body>
        <header><h1>Review · \(esc(title))</h1><span class=stat>\(files.count) file\(files.count == 1 ? "" : "s") · <b class=a>+\(added)</b> <b class=r>−\(removed)</b></span>
        <span id=toast></span><button class=ghost onclick="location.reload()">Refresh</button><button id=send disabled onclick="send()">Send to agent</button></header>
        \(body)
        <script>
        function rows(){return [...document.querySelectorAll('tr.comment')]}
        function update(){const n=rows().filter(r=>r.querySelector('textarea').value.trim()).length;const b=document.getElementById('send');b.disabled=!n;b.textContent=n?'Send '+n+' comment'+(n>1?'s':'')+' to agent':'Send to agent'}
        function comment(tr){
          const next=tr.nextElementSibling;
          if(next&&next.classList.contains('comment')){next.querySelector('textarea').focus();return}
          const c=document.createElement('tr');c.className='comment';c.dataset.ref=tr.dataset.ref;
          c.innerHTML='<td colspan=3><textarea placeholder="Comment on '+tr.dataset.ref.replace(/"/g,'&quot;')+'"></textarea></td>';
          tr.after(c);const t=c.querySelector('textarea');t.oninput=update;
          t.onkeydown=e=>{if(e.key==='Escape'&&!t.value.trim()){c.remove();update()}if(e.key==='Enter'&&e.metaKey)send()};t.focus()
        }
        document.addEventListener('click',e=>{const tr=e.target.closest('tr[data-ref]');if(tr&&!tr.classList.contains('comment')&&e.target.closest('td.n,td.code')&&!getSelection().toString())comment(tr)});
        function send(){
          const cs=rows().map(r=>({ref:r.dataset.ref,text:r.querySelector('textarea').value.trim()})).filter(c=>c.text);
          if(!cs.length)return;
          window.webkit.messageHandlers.jmux.postMessage({type:'review',comments:cs});
        }
        function sent(state){rows().forEach(r=>r.remove());update();document.getElementById('toast').textContent=state==='delivered'?'Sent':'Queued'}
        </script></body></html>
        """
    }

    /// The comments as one message for the agent.
    static func message(_ comments: [(ref: String, text: String)]) -> String {
        "Review comments on your changes:\n" + comments.map { "- \($0.ref): \($0.text)" }.joined(separator: "\n")
    }
}
