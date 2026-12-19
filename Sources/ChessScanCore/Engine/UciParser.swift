import Foundation

public enum UciParser {
    /// Parses `info depth 12 ... multipv 2 score cp 34 ... pv e2e4 e7e5`. Returns nil for lines without a score and PV (e.g. `info string`).
    public static func parseInfo(_ line: String) -> InfoLine? {
        if !line.hasPrefix("info ") { return nil }
        let t = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        var depth = 0, multipv = 1, nodes = 0, nps = 0
        var cp: Int? = nil, mate: Int? = nil
        var lower = false, upper = false
        var pv: [String] = []
        func at(_ i: Int) -> String? { i < t.count ? t[i] : nil }
        var i = 1
        while i < t.count {
            switch t[i] {
            case "depth": depth = at(i + 1).flatMap { Int($0) } ?? depth; i += 2
            case "multipv": multipv = at(i + 1).flatMap { Int($0) } ?? multipv; i += 2
            case "nodes": nodes = at(i + 1).flatMap { Int($0) } ?? nodes; i += 2
            case "nps": nps = at(i + 1).flatMap { Int($0) } ?? nps; i += 2
            case "score":
                switch at(i + 1) {
                case "cp": cp = at(i + 2).flatMap { Int($0) }
                case "mate": mate = at(i + 2).flatMap { Int($0) }
                default: break
                }
                i += 3
            case "lowerbound": lower = true; i += 1
            case "upperbound": upper = true; i += 1
            case "pv": pv = Array(t[min(i + 1, t.count)...]); i = t.count
            case "string": return nil
            default: i += 1
            }
        }
        if cp == nil && mate == nil { return nil }
        if pv.isEmpty { return nil }
        return InfoLine(depth: depth, multipv: multipv, score: UciScore(cp: cp, mate: mate, lowerBound: lower, upperBound: upper), pv: pv, nodes: nodes, nps: nps)
    }

    /// `bestmove e2e4 ponder e7e5` -> "e2e4"; `bestmove (none)` -> nil.
    public static func parseBestMove(_ line: String) -> String? {
        let t = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard t.count > 1 else { return nil }
        let m = t[1]
        return (m == "(none)" || m == "0000") ? nil : m
    }
}
