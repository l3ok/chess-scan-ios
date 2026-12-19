import Foundation

/// Score from White's point of view: either centipawns, or a forced mate (`mate` > 0 = White mates in N, < 0 = Black does).
public struct Eval: Equatable {
    public let cp: Int
    public let mate: Int?
    public init(_ cp: Int, mate: Int? = nil) { self.cp = cp; self.mate = mate }

    public var isMate: Bool { mate != nil }

    /// "+0.35", "-1.20", "M4" (White mates in 4) or "-M2" (Black mates in 2).
    public func text() -> String {
        if let m = mate { return m > 0 ? "M\(m)" : "-M\(abs(m))" }
        if cp == 0 { return "0.00" }
        return String(format: "%+.2f", Double(cp) / 100.0)
    }

    /// White's winning chances 0..1 (lichess formula), used for the evaluation bar.
    public func whiteShare() -> Double {
        if let m = mate { return m > 0 ? 1.0 : 0.0 }
        return 0.5 + 0.5 * (2.0 / (1.0 + exp(-0.00368208 * Double(cp))) - 1.0)
    }

    /// Comparable "how good for White" number (mates dominate).
    public var sortKey: Int {
        if let m = mate { return m > 0 ? 100000 - m : -100000 - m }
        return cp
    }
}

/// A raw score as reported by the engine, from the side to move's point of view.
public struct UciScore: Equatable {
    public let cp: Int?, mate: Int?, lowerBound: Bool, upperBound: Bool
    public init(cp: Int?, mate: Int?, lowerBound: Bool = false, upperBound: Bool = false) {
        self.cp = cp; self.mate = mate; self.lowerBound = lowerBound; self.upperBound = upperBound
    }
    public func toWhite(_ whiteToMove: Bool) -> Eval {
        let sign = whiteToMove ? 1 : -1
        if let m = mate { return Eval(m > 0 ? 30000 * sign : -30000 * sign, mate: m * sign) }
        return Eval((cp ?? 0) * sign)
    }
}

public struct InfoLine: Equatable {
    public let depth: Int, multipv: Int, score: UciScore, pv: [String], nodes: Int, nps: Int
}

/// One ranked candidate line. `moves` are UCI strings beginning with the candidate move.
public struct PvLine: Equatable {
    public let rank: Int, depth: Int, eval: Eval, moves: [String]
    public init(rank: Int, depth: Int, eval: Eval, moves: [String]) { self.rank = rank; self.depth = depth; self.eval = eval; self.moves = moves }
}

public struct Analysis: Equatable {
    public let requestId: Int
    public let fen: String
    public let whiteToMove: Bool
    public let depth: Int
    public let lines: [PvLine]
    public let nps: Int
    public let finished: Bool
    public init(requestId: Int, fen: String, whiteToMove: Bool, depth: Int, lines: [PvLine], nps: Int = 0, finished: Bool = false) {
        self.requestId = requestId; self.fen = fen; self.whiteToMove = whiteToMove; self.depth = depth
        self.lines = lines; self.nps = nps; self.finished = finished
    }
}

/// `limitElo` nil = full strength; otherwise UCI_LimitStrength with that Elo.
/// At most one of `movetimeMs` / `depth` may be set; if both are nil the search is infinite until stopped.
public struct SearchRequest {
    public let id: Int
    public let fen: String
    public let whiteToMove: Bool
    public let multiPv: Int
    public let movetimeMs: Int?
    public let depth: Int?
    public let limitElo: Int?
    public init(id: Int, fen: String, whiteToMove: Bool, multiPv: Int = 5, movetimeMs: Int? = nil, depth: Int? = nil, limitElo: Int? = nil) {
        self.id = id; self.fen = fen; self.whiteToMove = whiteToMove; self.multiPv = multiPv
        self.movetimeMs = movetimeMs; self.depth = depth; self.limitElo = limitElo
    }
}

public protocol SearchListener: AnyObject {
    func onUpdate(_ analysis: Analysis)
    /// `bestMove` is a UCI move, or nil when the position has no legal move.
    func onBestMove(_ bestMove: String?, _ analysis: Analysis)
}

/// Closure-based listener, handy for the app and tests.
public final class ClosureListener: SearchListener {
    let update: (Analysis) -> Void
    let best: (String?, Analysis) -> Void
    public init(update: @escaping (Analysis) -> Void = { _ in }, best: @escaping (String?, Analysis) -> Void = { _, _ in }) { self.update = update; self.best = best }
    public func onUpdate(_ analysis: Analysis) { update(analysis) }
    public func onBestMove(_ bestMove: String?, _ analysis: Analysis) { best(bestMove, analysis) }
}

/// Line-based connection to a UCI engine.
public protocol UciTransport: AnyObject {
    func send(_ line: String)
    /// Must be called before `start`; the listener gets every output line, and nil when the engine's output ends.
    func setListener(_ listener: @escaping (String?) -> Void)
    func start()
    func close()
}
