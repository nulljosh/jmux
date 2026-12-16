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
        let shells = workspaces.flatMap { $0.panes }.map { ($0, $0.shellPid) }.filter { $0.1 > 0 }
        guard !shells.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            var kids: [Int32: [Int32]] = [:]
            for line in (Self.run("/bin/ps", ["-axo", "pid=,ppid="]) ?? "").split(separator: "\n") {
                let f = line.split(separator: " ").compactMap { Int32($0) }
                if f.count == 2 { kids[f[1], default: []].append(f[0]) }
            }
            var portsByPid: [Int32: Set<Int>] = [:]
            var pid: Int32 = 0
            for line in (Self.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpn"]) ?? "").split(separator: "\n") {
                if line.hasPrefix("p") { pid = Int32(line.dropFirst()) ?? 0 }
                if line.hasPrefix("n"), let c = line.lastIndex(of: ":"), let port = Int(line[line.index(after: c)...]) {
                    portsByPid[pid, default: []].insert(port)
                }
            }
            var result: [(Pane, [Int])] = []
            for (pane, shell) in shells {
                var stack = [shell], seen = Set<Int32>(), ports = Set<Int>()
                while let p = stack.popLast(), seen.insert(p).inserted {
                    ports.formUnion(portsByPid[p] ?? [])
                    stack += kids[p] ?? []
                }
                result.append((pane, ports.sorted()))
            }
            DispatchQueue.main.async {
                var changed = false
                for (pane, ports) in result where pane.ports != ports { pane.ports = ports; changed = true }
                for ws in self.workspaces {
                    let all = Array(Set(ws.panes.flatMap { $0.ports })).sorted()
                    if ws.ports != all { ws.ports = all; changed = true }
                }
                if changed { self.objectWillChange.send() }
            }
        }
    }
}
