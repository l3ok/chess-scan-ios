import Foundation

#if os(macOS) || os(Linux)
/// Runs a UCI engine executable as a child process. Used by tests and the command-line tools; iOS cannot spawn
/// processes, so the app uses `InProcessStockfish` instead.
public final class ProcessTransport: UciTransport {
    private let path: String
    private var process: Process?
    private var input: FileHandle?
    private var listener: (String?) -> Void = { _ in }
    private var closed = false
    private let writeLock = NSLock()

    public init(path: String) { self.path = path }
    public func setListener(_ listener: @escaping (String?) -> Void) { self.listener = listener }

    public func start() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = outPipe
        try? p.run()
        process = p; input = inPipe.fileHandleForWriting
        let h = outPipe.fileHandleForReading
        Thread.detachNewThread { [weak self] in
            var buf = Data()
            while true {
                let d = h.availableData
                if d.isEmpty { break }
                buf.append(d)
                while let nl = buf.firstIndex(of: 10) {
                    let lineData = buf[buf.startIndex..<nl]
                    buf = Data(buf[buf.index(after: nl)...])
                    self?.listener(String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            if let s = self, !s.closed { s.listener(nil) }
        }
    }

    public func send(_ line: String) {
        writeLock.lock(); defer { writeLock.unlock() }
        if let d = (line + "\n").data(using: .utf8) { try? input?.write(contentsOf: d) }
    }

    public func close() {
        closed = true
        try? input?.close()
        process?.terminate()
    }
}
#endif
