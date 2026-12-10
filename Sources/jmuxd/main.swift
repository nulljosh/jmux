// jmuxd: keeps jmux's shells running when the app quits, crashes or updates (like dtach).
//
//   jmuxd attach <session> -- <argv0> <exe> [args…]   run in a pane: create the session or reattach to it
//   jmuxd list                                          sessions and their shell pids
//   jmuxd kill <session>                                end one session (closing a pane)
//   jmuxd serve                                         the daemon itself; attach starts it when needed
//
// The daemon owns each shell's pty and keeps its recent output. A pane runs a thin attach client
// that relays bytes both ways, so when the app goes away only the clients die. On reattach the
// daemon replays the saved output and resizes the pty, which makes full-screen programs redraw.
//
// Frames on the socket: 1 type byte, 4-byte big-endian length, payload.
//   client → daemon: h hello (tab fields), d input, w "cols rows", k kill <sid>, l list
//   daemon → client: p shell pid, d output, x exit code

import Darwin
import Foundation
import SwiftTerm

let ringCap = 512 * 1024
let env = ProcessInfo.processInfo.environment

func socketPath() -> String {
    if let s = env["JMUXD_SOCKET"], !s.isEmpty { return s }
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("jmux")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("jmuxd.sock").path
}

func frame(_ t: Character, _ d: [UInt8]) -> [UInt8] {
    let n = UInt32(d.count)
    return [t.asciiValue!, UInt8(n >> 24 & 0xff), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)] + d
}

/// Pull whole frames off the front of a buffer.
func takeFrames(_ buf: inout [UInt8]) -> [(Character, [UInt8])] {
    var out: [(Character, [UInt8])] = []
    var i = 0
    while buf.count - i >= 5 {
        let n = Int(buf[i + 1]) << 24 | Int(buf[i + 2]) << 16 | Int(buf[i + 3]) << 8 | Int(buf[i + 4])
        guard buf.count - i - 5 >= n else { break }
        out.append((Character(UnicodeScalar(buf[i])), Array(buf[(i + 5)..<(i + 5 + n)])))
        i += 5 + n
    }
    if i > 0 { buf.removeFirst(i) }
    return out
}

func setNonBlocking(_ fd: Int32) { _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) }
func noSigPipe(_ fd: Int32) { var one: Int32 = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) }

func sockaddr(_ path: String) -> sockaddr_un {
    var a = sockaddr_un()
    a.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8.prefix(103))
    withUnsafeMutableBytes(of: &a.sun_path) { b in b.copyBytes(from: bytes); b[bytes.count] = 0 }
    return a
}

func connectDaemon() -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var a = sockaddr(socketPath())
    let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: Darwin.sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    if ok != 0 { close(fd); return nil }
    noSigPipe(fd)
    return fd
}

/// Blocking write of everything (client side, and small control replies).
@discardableResult
func writeAll(_ fd: Int32, _ b: [UInt8]) -> Bool {
    var off = 0
    while off < b.count {
        let n = b.withUnsafeBufferPointer { write(fd, $0.baseAddress! + off, b.count - off) }
        if n < 0 { if errno == EINTR || errno == EAGAIN { usleep(500); continue }; return false }
        off += n
    }
    return true
}

func readSome(_ fd: Int32) -> [UInt8]? {
    var b = [UInt8](repeating: 0, count: 65536)
    let n = read(fd, &b, b.count)
    if n > 0 { return Array(b[0..<n]) }
    if n < 0 && (errno == EAGAIN || errno == EINTR) { return [] }
    return nil
}

// MARK: daemon

final class Conn {
    let fd: Int32
    var inbuf: [UInt8] = []
    var out: [UInt8] = []
    var sid: String?
    var closeAfterFlush = false
    init(fd: Int32) { self.fd = fd }
}

final class Session {
    let id: String
    let pid: pid_t
    let master: Int32
    var ring: [UInt8] = []
    var pendingInput: [UInt8] = []
    weak var client: Conn?
    init(id: String, pid: pid_t, master: Int32) { self.id = id; self.pid = pid; self.master = master }
}

func serve() -> Never {
    signal(SIGINT, SIG_DFL); signal(SIGQUIT, SIG_DFL); signal(SIGHUP, SIG_IGN)
    let path = socketPath()
    // One daemon per socket: the loser of a start-up race just leaves.
    let lock = open(path + ".lock", O_CREAT | O_RDWR, 0o600)
    if lock < 0 || flock(lock, LOCK_EX | LOCK_NB) != 0 { exit(0) }
    if let fd = connectDaemon() { close(fd); exit(0) }
    unlink(path)
    let lfd = socket(AF_UNIX, SOCK_STREAM, 0)
    var a = sockaddr(path)
    let bound = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: Darwin.sockaddr.self, capacity: 1) { bind(lfd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    guard bound == 0, listen(lfd, 64) == 0 else { exit(1) }
    chmod(path, 0o600)
    setNonBlocking(lfd)
    signal(SIGHUP, SIG_DFL)  // children get the default; the daemon has no terminal to hang up anyway

    var conns: [Int32: Conn] = [:]
    var sessions: [String: Session] = [:]
    var idleSince: Date?

    func drop(_ c: Conn) {
        close(c.fd); conns[c.fd] = nil
        for s in sessions.values where s.client === c { s.client = nil }
    }
    func send(_ c: Conn, _ f: [UInt8]) {
        c.out += f
        if c.out.count > 8 * 1024 * 1024 { drop(c) }  // a client that stopped reading: it can reattach
    }
    func end(_ s: Session, code: Int32) {
        close(s.master)
        sessions[s.id] = nil
        if let c = s.client {
            send(c, frame("x", Array(String(code).utf8)))
            c.closeAfterFlush = true
        }
    }

    while true {
        var fds = [pollfd(fd: lfd, events: Int16(POLLIN), revents: 0)]
        for c in conns.values { fds.append(pollfd(fd: c.fd, events: Int16(POLLIN) | (c.out.isEmpty ? 0 : Int16(POLLOUT)), revents: 0)) }
        for s in sessions.values {
            fds.append(pollfd(fd: s.master, events: Int16(POLLIN) | (s.pendingInput.isEmpty ? 0 : Int16(POLLOUT)), revents: 0))
        }
        let r = poll(&fds, nfds_t(fds.count), 500)

        var st: Int32 = 0
        while case let pid = waitpid(-1, &st, WNOHANG), pid > 0 {
            if let s = sessions.values.first(where: { $0.pid == pid }) {
                // Drain what's left so the last lines reach the client.
                while let d = readSome(s.master), !d.isEmpty { if let c = s.client { send(c, frame("d", d)) } }
                end(s, code: (st & 0x7f) == 0 ? (st >> 8) & 0xff : 128 + (st & 0x7f))
            }
        }

        if r > 0 {
            for p in fds where p.revents != 0 {
                if p.fd == lfd {
                    while case let c = accept(lfd, nil, nil), c >= 0 {
                        noSigPipe(c); setNonBlocking(c)
                        conns[c] = Conn(fd: c)
                    }
                    continue
                }
                if let c = conns[p.fd] {
                    if p.revents & Int16(POLLOUT) != 0, !c.out.isEmpty {
                        let n = c.out.withUnsafeBufferPointer { write(c.fd, $0.baseAddress!, c.out.count) }
                        if n > 0 { c.out.removeFirst(n) } else if n < 0 && errno != EAGAIN && errno != EINTR { drop(c); continue }
                    }
                    if c.out.isEmpty && c.closeAfterFlush { drop(c); continue }
                    if p.revents & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
                        guard let d = readSome(c.fd) else { drop(c); continue }
                        c.inbuf += d
                        for (t, body) in takeFrames(&c.inbuf) {
                            switch t {
                            case "h":
                                let f = String(decoding: body, as: UTF8.self).components(separatedBy: "\t")
                                guard f.count >= 6 else { drop(c); break }
                                let sid = f[0]
                                var ws = winsize(ws_row: UInt16(f[2]) ?? 24, ws_col: UInt16(f[1]) ?? 80, ws_xpixel: 0, ws_ypixel: 0)
                                if let s = sessions[sid] {
                                    if let old = s.client, old !== c { drop(old) }
                                    s.client = c; c.sid = sid
                                    send(c, frame("p", Array(String(s.pid).utf8)))
                                    if !s.ring.isEmpty { send(c, frame("d", s.ring)) }
                                    _ = PseudoTerminalHelpers.setWinSize(masterPtyDescriptor: s.master, windowSize: &ws)
                                    kill(-s.pid, SIGWINCH)
                                } else {
                                    let argv = f[4].components(separatedBy: "\u{1f}")
                                    let envs = f[5].components(separatedBy: "\u{1f}").filter { !$0.isEmpty }
                                    guard argv.count >= 2,
                                          let (pid, master) = PseudoTerminalHelpers.fork(andExec: argv[1], args: [argv[0]] + argv.dropFirst(2),
                                                                                       env: envs, currentDirectory: f[3], desiredWindowSize: &ws)
                                    else { send(c, frame("x", Array("127".utf8))); c.closeAfterFlush = true; break }
                                    setNonBlocking(master)
                                    let s = Session(id: sid, pid: pid, master: master)
                                    s.client = c; c.sid = sid
                                    sessions[sid] = s
                                    send(c, frame("p", Array(String(pid).utf8)))
                                }
                            case "d":
                                if let sid = c.sid, let s = sessions[sid] { s.pendingInput += body }
                            case "w":
                                let v = String(decoding: body, as: UTF8.self).split(separator: " ").compactMap { UInt16($0) }
                                if v.count == 2, let sid = c.sid, let s = sessions[sid] {
                                    var ws = winsize(ws_row: v[1], ws_col: v[0], ws_xpixel: 0, ws_ypixel: 0)
                                    _ = PseudoTerminalHelpers.setWinSize(masterPtyDescriptor: s.master, windowSize: &ws)
                                }
                            case "k":
                                if let s = sessions[String(decoding: body, as: UTF8.self)] { kill(-s.pid, SIGHUP); kill(s.pid, SIGHUP) }
                                send(c, frame("x", Array("0".utf8))); c.closeAfterFlush = true
                            case "l":
                                let list = sessions.values.map { "\($0.id)\t\($0.pid)" }.sorted().joined(separator: "\n")
                                send(c, frame("d", Array(list.utf8))); send(c, frame("x", Array("0".utf8))); c.closeAfterFlush = true
                            default: break
                            }
                        }
                    }
                    continue
                }
                if let s = sessions.values.first(where: { $0.master == p.fd }) {
                    if p.revents & Int16(POLLOUT) != 0, !s.pendingInput.isEmpty {
                        let n = s.pendingInput.withUnsafeBufferPointer { write(s.master, $0.baseAddress!, s.pendingInput.count) }
                        if n > 0 { s.pendingInput.removeFirst(n) }
                    }
                    if p.revents & Int16(POLLIN) != 0, let d = readSome(s.master), !d.isEmpty {
                        s.ring += d
                        if s.ring.count > ringCap + 65536 { s.ring.removeFirst(s.ring.count - ringCap) }
                        if let c = s.client { send(c, frame("d", d)) }
                    }
                }
            }
        }

        if sessions.isEmpty && conns.isEmpty {
            if let t = idleSince, Date().timeIntervalSince(t) > 5 { unlink(path); exit(0) }
            if idleSince == nil { idleSince = Date() }
        } else { idleSince = nil }
    }
}

// MARK: client

var winchPipe: [Int32] = [-1, -1]

func spawnDaemon() {
    let me = Bundle.main.executablePath ?? CommandLine.arguments[0]
    var attr: posix_spawnattr_t?
    posix_spawnattr_init(&attr)
    posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
    var acts: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&acts)
    for fd: Int32 in [0, 1, 2] { posix_spawn_file_actions_addopen(&acts, fd, "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0) }
    var pid: pid_t = 0
    let args: [UnsafeMutablePointer<CChar>?] = [strdup(me), strdup("serve"), nil]
    let envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0)=\($1)") } + [nil]
    posix_spawn(&pid, me, &acts, &attr, args, envp)
    args.forEach { free($0) }; envp.forEach { free($0) }
}

func control(_ t: Character, _ body: String) -> (String, Int32) {
    guard let fd = connectDaemon() else { return ("", 1) }
    writeAll(fd, frame(t, Array(body.utf8)))
    var buf: [UInt8] = [], out = ""
    while let d = readSome(fd), !d.isEmpty {
        buf += d
        for (k, b) in takeFrames(&buf) {
            if k == "d" { out += String(decoding: b, as: UTF8.self) }
            if k == "x" { close(fd); return (out, Int32(String(decoding: b, as: UTF8.self)) ?? 0) }
        }
    }
    close(fd)
    return (out, 0)
}

func attach(_ sid: String, _ argv: [String]) -> Never {
    var fd = connectDaemon()
    if fd == nil {
        spawnDaemon()
        for _ in 0..<100 { usleep(20_000); fd = connectDaemon(); if fd != nil { break } }
    }
    guard let sock = fd else { FileHandle.standardError.write("jmuxd: can't reach the session daemon\n".data(using: .utf8)!); exit(1) }
    var ws = winsize()
    _ = ioctl(0, TIOCGWINSZ, &ws)
    let envs = env.filter { $0.key != "JMUXD_SESSION" }.map { "\($0)=\($1)" }.joined(separator: "\u{1f}")
    let hello = [sid, String(ws.ws_col == 0 ? 80 : ws.ws_col), String(ws.ws_row == 0 ? 24 : ws.ws_row),
                 FileManager.default.currentDirectoryPath, argv.joined(separator: "\u{1f}"), envs].joined(separator: "\t")
    writeAll(sock, frame("h", Array(hello.utf8)))

    var orig = termios()
    let isTTY = tcgetattr(0, &orig) == 0
    if isTTY { var raw = orig; cfmakeraw(&raw); tcsetattr(0, TCSANOW, &raw) }
    func finish(_ code: Int32) -> Never { if isTTY { var o = orig; tcsetattr(0, TCSANOW, &o) }; exit(code) }

    pipe(&winchPipe)
    signal(SIGWINCH) { _ in var b: UInt8 = 1; _ = write(winchPipe[1], &b, 1) }

    var buf: [UInt8] = []
    while true {
        var fds = [pollfd(fd: 0, events: Int16(POLLIN), revents: 0), pollfd(fd: sock, events: Int16(POLLIN), revents: 0),
                   pollfd(fd: winchPipe[0], events: Int16(POLLIN), revents: 0)]
        if poll(&fds, 3, -1) < 0 { if errno == EINTR { continue }; finish(1) }
        if fds[0].revents != 0 {
            guard let d = readSome(0) else { finish(0) }   // the pane closed or the app quit: the session lives on
            if !d.isEmpty { writeAll(sock, frame("d", d)) }
        }
        if fds[2].revents != 0 {
            var b = [UInt8](repeating: 0, count: 64); _ = read(winchPipe[0], &b, b.count)
            var w = winsize(); _ = ioctl(0, TIOCGWINSZ, &w)
            writeAll(sock, frame("w", Array("\(w.ws_col) \(w.ws_row)".utf8)))
        }
        if fds[1].revents != 0 {
            guard let d = readSome(sock) else { finish(0) }
            buf += d
            for (t, b) in takeFrames(&buf) {
                switch t {
                case "d": writeAll(1, b)
                case "p": writeAll(1, Array("\u{1b}]7777;pid=\(String(decoding: b, as: UTF8.self))\u{7}".utf8))  // jmux reads the real shell pid
                case "x": finish(Int32(String(decoding: b, as: UTF8.self)) ?? 0)
                default: break
                }
            }
        }
    }
}

/// Run as `tmux` (a link in jmux's tmux-shim folder): forward the command line to jmux.
func tmuxShim(_ argv: [String]) -> Never {
    let env = ProcessInfo.processInfo.environment
    guard let sock = env["JMUX_SOCKET"] else { FileHandle.standardError.write("tmux (jmux): JMUX_SOCKET not set\n".data(using: .utf8)!); exit(1) }
    let body: [String: Any] = ["args": argv, "pane": env["TMUX_PANE"] ?? ""]
    let b64 = (try? JSONSerialization.data(withJSONObject: body))?.base64EncodedString() ?? ""
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    var a = sockaddr(sock)
    let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: Darwin.sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    guard fd >= 0, ok == 0 else { FileHandle.standardError.write("no server running on \(sock)\n".data(using: .utf8)!); exit(1) }
    noSigPipe(fd)
    _ = writeAll(fd, Array("tmux\t\(b64)\n".utf8))
    var reply: [UInt8] = []
    var buf = [UInt8](repeating: 0, count: 65536)
    while true { let n = read(fd, &buf, buf.count); if n <= 0 { break }; reply += buf[..<n] }
    close(fd)
    var s = String(decoding: reply, as: UTF8.self)
    if s.hasSuffix("\n") { s.removeLast() }
    let code: Int32 = s.hasPrefix("0") ? 0 : 1
    let out = String(s.dropFirst())
    if code == 0 { if !out.isEmpty { print(out) } } else { FileHandle.standardError.write((out + "\n").data(using: .utf8)!) }
    exit(code)
}

if (CommandLine.arguments[0] as NSString).lastPathComponent == "tmux" { tmuxShim(Array(CommandLine.arguments.dropFirst())) }

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "serve": serve()
case "attach":
    guard args.count >= 5, args[2] == "--" else { print("usage: jmuxd attach <session> -- <argv0> <exe> [args…]"); exit(2) }
    attach(args[1], Array(args.dropFirst(3)))
case "list":
    let (out, _) = control("l", "")
    if !out.isEmpty { print(out) }
case "kill":
    guard args.count == 2 else { print("usage: jmuxd kill <session>"); exit(2) }
    exit(control("k", args[1]).1)
default:
    print("usage: jmuxd attach <session> -- <argv0> <exe> [args…] | list | kill <session> | serve")
    exit(2)
}
