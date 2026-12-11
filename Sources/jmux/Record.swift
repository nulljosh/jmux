import AppKit
import IOKit.pwr_mgt

/// Records a pane's output as an asciicast v2 file (play it with `asciinema play`).
final class Recorder {
    let url: URL
    private let handle: FileHandle
    private let start = Date()
    /// Bytes of a UTF-8 character split across two reads, held for the next one.
    private var carry: [UInt8] = []

    init?(url: URL, cols: Int, rows: Int, title: String) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: url.path, contents: nil), let h = try? FileHandle(forWritingTo: url) else { return nil }
        self.url = url
        handle = h
        let header: [String: Any] = ["version": 2, "width": cols, "height": rows, "timestamp": Int(start.timeIntervalSince1970),
                                     "title": title, "env": ["TERM": "xterm-256color", "SHELL": ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"]]
        write(header)
    }

    func output(_ bytes: ArraySlice<UInt8>) {
        var data = carry + bytes
        carry = []
        // Hold back an incomplete UTF-8 sequence at the end.
        var cut = data.count
        for back in 1...min(3, data.count) {
            let b = data[data.count - back]
            if b & 0xC0 == 0x80 { continue }                  // continuation byte: keep looking
            let need = b >= 0xF0 ? 4 : b >= 0xE0 ? 3 : b >= 0xC0 ? 2 : 1
            if need > back { cut = data.count - back }
            break
        }
        if cut < data.count { carry = Array(data[cut...]); data = Array(data[..<cut]) }
        guard !data.isEmpty else { return }
        let text = String(decoding: data, as: UTF8.self)
        write([Date().timeIntervalSince(start).rounded(toPlaces: 6), "o", text])
    }

    func stop() { try? handle.close() }

    private func write(_ obj: Any) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
        handle.write(d + Data([10]))
    }
}

private extension Double {
    func rounded(toPlaces p: Int) -> Double { let m = pow(10, Double(p)); return (self * m).rounded() / m }
}

extension AppState {
    // MARK: recording

    /// Start recording a pane to `path` (default ~/Movies/jmux/<workspace> <date>.cast). Returns the file.
    func startRecording(_ p: Pane, to path: String? = nil) -> String {
        if let r = p.recorder { return r.url.path }
        let t = p.view.term.getTerminal()
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = (p.workspace?.displayName ?? "jmux").replacingOccurrences(of: "/", with: "-")
        let url = path.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? URL(fileURLWithPath: Home.path).appendingPathComponent("Movies/jmux/\(name) \(f.string(from: Date())).cast")
        guard let r = Recorder(url: url, cols: t.cols, rows: t.rows, title: name) else { return "error: can't write \(url.path)" }
        p.recorder = r
        p.view.term.onOutput = { [weak r] bytes in r?.output(bytes) }
        p.workspace?.objectWillChange.send()
        objectWillChange.send()
        return url.path
    }

    func stopRecording(_ p: Pane) -> String {
        guard let r = p.recorder else { return "error: not recording" }
        r.stop()
        p.recorder = nil
        p.view.term.onOutput = nil
        p.workspace?.objectWillChange.send()
        objectWillChange.send()
        return r.url.path
    }

    // MARK: keep awake

    /// While any agent is working (and `keep-awake` isn't off), the Mac doesn't idle-sleep. The display still can.
    func updateKeepAwake() {
        let working = workspaces.flatMap(\.panes).filter { $0.agent == .working }.count
        let want = working > 0 && (ConfigFile.value("keep-awake") ?? "true") != "false"
        if want, awakeAssertion == 0 {
            var id: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "jmux: agents are working" as CFString, &id) == kIOReturnSuccess { awakeAssertion = id }
        } else if !want, awakeAssertion != 0 {
            IOPMAssertionRelease(awakeAssertion)
            awakeAssertion = 0
        }
    }

    var awakeStatus: String {
        let working = workspaces.flatMap(\.panes).filter { $0.agent == .working }.count
        return awakeAssertion != 0 ? "on\t\(working) working" : "off"
    }
}
