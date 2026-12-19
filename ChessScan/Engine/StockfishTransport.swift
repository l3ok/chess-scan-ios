import Foundation
import ChessScanCore

/// Stockfish compiled into the app (see sf_bridge.cpp): iOS cannot start another process, so UCI text goes in and out of this thread.
final class StockfishTransport: UciTransport {
    private var listener: (String?) -> Void = { _ in }
    private var retained: Unmanaged<StockfishTransport>?
    private var closed = false

    func setListener(_ listener: @escaping (String?) -> Void) { self.listener = listener }

    func start() {
        let me = Unmanaged.passRetained(self)
        retained = me
        let rc = sf_start({ line, ctx in
            guard let line = line, let ctx = ctx else { return }
            let t = Unmanaged<StockfishTransport>.fromOpaque(ctx).takeUnretainedValue()
            if !t.closed { t.listener(String(cString: line)) }
        }, me.toOpaque())
        if rc != 0 { retained?.release(); retained = nil; listener(nil) }
    }

    func send(_ line: String) { if !closed { sf_send(line) } }

    func close() {
        if closed { return }
        closed = true
        sf_shutdown()
        retained?.release(); retained = nil
    }

    /// Where the evaluation network was copied by the build (Resources/nn-*.nnue).
    static func networkPath() -> String? {
        guard let dir = Bundle.main.resourcePath, let files = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return nil }
        return files.first { $0.hasPrefix("nn-") && $0.hasSuffix(".nnue") }.map { dir + "/" + $0 }
    }

    /// A new engine for the controller, or nil when the network file is missing from the app.
    static func makeEngine() -> UciEngine? {
        guard let net = networkPath() else { return nil }
        return UciEngine(transport: StockfishTransport(), threads: 2, hashMb: 64, initCommands: ["setoption name EvalFile value \(net)"])
    }
}
