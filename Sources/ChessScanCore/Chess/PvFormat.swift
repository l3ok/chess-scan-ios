import Foundation

/// Turns an engine principal variation (UCI moves) into readable SAN text.
public enum PvFormat {
    public struct Result { public let firstSan: String; public let text: String }

    /// Text is "1.Nf3 e5 2.Nc3 Nf6 ..." (numbered from the position's move number); stops at the first illegal move.
    public static func format(_ pos: Position, _ uciMoves: [String], maxPlies: Int = 10) -> Result? {
        var p = pos
        var s = ""
        var first = ""
        var n = 0
        for u in uciMoves {
            if n >= maxPlies { break }
            guard let m = p.parseUci(u) else { break }
            let san = p.san(m)
            if n == 0 { first = san }
            if p.whiteToMove { s += "\(p.fullmove)." } else if n == 0 { s += "\(p.fullmove)..." }
            s += san + " "
            p = p.play(m)
            n += 1
        }
        if n == 0 { return nil }
        return Result(firstSan: first, text: s.trimmingCharacters(in: .whitespaces))
    }
}
