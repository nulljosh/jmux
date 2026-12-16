import Foundation

/// `jmux test --video`: the simulator's screen, recorded while a flow runs. One mp4 per flow.
final class FlowVideo {
    let path: String
    private let process = Process()
    private let err = Pipe()
    private var ready: (() -> Void)?

    /// Starts recording; `then` runs once frames are being kept (or after 4 seconds, or if it can't record).
    init?(device: String, to path: String, then: @escaping () -> Void) {
        self.path = path
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        process.executableURL = URL(fileURLWithPath: Sim.xcrun)
        process.arguments = ["simctl", "io", device, "recordVideo", "--codec=h264", "--force", path]
        process.environment = Sim.env
        process.standardOutput = FileHandle.nullDevice
        process.standardError = err
        ready = then
        // simctl says "Recording started" here when it has the first frame.
        err.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil }
            if d.isEmpty || String(decoding: d, as: UTF8.self).contains("Recording started") { DispatchQueue.main.async { self?.go() } }
        }
        do { try process.run() } catch { err.fileHandleForReading.readabilityHandler = nil; return nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.go() }
    }

    private func go() { let r = ready; ready = nil; r?() }

    /// Control-C is how simctl is told to finish the file. Hands back the path when there's a video there.
    func stop(keep: Bool, done: @escaping (String?) -> Void) {
        let p = process, path = path
        DispatchQueue.global(qos: .userInitiated).async {
            if p.isRunning { p.interrupt() }
            let until = Date().addingTimeInterval(15)
            while p.isRunning, Date() < until { usleep(50_000) }
            if p.isRunning { p.terminate() }
            let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int ?? 0
            if !keep || size == 0 { try? FileManager.default.removeItem(atPath: path) }
            DispatchQueue.main.async { done(keep && size > 0 ? path : nil) }
        }
    }
}
