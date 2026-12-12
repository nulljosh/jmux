import Foundation

/// A helper process jmux keeps running: it prints a ready line, then answers one command per line with
/// "ok", "ok <data>", "soft <why>" (an error that keeps the helper) or "error <why>" (it's replaced).
/// It starts on first use; one that died is started again on the next command.
final class Helper {
    private let q: DispatchQueue
    private let path: String, args: [String], env: [String: String]
    /// "the simulator helper": for errors.
    private let what: String
    /// Whether the first line means it's ready.
    private let check: (String) -> Bool
    private var proc: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()
    /// Its ready line (read on the helper's queue).
    private(set) var first = ""

    init(path: String, args: [String] = [], env: [String: String] = ProcessInfo.processInfo.environment, what: String,
         check: @escaping (String) -> Bool = { $0 == "ready" }) {
        self.path = path; self.args = args; self.env = env; self.what = what; self.check = check
        q = DispatchQueue(label: "jmux.helper." + (path as NSString).lastPathComponent)
    }

    var stopped: String { "error: \(what) stopped" }

    /// Build commands once it's ready, then send them in order. done runs on the main thread with the
    /// last reply ("ok", or "ok " and data) or the first "error: …".
    func run(_ make: @escaping () -> Result<[String], SimError>, done: @escaping (String) -> Void) {
        q.async {
            var reply = "ok"
            // A helper that died since the last command (killed, or its device went away) is
            // replaced once, as long as nothing reached it yet.
            for attempt in 0..<2 {
                if let e = self.start() { reply = e; break }
                switch make() {
                case .failure(let e): reply = "error: " + e.message
                case .success(let cmds):
                    reply = "ok"
                    for (i, c) in cmds.enumerated() {
                        let r = self.call(c)
                        if r == "ok" || r.hasPrefix("ok ") { reply = r; continue }
                        reply = r
                        if r == self.stopped, i == 0, attempt == 0 { reply = "" }
                        break
                    }
                }
                if !reply.isEmpty { break }
            }
            DispatchQueue.main.async { done(reply) }
        }
    }

    /// Start it if it isn't running: its ready line, or why not.
    func ensure(_ done: @escaping (Result<String, SimError>) -> Void) {
        q.async {
            let r: Result<String, SimError> = self.start().map { .failure(SimError(String($0.dropFirst(7)))) } ?? .success(self.first)
            DispatchQueue.main.async { done(r) }
        }
    }

    func stop() {
        q.async { self.quit() }
    }

    private func quit() {
        if let p = proc, p.isRunning { p.terminate() }
        try? input?.close()
        proc = nil; input = nil; output = nil; buffer = Data()
    }

    private func start() -> String? {
        if let p = proc, p.isRunning { return nil }
        quit()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.environment = env
        let i = Pipe(), o = Pipe()
        p.standardInput = i; p.standardOutput = o; p.standardError = FileHandle.nullDevice
        // A helper that died must give an error on write, not SIGPIPE jmux.
        _ = fcntl(i.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try p.run() } catch { return "error: can't run \(path)" }
        proc = p; input = i.fileHandleForWriting; output = o.fileHandleForReading
        let line = readLine(timeout: 30) ?? "error \(what) didn't start"
        guard check(line) else {
            quit()
            return "error: " + (line.hasPrefix("error ") ? String(line.dropFirst(6)) : line)
        }
        first = line
        return nil
    }

    private func call(_ cmd: String) -> String {
        guard let input, (try? input.write(contentsOf: Data((cmd + "\n").utf8))) != nil,
              let r = readLine(timeout: 30) else { quit(); return stopped }
        if r == "ok" || r.hasPrefix("ok ") { return r }
        if r.hasPrefix("soft ") { return "error: " + r.dropFirst(5) }
        quit()
        return "error: " + (r.hasPrefix("error ") ? String(r.dropFirst(6)) : r)
    }

    /// One line from the helper; a helper that hangs is stopped, which ends the read.
    private func readLine(timeout: Double) -> String? {
        let p = proc
        let dog = DispatchWorkItem { if p?.isRunning == true { p?.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: dog)
        defer { dog.cancel() }
        while true {
            if let nl = buffer.firstIndex(of: 10) {
                let line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
                buffer = Data(buffer[buffer.index(after: nl)...])
                return line
            }
            guard let d = output?.availableData, !d.isEmpty else { return nil }
            buffer.append(d)
        }
    }
}
