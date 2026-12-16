import Foundation

/// `jmux run app.py`: a file runs with the right tool for its language, picked by its extension, then its
/// shebang; a project's jmux.json can set its own under "runners". `jmux repl py` keeps a REPL in a pane.
enum Runner {
    /// Each extension's commands, best first: the first whose tool is installed wins. $file and $name are
    /// the file's name with and without its extension (the pane runs in its folder); $out is a scratch
    /// binary for compiled languages; arguments go on the end.
    static let table: [String: [(tool: String, cmd: String)]] = {
        var t: [String: [(String, String)]] = [
            "py": [("python3", "python3 -u $file"), ("python", "python -u $file")],
            "js": [("node", "node $file"), ("bun", "bun $file"), ("deno", "deno run $file")],
            "ts": [("bun", "bun $file"), ("deno", "deno run $file"), ("tsx", "tsx $file"), ("npx", "npx --yes tsx $file")],
            "rb": [("ruby", "ruby $file")],
            "php": [("php", "php $file")],
            "pl": [("perl", "perl $file")],
            "lua": [("lua", "lua $file"), ("luajit", "luajit $file")],
            "sh": [("bash", "bash $file")], "bash": [("bash", "bash $file")], "zsh": [("zsh", "zsh $file")], "fish": [("fish", "fish $file")],
            "swift": [("swift", "swift $file")],
            "go": [("go", "go run $file")],
            "rs": [("rustc", "rustc $file -o $out && $out")],
            "c": [("cc", "cc $file -o $out && $out")],
            "cpp": [("c++", "c++ -std=c++17 $file -o $out && $out")],
            "m": [("clang", "clang -fobjc-arc -framework Foundation $file -o $out && $out")],
            "mm": [("clang++", "clang++ -fobjc-arc -framework Foundation $file -o $out && $out")],
            "java": [("java", "java $file")],
            "kt": [("kotlinc", "kotlinc $file -include-runtime -d $out.jar && java -jar $out.jar")],
            "kts": [("kotlin", "kotlin $file"), ("kotlinc", "kotlinc -script $file")],
            "scala": [("scala-cli", "scala-cli run $file"), ("scala", "scala $file")],
            "groovy": [("groovy", "groovy $file")],
            "cs": [("dotnet", "dotnet script $file")], "csx": [("dotnet", "dotnet script $file")],
            "fsx": [("dotnet", "dotnet fsi $file")],
            "hs": [("runghc", "runghc $file"), ("stack", "stack runghc $file")],
            "ml": [("ocaml", "ocaml $file")],
            "ex": [("elixir", "elixir $file")], "exs": [("elixir", "elixir $file")],
            "erl": [("escript", "escript $file")],
            "clj": [("bb", "bb $file"), ("clojure", "clojure -M $file")],
            "r": [("Rscript", "Rscript $file")],
            "jl": [("julia", "julia $file")],
            "dart": [("dart", "dart run $file")],
            "nim": [("nim", "nim compile --run --hints:off $file")],
            "zig": [("zig", "zig run $file")],
            "cr": [("crystal", "crystal run $file")],
            "d": [("rdmd", "rdmd $file")],
            "v": [("v", "v run $file")],
            "ps1": [("pwsh", "pwsh -File $file")],
            "applescript": [("osascript", "osascript $file")], "scpt": [("osascript", "osascript $file")],
            "tcl": [("tclsh", "tclsh $file")],
            "scm": [("guile", "guile $file"), ("chez", "chez --script $file")],
            "rkt": [("racket", "racket $file")],
            "lisp": [("sbcl", "sbcl --script $file")], "cl": [("sbcl", "sbcl --script $file")],
            "coffee": [("coffee", "coffee $file")],
            "f90": [("gfortran", "gfortran $file -o $out && $out")], "f95": [("gfortran", "gfortran $file -o $out && $out")],
            "pas": [("fpc", "fpc -o$out $file && $out")],
            "awk": [("awk", "awk -f $file")],
            "sql": [("sqlite3", "sqlite3 :memory: < $file")],
        ]
        for (a, b) in [("mjs", "js"), ("cjs", "js"), ("mts", "ts"), ("cts", "ts"), ("cc", "cpp"), ("cxx", "cpp"), ("c++", "cpp"), ("R", "r")] { t[a] = t[b] }
        return t
    }()

    static let languages: [String: String] = [
        "py": "Python", "js": "JavaScript", "ts": "TypeScript", "rb": "Ruby", "php": "PHP", "pl": "Perl", "lua": "Lua", "swift": "Swift",
        "go": "Go", "rs": "Rust", "c": "C", "cpp": "C++", "m": "Objective-C", "java": "Java", "kt": "Kotlin", "scala": "Scala",
        "cs": "C#", "hs": "Haskell", "ml": "OCaml", "ex": "Elixir", "exs": "Elixir", "clj": "Clojure", "r": "R", "jl": "Julia",
        "dart": "Dart", "nim": "Nim", "zig": "Zig", "cr": "Crystal", "ps1": "PowerShell", "rkt": "Racket", "sql": "SQL",
    ]

    /// How to get a missing tool, for the error.
    static let hints: [String: String] = [
        "python3": "brew install python", "node": "brew install node", "bun": "brew install oven-sh/bun/bun", "deno": "brew install deno",
        "ruby": "brew install ruby", "php": "brew install php", "lua": "brew install lua", "go": "brew install go",
        "rustc": "install Rust from rustup.rs", "cc": "xcode-select --install", "c++": "xcode-select --install", "clang": "xcode-select --install",
        "swift": "xcode-select --install", "java": "brew install openjdk", "kotlinc": "brew install kotlin", "dotnet": "brew install dotnet",
        "runghc": "brew install ghc", "ocaml": "brew install ocaml", "elixir": "brew install elixir", "Rscript": "brew install r",
        "julia": "brew install julia", "dart": "brew install dart", "zig": "brew install zig", "nim": "brew install nim",
        "crystal": "brew install crystal", "pwsh": "brew install powershell", "racket": "brew install racket", "sbcl": "brew install sbcl",
        "sqlite3": "brew install sqlite", "bb": "brew install borkdude/brew/babashka", "gfortran": "brew install gcc",
    ]

    /// REPLs by language: `jmux repl py`.
    static let repls: [String: (title: String, cmds: [(tool: String, cmd: String)])] = {
        var r: [String: (String, [(String, String)])] = [
            "py": ("Python", [("ipython", "ipython"), ("python3", "python3"), ("python", "python")]),
            "js": ("Node", [("node", "node"), ("bun", "bun repl"), ("deno", "deno")]),
            "ts": ("TypeScript", [("bun", "bun repl"), ("deno", "deno"), ("npx", "npx --yes tsx")]),
            "rb": ("Ruby", [("irb", "irb")]),
            "swift": ("Swift", [("swift", "swift repl")]),
            "hs": ("Haskell", [("ghci", "ghci")]),
            "ex": ("Elixir", [("iex", "iex")]),
            "clj": ("Clojure", [("bb", "bb"), ("clj", "clj")]),
            "scala": ("Scala", [("scala-cli", "scala-cli repl"), ("scala", "scala")]),
            "lua": ("Lua", [("lua", "lua"), ("luajit", "luajit")]),
            "r": ("R", [("R", "R --quiet")]),
            "jl": ("Julia", [("julia", "julia")]),
            "ml": ("OCaml", [("utop", "utop"), ("ocaml", "ocaml")]),
            "php": ("PHP", [("php", "php -a")]),
            "java": ("Java", [("jshell", "jshell")]),
            "kt": ("Kotlin", [("kotlin", "kotlin"), ("kotlinc", "kotlinc")]),
            "sql": ("SQLite", [("sqlite3", "sqlite3")]),
            "sh": ("Bash", [("bash", "bash")]),
            "pl": ("Perl", [("perl", "perl -de0")]),
            "erl": ("Erlang", [("erl", "erl")]),
            "lisp": ("Lisp", [("sbcl", "sbcl")]),
            "rkt": ("Racket", [("racket", "racket")]),
            "go": ("Go", [("gore", "gore")]),
            "rs": ("Rust", [("evcxr", "evcxr")]),
        ]
        for (a, b) in [("python", "py"), ("node", "js"), ("javascript", "js"), ("typescript", "ts"), ("ruby", "rb"), ("haskell", "hs"),
                       ("elixir", "ex"), ("clojure", "clj"), ("julia", "jl"), ("ocaml", "ml"), ("kotlin", "kt"), ("sqlite", "sql"),
                       ("bash", "sh"), ("perl", "pl"), ("erlang", "erl"), ("racket", "rkt"), ("rust", "rs")] { r[a] = r[b] }
        return r
    }()

    /// A word the shell will read back as itself.
    static func quote(_ s: String) -> String {
        if !s.isEmpty, s.allSatisfy({ $0.isLetter || $0.isNumber || "._-+/=:@%,".contains($0) }) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The first of these tools on PATH.
    static func which(_ tool: String, path: String) -> String? {
        for d in path.split(separator: ":") {
            let p = String(d) + "/" + tool
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    /// jmux.json's "runners" here or above: {".py": "uv run $file"}.
    static func custom(from dir: String) -> [String: String] {
        var path = (dir as NSString).standardizingPath
        for _ in 0..<40 {
            if let d = try? Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("jmux.json")),
               let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                return o["runners"] as? [String: String] ?? [:]
            }
            if path == "/" { break }
            path = (path as NSString).deletingLastPathComponent
        }
        return [:]
    }

    enum Plan: Equatable { case shell(String), browser(String), preview(String), flow(String) }

    /// What running this file means.
    static func plan(file: String, args: [String], path: String, scratch: String) -> Result<Plan, SimError> {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: file, isDirectory: &isDir), !isDir.boolValue else { return .failure(SimError("no such file: \(file)")) }
        let base = (file as NSString).lastPathComponent, dir = (file as NSString).deletingLastPathComponent
        let rawExt = (base as NSString).pathExtension, ext = rawExt == "R" ? "R" : rawExt.lowercased()
        let name = (base as NSString).deletingPathExtension
        let out = (scratch as NSString).appendingPathComponent(name)
        func fill(_ t: String) -> String {
            var c = t.replacingOccurrences(of: "$file", with: quote(base)).replacingOccurrences(of: "$name", with: quote(name))
                .replacingOccurrences(of: "$dir", with: quote(dir)).replacingOccurrences(of: "$out", with: quote(out))
            let a = args.map(quote).joined(separator: " ")
            if c.contains("$args") { c = c.replacingOccurrences(of: "$args", with: a) } else if !a.isEmpty { c += " " + a }
            return c
        }
        let own = custom(from: dir)
        if let t = own["." + ext] ?? own[ext] { return .success(.shell(fill(t))) }
        switch ext {
        case "html", "htm": return .success(.browser(file))
        case "md", "markdown", "png", "jpg", "jpeg", "gif", "svg", "webp": return .success(.preview(file))
        case "flow": return .success(.flow(file))
        default: break
        }
        // A Rust file in a Cargo project runs the project.
        if ext == "rs", which("cargo", path: path) != nil {
            var d = dir
            for _ in 0..<20 where d != "/" {
                if fm.fileExists(atPath: d + "/Cargo.toml") { return .success(.shell(fill("cargo run --quiet"))) }
                d = (d as NSString).deletingLastPathComponent
            }
        }
        if let options = table[ext] {
            if let o = options.first(where: { which($0.tool, path: path) != nil }) { return .success(.shell(fill(o.cmd))) }
            let tools = options.map(\.tool)
            let hint = tools.compactMap { hints[$0] }.first.map { ": \($0)" } ?? ""
            let lang = languages[ext].map { "\($0) files need " } ?? ".\(ext) files need "
            return .failure(SimError(lang + tools.joined(separator: " or ") + hint))
        }
        if let t = Pack.runner(ext) ?? Pack.runner(rawExt) { return .success(.shell(fill(t))) }
        // A shebang says what to run it with.
        if let h = try? FileHandle(forReadingFrom: URL(fileURLWithPath: file)), let d = try? h.read(upToCount: 256),
           let s = String(data: d, encoding: .utf8), s.hasPrefix("#!") {
            let line = s.dropFirst(2).prefix { $0 != "\n" }.trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { return .success(.shell(fill(line + " $file"))) }
        }
        let shown = ext.isEmpty ? base : ".\(ext) files"
        return .failure(SimError("jmux doesn't know how to run \(shown): add a runner to jmux.json, like \"runners\": {\".\(ext.isEmpty ? "x" : ext)\": \"tool $file\"}"))
    }
}

extension AppState {
    /// The pane for this run, reused when it's still there, else a new one to the right.
    func runPane(_ title: String, cwd: String) -> (pane: Pane, fresh: Bool)? {
        guard let ws = selected else { return nil }
        if let p = ws.panes.first(where: { $0.name == title && $0.url == nil }) { return (p, false) }
        // Runs and REPLs stack in one column on the right: the first splits off to the right, the rest go under it.
        if let last = ws.panes.last(where: { $0.url == nil && ($0.name?.hasPrefix("▶ ") == true || $0.name?.hasSuffix(" REPL") == true) }) {
            ws.focused = last
            split(vertical: true, cwd: cwd)
            // Share the column's height evenly rather than halving the last pane each time.
            if let col = ws.root.leaf(for: ws.focused)?.parent, col.vertical, !col.tabbed {
                col.fractions = Array(repeating: 1 / CGFloat(col.children.count), count: col.children.count)
                onLayoutChange?(); save()
            }
        } else {
            split(vertical: false, cwd: cwd)
        }
        let p = ws.focused
        p.name = title
        return (p, true)
    }

    /// Type into a new pane once its shell has drawn a prompt (up to 3 seconds), so the text isn't
    /// echoed once by the terminal and again by the shell.
    func sendWhenReady(_ p: Pane, _ text: String, tries: Int = 60) {
        let shown = String(decoding: p.view.term.getTerminal().getBufferAsData(), as: UTF8.self)
        if tries <= 0 || !shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { p.view.term.send(txt: text) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.sendWhenReady(p, text, tries: tries - 1) }
    }

    /// Type once the pane has shown something new and then stayed the same for 0.4 seconds (up to 10).
    private func sendWhenQuiet(_ p: Pane, _ text: String, last: String, quiet: Int, tries: Int) {
        let shown = String(decoding: p.view.term.getTerminal().getBufferAsData(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = shown.components(separatedBy: "\n").count
        let still = shown == last && lines >= 2
        if tries <= 0 || (still && quiet >= 7) { return p.view.term.send(txt: text) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.sendWhenQuiet(p, text, last: shown, quiet: still ? quiet + 1 : 0, tries: tries - 1)
        }
    }

    /// `jmux run <file>`: the reply for the CLI.
    func runFile(_ file: String, args: [String], path: String) -> String {
        let scratch = (NSTemporaryDirectory() as NSString).appendingPathComponent("jmux-run")
        try? FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true)
        switch Runner.plan(file: file, args: args, path: path, scratch: scratch) {
        case .failure(let e): return "error: " + e.message
        case .success(.browser(let f)):
            openBrowser(URL(fileURLWithPath: f))
            return "opened \((f as NSString).lastPathComponent) in a browser pane"
        case .success(.preview(let f)):
            _ = openPreview(f)
            return "previewing \((f as NSString).lastPathComponent)"
        case .success(.flow(let f)):
            let cli = Bundle.main.resourceURL?.appendingPathComponent("bin/jmux").path ?? "jmux"
            return start(f, Runner.quote(cli) + " flow run " + Runner.quote((f as NSString).lastPathComponent))
        case .success(.shell(let cmd)):
            return start(file, cmd)
        }
    }

    private func start(_ file: String, _ cmd: String) -> String {
        let dir = (file as NSString).deletingLastPathComponent
        guard let (p, fresh) = runPane("▶ " + (file as NSString).lastPathComponent, cwd: dir) else { return "error: no workspace" }
        let line = (fresh || p.cwd == dir ? "" : "cd \(Runner.quote(dir)) && ") + cmd
        if fresh { sendWhenReady(p, line + "\r") } else {
            // Stop the last run, then go again.
            p.view.term.send(txt: "\u{3}")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { p.view.term.send(txt: "clear; " + line + "\r") }
        }
        emit("run", pane: p, detail: cmd)
        return "running \(cmd)\t\(p.id.uuidString)"
    }

    /// `jmux repl <lang> [code]`: a REPL pane per language, reused; code is typed into it.
    func repl(_ lang: String, code: String, path: String) -> String {
        let key = lang.lowercased()
        guard let r = Runner.repls[key] else {
            return "error: no REPL for \(lang) (try: py, js, ts, rb, swift, hs, ex, clj, scala, lua, r, jl, ml, php, java, kt, sql, sh, pl)"
        }
        guard let o = r.cmds.first(where: { Runner.which($0.tool, path: path) != nil }) else {
            let tools = r.cmds.map(\.tool)
            return "error: a \(r.title) REPL needs " + tools.joined(separator: " or ") + (tools.compactMap { Runner.hints[$0] }.first.map { ": \($0)" } ?? "")
        }
        guard let cwd = selected?.focused.cwd, let (p, fresh) = runPane("\(r.title) REPL", cwd: cwd) else { return "error: no workspace" }
        let typed = code.isEmpty ? "" : (code.hasSuffix("\n") ? String(code.dropLast()) : code).replacingOccurrences(of: "\n", with: "\r") + "\r"
        if fresh {
            sendWhenReady(p, o.cmd + "\r")
            emit("run", pane: p, detail: o.cmd)
            // Some REPLs (irb) drop what was typed before they started: wait until it has drawn its prompt
            // and gone quiet.
            if !typed.isEmpty { sendWhenQuiet(p, typed, last: "", quiet: 0, tries: 200) }
        } else if !typed.isEmpty { p.view.term.send(txt: typed) }
        return "\(fresh ? "started" : code.isEmpty ? "found" : "sent to") \(r.title) REPL (\(o.cmd))\t\(p.id.uuidString)"
    }
}
