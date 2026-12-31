import Foundation

/// Line protocol over a Unix socket: fields separated by tabs, one request per connection.
final class SocketServer {
    private let path: String
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    /// Runs on the main thread; calls back once with the reply (later, for page scripts and loads).
    private let handler: ([String], @escaping (String) -> Void) -> Void
    private let queue = DispatchQueue(label: "jmux.socket")

    init(path: String, handler: @escaping ([String], @escaping (String) -> Void) -> Void) {
        self.path = path
        self.handler = handler
    }

    func start() {
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            buf.copyBytes(from: bytes)
            buf[bytes.count] = 0
        }
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0, listen(fd, 128) == 0 else { close(fd); return }
        chmod(path, 0o600)
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        s.setEventHandler { [weak self] in self?.accept() }
        s.resume()
        source = s
    }

    func stop() { source?.cancel(); if fd >= 0 { close(fd) }; unlink(path) }

    private func accept() {
        let c = Darwin.accept(fd, nil, nil)
        guard c >= 0 else { return }
        _ = fcntl(c, F_SETFD, FD_CLOEXEC)
        // A client that gave up (a killed `jmux events`) must not take jmux down with SIGPIPE when the reply lands.
        var one: Int32 = 1
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        // Each request on its own thread, so one waiting on a page doesn't hold up the rest.
        DispatchQueue.global().async { [weak self] in self?.serve(c) }
    }

    private func serve(_ c: Int32) {
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(c, &buf, buf.count)
            if n <= 0 { break }
            data.append(buf, count: n)
            if buf[..<n].contains(10) { break }
        }
        let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        let fields = line.components(separatedBy: "\t")
        final class Box { var reply = "error: timed out" }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            var once = false
            self.handler(fields) { r in
                guard !once else { return }
                once = true; box.reply = r; done.signal()
            }
        }
        // flow gen restarts the app for each path it tries: give it ten minutes, everything else 65 s.
        _ = done.wait(timeout: .now() + (fields.count > 1 && fields[0] == "flow" && fields[1] == "gen" ? 600 : 65))
        let reply = box.reply
        let out = Array((reply + "\n").utf8)
        _ = out.withUnsafeBytes { write(c, $0.baseAddress, out.count) }
        close(c)
    }
}
