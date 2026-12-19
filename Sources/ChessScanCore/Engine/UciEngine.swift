import Foundation

/// Drives a UCI engine: runs one search at a time, and when a new search is requested while another is running it
/// sends `stop`, waits for that search's `bestmove`, and only then starts the new one — so stale output is never
/// mixed into the new analysis.
public final class UciEngine {
    public enum Phase { case new, waitUciok, waitReadyok, idle, searching, stopping, failed, closed }

    private final class Active {
        let req: SearchRequest
        let listener: SearchListener
        var lines: [Int: PvLine] = [:]
        var depth = 0
        var nps = 0
        var lastEmit = 0
        init(_ r: SearchRequest, _ l: SearchListener) { req = r; listener = l }
    }

    private let transport: UciTransport
    private let threads: Int, hashMb: Int, minEmitIntervalMs: Int
    private let initCommands: [String]
    private let clock: () -> Int
    private let lock = NSLock()
    private var phase = Phase.new
    private var active: Active?
    private var pending: (SearchRequest, SearchListener)?
    private var applied: [String: String] = [:]
    private var failureListener: ((String) -> Void)?
    private var readyListener: (() -> Void)?
    private var _engineName = ""
    private var _eloRange: ClosedRange<Int>?

    /// `initCommands` are sent after the handshake, before the first search (e.g. the network file option).
    public init(transport: UciTransport, threads: Int = 2, hashMb: Int = 64, minEmitIntervalMs: Int = 100, initCommands: [String] = [],
                clock: @escaping () -> Int = { Int(Date().timeIntervalSince1970 * 1000) }) {
        self.transport = transport; self.threads = threads; self.hashMb = hashMb
        self.minEmitIntervalMs = minEmitIntervalMs; self.initCommands = initCommands; self.clock = clock
    }

    public var currentPhase: Phase { lock.lock(); defer { lock.unlock() }; return phase }
    public var engineName: String { lock.lock(); defer { lock.unlock() }; return _engineName }
    /// Elo range from `option name UCI_Elo ... min X max Y`, if the engine reported one.
    public var eloRange: ClosedRange<Int>? { lock.lock(); defer { lock.unlock() }; return _eloRange }

    public func onFailure(_ l: @escaping (String) -> Void) { failureListener = l }
    public func onReady(_ l: @escaping () -> Void) { readyListener = l }

    public func start() {
        lock.lock()
        precondition(phase == .new, "already started")
        phase = .waitUciok
        lock.unlock()
        transport.setListener { [weak self] line in self?.handle(line) }
        transport.start()
        transport.send("uci")
    }

    public func search(_ req: SearchRequest, _ listener: SearchListener) {
        var toSend: [String] = []
        lock.lock()
        switch phase {
        case .failed, .closed: lock.unlock(); return
        case .searching: pending = (req, listener); phase = .stopping; toSend.append("stop")
        case .idle: pending = (req, listener); beginPending(&toSend)
        default: pending = (req, listener)   // starting up or already stopping
        }
        lock.unlock()
        toSend.forEach(transport.send)
    }

    /// Abandons any running or queued search.
    public func stop() {
        var send = false
        lock.lock()
        pending = nil
        if phase == .searching { phase = .stopping; send = true }
        lock.unlock()
        if send { transport.send("stop") }
    }

    public func close() {
        lock.lock()
        if phase == .closed { lock.unlock(); return }
        phase = .closed
        pending = nil
        lock.unlock()
        transport.send("quit")
        transport.close()
    }

    // MARK: internals (lock held)

    private func beginPending(_ out: inout [String]) {
        guard let (req, listener) = pending else { return }
        pending = nil
        func opt(_ name: String, _ value: String) {
            if applied[name] != value { applied[name] = value; out.append("setoption name \(name) value \(value)") }
        }
        opt("MultiPV", String(req.multiPv))
        if let elo = req.limitElo {
            opt("UCI_LimitStrength", "true")
            let r = _eloRange ?? 1320...3190
            opt("UCI_Elo", String(min(max(elo, r.lowerBound), r.upperBound)))
        } else { opt("UCI_LimitStrength", "false") }
        out.append("position fen \(req.fen)")
        if let t = req.movetimeMs { out.append("go movetime \(t)") }
        else if let d = req.depth { out.append("go depth \(d)") }
        else { out.append("go infinite") }
        active = Active(req, listener)
        phase = .searching
    }

    private func firstInt(_ pattern: String, in s: String) -> Int? {
        guard let r = s.range(of: pattern, options: .regularExpression) else { return nil }
        return Int(s[r].split(separator: " ")[1])
    }

    private func handle(_ line: String?) {
        guard let line = line else {
            lock.lock(); let was = phase; if phase != .closed { phase = .failed }; lock.unlock()
            if was != .closed { failureListener?("Engine stopped unexpectedly") }
            return
        }
        var toSend: [String] = []
        var emit: (() -> Void)?
        var becameReady = false
        lock.lock()
        if line.hasPrefix("id name ") {
            _engineName = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
        } else if line.hasPrefix("option name UCI_Elo ") {
            if let mn = firstInt("min [0-9]+", in: line), let mx = firstInt("max [0-9]+", in: line), mn <= mx { _eloRange = mn...mx }
        } else if line == "uciok" && phase == .waitUciok {
            toSend.append("setoption name Threads value \(threads)")
            toSend.append("setoption name Hash value \(hashMb)")
            toSend.append(contentsOf: initCommands)
            toSend.append("isready")
            phase = .waitReadyok
        } else if line == "readyok" && phase == .waitReadyok {
            phase = .idle
            becameReady = true
            if pending != nil { beginPending(&toSend) }
        } else if line.hasPrefix("info ") && phase == .searching {
            if let a = active, let info = UciParser.parseInfo(line), !info.score.lowerBound, !info.score.upperBound {
                a.lines[info.multipv] = PvLine(rank: info.multipv, depth: info.depth, eval: info.score.toWhite(a.req.whiteToMove), moves: info.pv)
                a.depth = max(a.depth, info.depth)
                if info.nps > 0 { a.nps = info.nps }
                let now = clock()
                if now - a.lastEmit >= minEmitIntervalMs {
                    a.lastEmit = now
                    let snap = snapshot(a, false)
                    emit = { a.listener.onUpdate(snap) }
                }
            }
        } else if line.hasPrefix("bestmove") && (phase == .searching || phase == .stopping) {
            let a = active
            let wasSearching = phase == .searching
            active = nil
            phase = .idle
            if wasSearching, let a = a {
                let snap = snapshot(a, true)
                let best = UciParser.parseBestMove(line)
                emit = { a.listener.onBestMove(best, snap) }
            }
            if pending != nil { beginPending(&toSend) }
        }
        lock.unlock()
        toSend.forEach(transport.send)
        emit?()
        if becameReady { readyListener?() }
    }

    private func snapshot(_ a: Active, _ finished: Bool) -> Analysis {
        Analysis(requestId: a.req.id, fen: a.req.fen, whiteToMove: a.req.whiteToMove, depth: a.depth,
                 lines: a.lines.keys.sorted().map { a.lines[$0]! }, nps: a.nps, finished: finished)
    }
}
