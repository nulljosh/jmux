import AppKit
import CryptoKit
import SwiftUI

/// 81 to 90: packs. A folder with a pack.json and, next to it, any of plugins/, themes/ and flows/, plus runners in the
/// pack.json itself. `jmux pack add` takes one from a folder, from GitHub or from the catalog. What you read in the review
/// is what gets installed, byte for byte: it's fetched once, kept aside under its hash, and moved into place on your yes.
struct Pack {
    struct Info: Codable {
        var name: String, version: String
        var about: String?, by: String?
        var jmux: String?                // the oldest jmux it works with
        var runners: [String: String]?   // {".zig": "zig run $file"}
    }
    struct Installed: Codable { var version: String, source: String, hash: String, key: String?, at: Date }
    struct Entry: Codable {              // one line of the catalog
        var name: String, version: String, about: String, by: String, url: String, hash: String, key: String?, has: String
    }
    struct Catalog: Codable { var packs: [Entry] }
    struct Signature: Codable { var key: String, sig: String }

    let dir: URL, info: Info
    let files: [String: String]          // path in the pack → sha256, without the signature itself
    let hash: String
    let key: String?                     // whose signature it carries, checked

    var plugins: [String] { files.keys.filter { $0.hasPrefix("plugins/") }.sorted() }
    var themes: [String] { files.keys.filter { $0.hasPrefix("themes/") }.sorted().map { String($0.dropFirst(7)) } }
    var flows: [String] { files.keys.filter { $0.hasPrefix("flows/") && $0.hasSuffix(".flow") }.sorted().map { String($0.dropFirst(6).dropLast(5)) } }
    var has: String {
        func n(_ c: Int, _ s: String) -> String? { c == 0 ? nil : "\(c) \(s)\(c == 1 ? "" : "s")" }
        return [n(plugins.count, "plugin"), n(themes.count, "theme"), n(info.runners?.count ?? 0, "runner"), n(flows.count, "flow")].compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: Where they live

    static var root: String { (ConfigFile.path as NSString).deletingLastPathComponent + "/packs" }
    static func folder(_ name: String) -> String { root + "/" + name }
    static let nameRule = "^[a-z0-9][a-z0-9-]{0,39}$"

    static var installed: [String: Installed] {
        get { (try? Data(contentsOf: URL(fileURLWithPath: root + "/installed.json"))).flatMap { try? JSONDecoder().decode([String: Installed].self, from: $0) } ?? [:] }
        set {
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
            try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
            try? e.encode(newValue).write(to: URL(fileURLWithPath: root + "/installed.json"), options: .atomic)
        }
    }
    /// The installed packs' own folders called `sub` ("plugins", "themes").
    static func folders(_ sub: String) -> [String] { installed.keys.sorted().map { folder($0) + "/" + sub } }
    /// Runners for files jmux has no tool of its own for.
    static func runner(_ ext: String) -> String? {
        for n in installed.keys.sorted() {
            guard let d = try? Data(contentsOf: URL(fileURLWithPath: folder(n) + "/pack.json")), let i = try? JSONDecoder().decode(Info.self, from: d) else { continue }
            if let c = i.runners?["." + ext] { return c }
        }
        return nil
    }
    /// `include web/no-errors`: the flow no-errors of the pack web.
    static func flow(_ name: String) -> String? {
        let p = name.split(separator: "/", maxSplits: 1).map(String.init)
        guard p.count == 2, installed[p[0]] != nil, !p[1].contains("..") else { return nil }
        let f = folder(p[0]) + "/flows/" + (p[1].hasSuffix(".flow") ? p[1] : p[1] + ".flow")
        return FileManager.default.fileExists(atPath: f) ? f : nil
    }
    /// The pack a flow file belongs to, as its folder.
    static func owner(_ file: String) -> String? {
        let f = (file as NSString).standardizingPath, r = (root as NSString).standardizingPath + "/"
        guard f.hasPrefix(r), let n = f.dropFirst(r.count).split(separator: "/").first, installed[String(n)] != nil else { return nil }
        return r + n + "/"
    }

    // MARK: Reading one

    /// What in a folder belongs to a pack. Links are left out: they could point anywhere.
    static func contents(_ dir: URL) -> Result<[String], SimError> {
        let fm = FileManager.default
        func type(_ p: String) -> FileAttributeType? { (try? fm.attributesOfItem(atPath: dir.appendingPathComponent(p).path))?[.type] as? FileAttributeType }
        var out: [String] = [], size = 0
        for top in ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() {
            if ["pack.json", "pack.sig", "README.md", "LICENSE"].contains(top), type(top) == .typeRegular { out.append(top) }
            guard ["plugins", "themes", "flows"].contains(top), type(top) == .typeDirectory else { continue }
            guard let e = fm.enumerator(atPath: dir.appendingPathComponent(top).path) else { continue }
            for case let f as String in e {
                let p = top + "/" + f
                if f.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { continue }
                if type(p) == .typeDirectory { if top != "flows" { return .failure(SimError("\(p) is a folder: \(top)/ holds files only")) }; continue }
                guard type(p) == .typeRegular else { return .failure(SimError("\(p) is a link: a pack has to carry its files itself")) }
                guard !p.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return .failure(SimError("a file in \(top)/ has a name that can't be shown")) }
                out.append(p)
            }
        }
        for p in out { size += ((try? fm.attributesOfItem(atPath: dir.appendingPathComponent(p).path))?[.size] as? Int) ?? 0 }
        if out.count > 300 { return .failure(SimError("more than 300 files")) }
        if size > 5_000_000 { return .failure(SimError("more than 5 MB")) }
        return .success(out)
    }

    static func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    static func read(_ dir: URL) -> Result<Pack, SimError> {
        func no(_ m: String) -> Result<Pack, SimError> { .failure(SimError(m)) }
        guard let d = try? Data(contentsOf: dir.appendingPathComponent("pack.json")) else { return no("no pack.json there (jmux pack new starts one)") }
        guard let info = try? JSONDecoder().decode(Info.self, from: d) else { return no("pack.json needs a \"name\" and a \"version\", both in quotes") }
        func plain(_ s: String?) -> Bool { !(s ?? "").unicodeScalars.contains { $0.value < 32 || (127...159).contains($0.value) || (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value) } }
        guard info.name.range(of: nameRule, options: .regularExpression) != nil else { return no("the name is lowercase letters, numbers and dashes, 40 at most") }
        guard info.version.range(of: "^[0-9]+(\\.[0-9]+){0,2}$", options: .regularExpression) != nil else { return no("the version is numbers, like 1.0.0") }
        guard plain(info.about), plain(info.by), (info.about ?? "").count <= 120, (info.by ?? "").count <= 60 else { return no("\"about\" is one line of at most 120 letters, \"by\" of 60") }
        // 11.0 to 100.1 were minor releases under inflated numbers (10.1.0 resumed the line): packs asking for them are fine.
        if let v = info.jmux, newer(v, than: appVersion), !(11...100).contains(Int(v.prefix { $0 != "." }) ?? 0) { return no("\(info.name) needs jmux \(v) or newer (this is \(appVersion))") }
        for (ext, cmd) in info.runners ?? [:] {
            guard ext.range(of: "^\\.[A-Za-z0-9_+-]{1,12}$", options: .regularExpression) != nil, plain(cmd), ["$file", "$dir", "$name"].contains(where: cmd.contains) else { return no("a runner is like \".zig\": \"zig run $file\"") }
        }
        let list: [String]
        switch contents(dir) { case .failure(let e): return .failure(e); case .success(let l): list = l }
        var files: [String: String] = [:]
        for p in list where p != "pack.sig" {
            guard let d = try? Data(contentsOf: dir.appendingPathComponent(p)) else { return no("can't read \(p)") }
            files[p] = sha(d)
            if p.hasPrefix("themes/"), let bad = themeProblem(String(decoding: d, as: UTF8.self)) { return no("\(p): \(bad)") }
            if p.hasPrefix("plugins/"), !p.hasSuffix(".sh"), !d.starts(with: Data("#!".utf8)) { return no("\(p) is neither a .sh file nor starts with #!") }
        }
        let hash = sha(Data(files.sorted { $0.key < $1.key }.map { "\($0.key)\0\($0.value)\n" }.joined().utf8))
        var key: String?
        if list.contains("pack.sig") {
            guard let s = (try? Data(contentsOf: dir.appendingPathComponent("pack.sig"))).flatMap({ try? JSONDecoder().decode(Signature.self, from: $0) }),
                  let k = Data(base64Encoded: s.key), let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: k),
                  let sig = Data(base64Encoded: s.sig), pub.isValidSignature(sig, for: signed(hash)) else { return no("its signature doesn't match what's in it: someone changed it after it was signed") }
            key = k.base64EncodedString()
        }
        let p = Pack(dir: dir, info: info, files: files, hash: hash, key: key)
        return p.has.isEmpty ? no("there's nothing in it: no plugins, themes, flows or runners") : .success(p)
    }

    /// A theme sets colours and nothing else (a Ghostty theme file could also set the shell that jmux starts).
    static func themeProblem(_ text: String) -> String? {
        let ok: Set = ["palette", "background", "foreground", "cursor-color", "cursor-text", "selection-background", "selection-foreground"]
        for l in text.components(separatedBy: .newlines) {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") { continue }
            let k = t.split(separator: "=", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            if !ok.contains(k) { return "a theme sets colours only, not \(k.prefix(30))" }
        }
        return nil
    }

    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
    static var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    // MARK: Signing

    static func signed(_ hash: String) -> Data { Data("jmux pack 1\n\(hash)".utf8) }
    /// A key as people compare it: 3f2a 91bc 07de.
    static func short(_ key: String) -> String {
        let h = Array(sha(Data(base64Encoded: key) ?? Data()).prefix(12))
        return stride(from: 0, to: 12, by: 4).map { String(h[$0..<$0 + 4]) }.joined(separator: " ")
    }
    static var keyPath: String { ProcessInfo.processInfo.environment["JMUX_PACK_KEY"] ?? supportDir + "/pack-key" }
    static var supportDir = NSTemporaryDirectory()   // set when jmux starts
    /// Your key, made the first time you sign.
    static func privateKey() -> Curve25519.Signing.PrivateKey? {
        if let t = try? String(contentsOfFile: keyPath, encoding: .utf8) {   // one that can't be read is never written over
            return Data(base64Encoded: t.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { try? Curve25519.Signing.PrivateKey(rawRepresentation: $0) }
        }
        guard !FileManager.default.fileExists(atPath: keyPath) else { return nil }
        let k = Curve25519.Signing.PrivateKey()
        return FileManager.default.createFile(atPath: keyPath, contents: Data((k.rawRepresentation.base64EncodedString() + "\n").utf8), attributes: [.posixPermissions: 0o600]) ? k : nil
    }
    func sign() -> Result<String, SimError> {
        guard let k = Self.privateKey(), let s = try? k.signature(for: Self.signed(hash)) else { return .failure(SimError("can't read or make your key at \(Self.keyPath)")) }
        let key = k.publicKey.rawRepresentation.base64EncodedString()
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let d = try? e.encode(Signature(key: key, sig: s.base64EncodedString())), (try? d.write(to: dir.appendingPathComponent("pack.sig"), options: .atomic)) != nil else { return .failure(SimError("can't write pack.sig")) }
        return .success(key)
    }

    // MARK: Fetching

    /// https only, 5 MB at most. (file: is for the checks.)
    static func fetch(_ url: String, seconds: Int = 60) -> Result<Data, SimError> {
        guard url.hasPrefix("https://") || (AppState.qa && url.hasPrefix("file://")) else { return .failure(SimError("only https addresses")) }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        p.arguments = ["-q", "-fsSL", "--proto", AppState.qa ? "=https,file" : "=https", "--proto-redir", "=https", "--max-filesize", "5000000", "-m", String(seconds), "-A", "jmux", "--", url]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return .failure(SimError("can't run curl")) }
        var d = Data()
        while case let c = out.fileHandleForReading.availableData, !c.isEmpty { d.append(c); if d.count > 5_000_000 { p.terminate(); break } }
        p.waitUntilExit()
        guard p.terminationStatus == 0, d.count <= 5_000_000 else {
            return .failure(SimError([22, 37].contains(p.terminationStatus) ? "nothing at \(url)" : d.count > 5_000_000 || p.terminationStatus == 63 ? "more than 5 MB" : "can't reach \(url)"))
        }
        return .success(d)
    }

    static var catalogURL: String { ProcessInfo.processInfo.environment["JMUX_CATALOG"] ?? ConfigFile.value("catalog") ?? "https://jmux.jaybulb.com/catalog/index.json" }
    /// The catalog, or the last one seen when there's no network.
    static func catalog() -> Result<[Entry], SimError> {
        let kept = URL(fileURLWithPath: root + "/.catalog.json")
        switch fetch(catalogURL, seconds: 10) {
        case .success(let d):
            guard let c = try? JSONDecoder().decode(Catalog.self, from: d) else { return .failure(SimError("the catalog at \(catalogURL) can't be read")) }
            try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
            try? d.write(to: kept, options: .atomic)
            return .success(c.packs)
        case .failure(let e):
            guard let d = try? Data(contentsOf: kept), let c = try? JSONDecoder().decode(Catalog.self, from: d) else { return .failure(e) }
            return .success(c.packs)
        }
    }

    /// Unpack an archive into a folder of its own and find the pack in it.
    static func unpack(_ d: Data, sub: String, into tmp: URL) -> Result<URL, SimError> {
        let fm = FileManager.default, file = tmp.appendingPathComponent("pack.tar.gz"), out = tmp.appendingPathComponent("x")
        guard (try? fm.createDirectory(at: out, withIntermediateDirectories: true)) != nil, (try? d.write(to: file)) != nil else { return .failure(SimError("can't write to \(tmp.path)")) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        p.arguments = ["-xzf", file.path, "-C", out.path, "--no-same-owner"]
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return .failure(SimError("can't run tar")) }
        // Five megabytes can unpack to a great many more.
        let limit = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: limit)
        p.waitUntilExit(); limit.cancel()
        guard p.terminationStatus == 0 else { return .failure(SimError("the archive can't be unpacked")) }
        var at = out
        if !fm.fileExists(atPath: at.appendingPathComponent("pack.json").path), let one = (try? fm.contentsOfDirectory(atPath: out.path))?.filter({ !$0.hasPrefix(".") }), one.count == 1 { at = out.appendingPathComponent(one[0]) }
        if !sub.isEmpty { at = at.appendingPathComponent(sub) }
        guard at.resolvingSymlinksInPath().path.hasPrefix(out.resolvingSymlinksInPath().path) else { return .failure(SimError("the archive can't be unpacked")) }
        return .success(at)
    }

    /// Fetch a pack and keep it aside under its hash. From: a folder, owner/repo[/folder][@tag], or a name in the catalog.
    static func stage(_ source: String) -> Result<(pack: Pack, source: String), SimError> {
        let fm = FileManager.default
        let tmp = URL(fileURLWithPath: root + "/.staging/" + UUID().uuidString)
        defer { try? fm.removeItem(at: tmp) }
        var from: URL, said = source, entry: Entry?
        if source.hasPrefix("/") { from = URL(fileURLWithPath: source) }
        else if source.contains("/") {
            let at = source.split(separator: "@", maxSplits: 1).map(String.init), parts = at[0].split(separator: "/").map(String.init), ref = at.count > 1 ? at[1] : "HEAD"
            guard parts.count >= 2, (parts + ref.split(separator: "/").map(String.init)).allSatisfy({ $0.range(of: "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil && $0 != ".." }) else { return .failure(SimError("from GitHub it's owner/repo, owner/repo/folder or owner/repo@tag")) }
            let host = AppState.qa ? ProcessInfo.processInfo.environment["JMUX_PACK_HOST"] ?? "" : "https://codeload.github.com"
            switch fetch("\(host)/\(parts[0])/\(parts[1])/tar.gz/\(ref)") {
            case .failure(let e): return .failure(e.message.hasPrefix("nothing at") ? SimError("no public repo \(parts[0])/\(parts[1])" + (at.count > 1 ? " with \(ref)" : "")) : e)
            case .success(let d): switch unpack(d, sub: parts.dropFirst(2).joined(separator: "/"), into: tmp) { case .failure(let e): return .failure(e); case .success(let u): from = u }
            }
        } else {
            let list: [Entry]
            switch catalog() { case .failure(let e): return .failure(e); case .success(let l): list = l }
            guard let e = list.first(where: { $0.name == source }) else {
                return .failure(SimError("no pack called \(source) in the catalog" + (Flow.closest(source, list.map(\.name)).map { ". Did you mean \($0)?" } ?? " (jmux pack search)")))
            }
            entry = e; said = "catalog"
            switch fetch(e.url) { case .failure(let e): return .failure(e); case .success(let d): switch unpack(d, sub: "", into: tmp) { case .failure(let e): return .failure(e); case .success(let u): from = u } }
        }
        let first: Pack
        switch read(from) { case .failure(let e): return .failure(e); case .success(let p): first = p }
        if let e = entry, e.name != first.info.name || e.hash != first.hash || e.key != first.key { return .failure(SimError("\(source) isn't what the catalog says it is, so nothing was installed")) }
        // Copied file by file, only what was read and hashed; then read again where it stays.
        let kept = URL(fileURLWithPath: root + "/.staging/" + first.hash.prefix(12))
        try? fm.removeItem(at: kept)
        for p in first.files.keys + (first.key == nil ? [] : ["pack.sig"]) {
            let to = kept.appendingPathComponent(p)
            try? fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let d = try? Data(contentsOf: from.appendingPathComponent(p)), fm.createFile(atPath: to.path, contents: d, attributes: [.posixPermissions: p.hasPrefix("plugins/") ? 0o755 : 0o644]) else { return .failure(SimError("can't write to \(kept.path)")) }
        }
        try? Data(said.utf8).write(to: URL(fileURLWithPath: kept.path + ".from"))
        return read(kept).flatMap { $0.hash == first.hash ? .success(($0, said)) : .failure(SimError("it changed while it was being read")) }
    }

    /// The same files, signature and source as what's installed: nothing left to do.
    func isInstalled(from source: String) -> Bool {
        guard let i = Self.installed[info.name] else { return false }
        return i.hash == hash && i.key == key && i.source == source
    }

    // MARK: The review

    /// What you're saying yes to: who it's from, what runs by itself and what runs when you ask.
    func review(_ source: String) -> String {
        let old = Self.installed[info.name]
        var out = ["\(info.name) \(info.version)" + (info.by.map { " by \($0)" } ?? "")]
        if let a = info.about { out.append(a) }
        out.append("From \(source == "catalog" ? "the jmux catalog" : source.hasPrefix("/") ? source : "github.com/" + source)")
        if let k = key { out.append("Signed by \(Self.short(k))" + (old?.key == k ? ", like the one you have" : "")) } else { out.append("Not signed") }
        if let o = old {
            if o.hash == hash { out.append("You already have exactly this.") } else {
                let was = (try? Self.read(URL(fileURLWithPath: Self.folder(info.name))).get())?.files ?? [:]
                let diff = Set(was.keys).union(files.keys).filter { was[$0] != files[$0] }.sorted()
                out.append("Replaces \(o.version)" + (o.source == source ? "" : ", which came from \(o.source == "catalog" ? "the jmux catalog" : o.source)") + ". Different: \(diff.prefix(8).joined(separator: ", "))\(diff.count > 8 ? " and \(diff.count - 8) more" : "")")
            }
        }
        if !plugins.isEmpty {
            out += ["", "Runs by itself, as you, in each workspace's folder:"]
            for p in plugins {
                let f = String(p.dropFirst(8)), n = (try? String(contentsOf: dir.appendingPathComponent(p), encoding: .utf8))?.split(separator: "\n").count
                out.append("  \(f)  every \(TaskHistory.time(PluginHost.every(f)))" + (n.map { ", \($0) lines" } ?? ", not a text file"))
            }
        }
        if let r = info.runners, !r.isEmpty { out += ["", "Runs when you run such a file:"] + r.sorted { $0.key < $1.key }.map { "  \($0.key)  \($0.value)" } }
        if !flows.isEmpty {
            out += ["", "Runs when one of your flows includes it:"]
            for f in flows {
                let t = (try? String(contentsOf: dir.appendingPathComponent("flows/\(f).flow"), encoding: .utf8)) ?? ""
                let uses = Set(t.split(separator: "\n").compactMap { $0.split(separator: " ").first.map(String.init) }).intersection(["browser", "sim", "mac"]).sorted()
                out.append("  \(info.name)/\(f)" + (uses.isEmpty ? "" : "  (\(uses.map { ["browser": "browser", "sim": "simulator", "mac": "clicks and types in your Mac's apps"][$0]! }.joined(separator: ", ")))"))
            }
        }
        if !themes.isEmpty { out += ["", "Themes: " + themes.joined(separator: ", ")] }
        return out.joined(separator: "\n")
    }

    /// The staged pack with this id becomes the installed one. The one it replaces is kept, for `jmux pack back`.
    static func install(_ id: String, newKey: Bool) -> Result<Pack, SimError> {
        let fm = FileManager.default, at = URL(fileURLWithPath: root + "/.staging/" + id)
        guard id.range(of: "^[0-9a-f]{12}$", options: .regularExpression) != nil, fm.fileExists(atPath: at.path) else { return .failure(SimError("nothing under \(id.prefix(20)): start with jmux pack add")) }
        let p: Pack
        switch read(at) { case .failure(let e): return .failure(e); case .success(let x): p = x }
        guard p.hash.hasPrefix(id) else { return .failure(SimError("those files changed since you looked: jmux pack add it again")) }
        let name = p.info.name, source = (try? String(contentsOfFile: at.path + ".from", encoding: .utf8)) ?? ""
        var all = installed
        if let o = all[name], let k = o.key, k != p.key, !newKey {
            return .failure(SimError("the \(name) you have is signed by \(short(k)), this one \(p.key.map { "by \(short($0))" } ?? "by nobody"). If its author told you the key changed, add --new-key"))
        }
        let to = folder(name), old = root + "/.old/" + name
        if all[name]?.hash == p.hash {   // the same files: only who signed them or where they came from is new
            for f in ["pack.sig"] where p.key != nil { try? fm.removeItem(atPath: to + "/" + f); try? fm.copyItem(atPath: at.path + "/" + f, toPath: to + "/" + f) }
        } else if let o = all[name] {
            try? fm.removeItem(atPath: old); try? fm.createDirectory(atPath: root + "/.old", withIntermediateDirectories: true)
            guard (try? fm.moveItem(atPath: to, toPath: old)) != nil || !fm.fileExists(atPath: to) else { return .failure(SimError("can't replace \(to)")) }
            try? JSONEncoder().encode(o).write(to: URL(fileURLWithPath: old + ".json"))
        } else if fm.fileExists(atPath: to) { return .failure(SimError("\(to) is in the way")) }
        guard all[name]?.hash == p.hash || (try? fm.moveItem(atPath: at.path, toPath: to)) != nil else {
            if all[name] != nil { try? fm.moveItem(atPath: old, toPath: to) }
            return .failure(SimError("can't write \(to)"))
        }
        all[name] = Installed(version: p.info.version, source: source, hash: p.hash, key: p.key, at: Date())
        installed = all
        try? fm.removeItem(atPath: root + "/.staging")
        return .success(p)
    }

    static func remove(_ name: String) -> SimError? {
        guard installed[name] != nil else { return SimError("no pack called \(name) is installed (jmux pack)") }
        var all = installed; all[name] = nil; installed = all
        for p in [folder(name), root + "/.old/" + name, root + "/.old/" + name + ".json"] { try? FileManager.default.removeItem(atPath: p) }
        return nil
    }

    /// The version before the last update, and the one you leave takes its place.
    static func back(_ name: String) -> Result<String, SimError> {
        let fm = FileManager.default, old = root + "/.old/" + name
        guard let now = installed[name] else { return .failure(SimError("no pack called \(name) is installed (jmux pack)")) }
        guard let was = (try? Data(contentsOf: URL(fileURLWithPath: old + ".json"))).flatMap({ try? JSONDecoder().decode(Installed.self, from: $0) }), fm.fileExists(atPath: old) else { return .failure(SimError("no older \(name) to go back to")) }
        let swap = root + "/.old/" + UUID().uuidString
        guard (try? fm.moveItem(atPath: folder(name), toPath: swap)) != nil, (try? fm.moveItem(atPath: old, toPath: folder(name))) != nil else { return .failure(SimError("can't swap them")) }
        try? fm.moveItem(atPath: swap, toPath: old)
        try? JSONEncoder().encode(now).write(to: URL(fileURLWithPath: old + ".json"))
        var all = installed; all[name] = was; installed = all
        return .success(was.version)
    }

    /// Installed packs with something newer where they came from: name, the version you have, the new one.
    static func updates() -> [(name: String, have: String, new: String, source: String)] {
        let list = installed.contains { $0.value.source == "catalog" } ? (try? catalog().get()) ?? [] : []
        return installed.sorted { $0.key < $1.key }.compactMap { n, i in
            if i.source == "catalog" { return list.first { $0.name == n && newer($0.version, than: i.version) }.map { (n, i.version, $0.version, n) } }
            guard let s = try? stage(i.source).get(), s.pack.info.name == n, newer(s.pack.info.version, than: i.version) else { return nil }
            return (n, i.version, s.pack.info.version, i.source)
        }
    }

    static func starter(_ dir: URL) -> SimError? {
        let name = dir.lastPathComponent, fm = FileManager.default
        guard name.range(of: nameRule, options: .regularExpression) != nil else { return SimError("the name is lowercase letters, numbers and dashes, 40 at most") }
        guard !fm.fileExists(atPath: dir.path) else { return SimError("\(dir.path) exists") }
        for d in ["plugins", "themes", "flows"] { try? fm.createDirectory(at: dir.appendingPathComponent(d), withIntermediateDirectories: true) }
        let json = "{\n  \"name\": \"\(name)\",\n  \"version\": \"1.0.0\",\n  \"about\": \"What it adds, in a line\",\n  \"by\": \"\",\n  \"jmux\": \"\(appVersion)\",\n  \"runners\": {}\n}\n"
        let plugin = "#!/bin/sh\n# Runs every 30 s in each workspace's folder. Line 1 is the badge on its row (empty: none).\ngit rev-parse --git-dir >/dev/null 2>&1 || exit 0\nn=$(git stash list | wc -l | tr -d ' ')\n[ \"$n\" = 0 ] || echo \"$n stashed | color=teal\"\n"
        let flow = "# include \(name)/opens URL=http://localhost:3000\nbrowser open ${URL}\nbrowser expect count h1 1\n"
        guard (try? json.write(to: dir.appendingPathComponent("pack.json"), atomically: true, encoding: .utf8)) != nil,
              fm.createFile(atPath: dir.path + "/plugins/stash.30s.sh", contents: Data(plugin.utf8), attributes: [.posixPermissions: 0o755]),
              (try? flow.write(to: dir.appendingPathComponent("flows/opens.flow"), atomically: true, encoding: .utf8)) != nil else { return SimError("can't write to \(dir.path)") }
        return nil
    }
}

extension AppDelegate {
    /// pack [list] | stage <source> | install <id> [new-key] | remove | search | updates | back | check | sign | new | entry | window
    func packCommand(_ f: [String], reply: @escaping (String) -> Void) {
        func a(_ i: Int) -> String { f.count > i ? f[i] : "" }
        func off<T>(_ work: @escaping () -> T, _ then: @escaping (T) -> Void) { DispatchQueue.global(qos: .userInitiated).async { let r = work(); DispatchQueue.main.async { then(r) } } }
        switch a(1) {
        case "", "list":
            reply(Pack.installed.sorted { $0.key < $1.key }.map { n, i in
                let p = try? Pack.read(URL(fileURLWithPath: Pack.folder(n))).get()
                return [n, i.version, p?.has ?? "can't be read", i.source, i.key.map(Pack.short) ?? ""].joined(separator: "\t")
            }.joined(separator: "\n"))
        case "stage":
            off({ Pack.stage(a(2)).map { ("\($0.pack.hash.prefix(12))\t\($0.pack.info.name)\t\($0.pack.info.version)\t\($0.pack.isInstalled(from: $0.source) ? "same" : "new")", $0.pack.review($0.source)) } }) {
                switch $0 { case .failure(let e): reply("error: \(e.message)"); case .success(let (head, text)): reply(head + "\n" + text) }
            }
        case "install":
            switch Pack.install(a(2), newKey: a(3) == "new-key") {
            case .failure(let e): reply("error: \(e.message)")
            case .success(let p): packsChanged(); reply("\(p.info.name) \(p.info.version) is installed: \(p.has)")
            }
        case "remove":
            if let e = Pack.remove(a(2)) { reply("error: \(e.message)") } else { packsChanged(); reply("removed \(a(2))") }
        case "back":
            switch Pack.back(a(2)) { case .failure(let e): reply("error: \(e.message)"); case .success(let v): packsChanged(); reply("back to \(a(2)) \(v)") }
        case "search":
            let words = a(2).lowercased().split(separator: " ")
            off({ Pack.catalog() }) {
                switch $0 {
                case .failure(let e): reply("error: \(e.message)")
                case .success(let l):
                    let have = Pack.installed
                    reply(l.filter { e in words.allSatisfy { "\(e.name) \(e.about) \(e.by) \(e.has)".lowercased().contains($0) } }
                        .map { [$0.name, $0.version, $0.about, $0.has, have[$0.name].map { "have \($0.version)" } ?? ""].joined(separator: "\t") }.joined(separator: "\n"))
                }
            }
        case "updates": off({ Pack.updates() }) { reply($0.map { "\($0.name)\t\($0.have)\t\($0.new)\t\($0.source)" }.joined(separator: "\n")) }
        case "check":
            switch Pack.read(URL(fileURLWithPath: a(2))) {
            case .failure(let e): reply("error: \(e.message)")
            case .success(let p): reply("\(p.info.name) \(p.info.version): \(p.has)\(p.key.map { ", signed by \(Pack.short($0))" } ?? ", not signed")")
            }
        case "sign":
            switch Pack.read(URL(fileURLWithPath: a(2))) {
            case .failure(let e) where !e.message.hasPrefix("its signature"): reply("error: \(e.message)")
            case .success, .failure:
                try? FileManager.default.removeItem(atPath: a(2) + "/pack.sig")   // an old one, from before your changes
                switch Pack.read(URL(fileURLWithPath: a(2))).flatMap({ $0.sign() }) { case .failure(let e): reply("error: \(e.message)"); case .success(let k): reply("signed by \(Pack.short(k))") }
            }
        case "new": if let e = Pack.starter(URL(fileURLWithPath: a(2))) { reply("error: \(e.message)") } else { reply(a(2)) }
        case "entry": // entry <folder> <address of its archive>
            switch Pack.read(URL(fileURLWithPath: a(2))) {
            case .failure(let e): reply("error: \(e.message)")
            case .success(let p):
                let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                let x = Pack.Entry(name: p.info.name, version: p.info.version, about: p.info.about ?? "", by: p.info.by ?? "", url: a(3), hash: p.hash, key: p.key, has: p.has)
                reply((try? e.encode(x)).map { String(decoding: $0, as: UTF8.self) } ?? "error: can't write it")
            }
        case "window": showPacks(nil); reply("ok")
        default: reply("error: pack [list|search|add|remove|update|back|new|check|sign|submit|window]")
        }
    }

    private func packsChanged() {
        _ = state.plugins.scan(force: true)
        state.pluginTick()
        NotificationCenter.default.post(name: PacksView.changed, object: nil)
    }

    /// Window → Packs.
    @objc func showPacks(_ sender: Any?) {
        if packsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 520), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Packs"
            w.appearance = Theme.appearance
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: PacksView(send: { [weak self] f, r in self?.packCommand(["pack"] + f, reply: r) }))
            w.setContentSize(NSSize(width: 860, height: 520))
            w.center()
            packsWindow = w
        }
        if AppState.qa { packsWindow?.setFrameOrigin(NSPoint(x: -9000, y: -6000)); packsWindow?.orderBack(nil) }
        else { packsWindow?.makeKeyAndOrderFront(nil) }
    }
}

/// The catalog and what you have, side by side with what a pack would run before you say yes to it.
struct PacksView: View {
    static let changed = Notification.Name("jmux.packs")
    struct Row: Identifiable { let id: String; var about = "", has = "", version = "", have: String? }
    let send: ([String], @escaping (String) -> Void) -> Void
    @State private var rows: [Row] = []
    @State private var picked: String?
    @State private var find = ""
    @State private var review: (name: String, id: String, text: String, same: Bool)?
    @State private var said = ""
    @State private var busy = false

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                TextField("Find a pack", text: $find).textFieldStyle(.roundedBorder).padding(10)
                List(shown, selection: $picked) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(r.id).lineLimit(1)
                            Spacer(minLength: 0)
                            if let h = r.have { Text(Pack.newer(r.version, than: h) ? "Update" : "Installed").font(.caption).foregroundStyle(Pack.newer(r.version, than: h) ? Color.orange : .secondary) }
                        }
                        Text(r.about.isEmpty ? r.has : r.about).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }.padding(.vertical, 4).tag(r.id)
                }.listStyle(.inset)
            }.frame(minWidth: 250, idealWidth: 290, maxWidth: 380)
            detail.frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 680, minHeight: 360)
        .onAppear(perform: read)
        .onReceive(NotificationCenter.default.publisher(for: Self.changed)) { _ in read() }
        .onChange(of: picked) { _ in look() }
    }

    private var shown: [Row] { find.isEmpty ? rows : rows.filter { "\($0.id) \($0.about) \($0.has)".localizedCaseInsensitiveContains(find) } }

    @ViewBuilder private var detail: some View {
        if let r = rows.first(where: { $0.id == picked }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(r.id).font(.title3.weight(.semibold))
                        Text(r.have.map { "You have \($0)" } ?? r.has).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if r.have != nil { Button("Remove") { act(["remove", r.id]) } }
                    if let v = review, v.name == r.id, !v.same { Button(r.have == nil ? "Install" : "Update") { act(["install", v.id]) }.keyboardShortcut(.defaultAction) }
                }.padding(.horizontal, 18).padding(.vertical, 14)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if busy { ProgressView().controlSize(.small) }
                        if !said.isEmpty { Text(said).foregroundStyle(said.hasPrefix("error") ? Color.red : .secondary) }
                        if let v = review, v.name == r.id { Text(v.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
                }
            }
        } else {
            VStack(spacing: 8) {
                Text(rows.isEmpty ? "No packs to show" : "Plugins, themes, runners and flows").font(.title3.weight(.semibold))
                Text(said.isEmpty ? "Pick one to see what it would run." : said).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func read() {
        send(["list"]) { have in
            var all = have.split(separator: "\n").map { l -> Row in
                let f = l.components(separatedBy: "\t")
                return Row(id: f[0], has: f.count > 2 ? f[2] : "", version: f.count > 1 ? f[1] : "", have: f.count > 1 ? f[1] : nil)
            }
            send(["search"]) { r in
                if r.hasPrefix("error") { said = r } else {
                    for l in r.split(separator: "\n") {
                        let f = l.components(separatedBy: "\t"); guard f.count > 3 else { continue }
                        if let i = all.firstIndex(where: { $0.id == f[0] }) { all[i].about = f[2]; all[i].version = f[1] } else { all.append(Row(id: f[0], about: f[2], has: f[3], version: f[1])) }
                    }
                }
                rows = all.sorted { $0.id < $1.id }
                if picked == nil { picked = rows.first?.id } else { look() }
            }
        }
    }

    private func look() {
        guard let n = picked else { return }
        review = nil; busy = true
        send(["stage", Pack.installed[n].map { $0.source == "catalog" ? n : $0.source } ?? n]) { r in
            guard n == picked else { return }
            busy = false
            let parts = r.split(separator: "\n", maxSplits: 1).map(String.init), f = (parts.first ?? "").components(separatedBy: "\t")
            if r.hasPrefix("error") { said = r } else if f.count > 3, parts.count > 1 { said = ""; review = (n, f[0], parts[1], f[3] == "same") }
        }
    }

    private func act(_ f: [String]) { send(f) { said = $0 } }
}
