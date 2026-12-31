import AppKit
import SwiftTerm
import UserNotifications

/// What workspaces use: processor, memory and listening ports.
extension AppState {
    // MARK: processor and memory

    struct Load { let index: Int; let name: String; var cpu = 0.0; var kb = 0; var count = 0; var top = "" }

    /// What each workspace's shells and everything they started use right now, heaviest memory first.
    func load() -> [Load] {
        var kids: [Int32: [Int32]] = [:]
        var info: [Int32: (cpu: Double, kb: Int, name: String)] = [:]
        for line in (Self.run("/bin/ps", ["-axo", "pid=,ppid=,pcpu=,rss=,comm="]) ?? "").split(separator: "\n") {
            let f = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard f.count == 5, let pid = Int32(f[0]), let parent = Int32(f[1]) else { continue }
            kids[parent, default: []].append(pid)
            // ps prints decimals with the Mac's own separator.
            info[pid] = (Double(f[2].replacingOccurrences(of: ",", with: ".")) ?? 0, Int(f[3]) ?? 0, (String(f[4]) as NSString).lastPathComponent)
        }
        return workspaces.enumerated().map { i, ws in
            var l = Load(index: i + 1, name: ws.displayName), seen = Set<Int32>(), big = 0
            var stack = ws.panes.map(\.shellPid).filter { $0 > 0 }
            while let p = stack.popLast() {
                guard seen.insert(p).inserted else { continue }
                stack += kids[p] ?? []
                guard let x = info[p] else { continue }
                l.cpu += x.cpu; l.kb += x.kb; l.count += 1
                if x.kb > big { big = x.kb; l.top = x.name }
            }
            return l
        }.sorted { $0.kb > $1.kb }
    }

    // MARK: listening ports

    func startPortScan() {
        portTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in self?.scanPorts(); self?.hibernateIdle() }
        scanPorts()
    }

    func scanPorts() {
        // Ids, not panes: a pane closed during the scan must not be let go of (and its view destroyed) off the main thread.
        let shells = workspaces.flatMap { $0.panes }.map { ($0.id, $0.shellPid) }.filter { $0.1 > 0 }
        guard !shells.isEmpty, !portScanning else { return }
        portScanning = true
        DispatchQueue.global(qos: .utility).async {
            let found = Dictionary(shells.map { id, shell in
                (id, Procs.tree(shell).reduce(into: Set<Int>()) { $0.formUnion(Procs.listening($1)) }.sorted())
            }, uniquingKeysWith: { a, _ in a })
            DispatchQueue.main.async {
                self.portScanning = false
                var changed = false
                for pane in self.workspaces.flatMap(\.panes) {
                    if let ports = found[pane.id], pane.ports != ports { pane.ports = ports; changed = true }
                }
                for ws in self.workspaces {
                    let all = Array(Set(ws.panes.flatMap { $0.ports })).sorted()
                    if ws.ports != all { ws.ports = all; changed = true }
                }
                if changed { self.objectWillChange.send() }
            }
        }
    }
}

/// Processes and their sockets, asked of the kernel directly: `ps` and `lsof` every few seconds cost far more.
enum Procs {
    static func children(of pid: pid_t) -> [pid_t] {
        let size = proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(pid), nil, 0)
        guard size > 0 else { return [] }
        var ids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.stride + 16)
        let got = ids.withUnsafeMutableBytes { proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(pid), $0.baseAddress, Int32($0.count)) }
        return ids.prefix(max(0, Int(got)) / MemoryLayout<pid_t>.stride).filter { $0 > 0 }
    }

    /// The process and everything under it.
    static func tree(_ root: pid_t) -> Set<pid_t> {
        var stack = [root], seen = Set<pid_t>()
        while let p = stack.popLast() { if seen.insert(p).inserted { stack += children(of: p) } }
        return seen
    }

    /// The TCP ports a process listens on.
    static func listening(_ pid: pid_t) -> Set<Int> {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return [] }
        var fds = [proc_fdinfo](repeating: .init(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride + 16)
        let got = fds.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count)) }
        let want = Int32(MemoryLayout<socket_fdinfo>.size)
        var out = Set<Int>()
        for f in fds.prefix(max(0, Int(got)) / MemoryLayout<proc_fdinfo>.stride) where f.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var s = socket_fdinfo()
            guard proc_pidfdinfo(pid, f.proc_fd, PROC_PIDFDSOCKETINFO, &s, want) == want,
                  s.psi.soi_kind == SOCKINFO_TCP, s.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN else { continue }
            out.insert(Int(UInt16(truncatingIfNeeded: s.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport).byteSwapped))
        }
        return out
    }
}
