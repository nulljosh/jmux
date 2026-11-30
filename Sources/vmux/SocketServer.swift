import Foundation

/// Line protocol over a Unix socket: fields separated by tabs, one request per connection.
final class SocketServer {
    private let path: String
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private let handler: ([String]) -> String
    private let queue = DispatchQueue(label: "vmux.socket")

    init(path: String, handler: @escaping ([String]) -> String) {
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
        guard ok == 0, listen(fd, 16) == 0 else { close(fd); return }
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
        var reply = ""
        DispatchQueue.main.sync { reply = self.handler(fields) }
        let out = Array((reply + "\n").utf8)
        _ = out.withUnsafeBytes { write(c, $0.baseAddress, out.count) }
        close(c)
    }
}
