import Foundation

// remote-probe <pairing link> <command> [args…]: what the iPhone app does, from a Mac shell (QA).
// Connects straight to the link's host and port, runs one command, prints the reply.
let a = Array(CommandLine.arguments.dropFirst())
guard a.count >= 2, var p = Pairing(link: a[0]) else {
    FileHandle.standardError.write("usage: remote-probe <jmux://pair link> <command> [args…]\n".data(using: .utf8)!); exit(2)
}
if let h = ProcessInfo.processInfo.environment["PROBE_HOST"] { p.host = h }
let client = RemoteClient(pairing: p)
Task {
    do {
        try await client.connect(.direct)
        print(try await client.call(Array(a.dropFirst())))
        exit(0)
    } catch {
        print("error: \(error.localizedDescription)"); exit(1)
    }
}
RunLoop.main.run()
