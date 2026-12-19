import Foundation

public struct PlayedMove: Equatable { public let move: Move; public let san: String
    public init(move: Move, san: String) { self.move = move; self.san = san } }

/// A start position plus the moves played from it. A value type: every change returns a new Game.
public struct Game {
    public let start: Position
    public let moves: [PlayedMove]
    public let positions: [Position]

    public init(start: Position, moves: [PlayedMove] = []) {
        self.start = start; self.moves = moves
        var out = [start]; var p = start
        for m in moves { p = p.play(m.move); out.append(p) }
        positions = out
    }

    public var position: Position { positions[positions.count - 1] }
    public var lastMove: Move? { moves.last?.move }

    public func play(_ m: Move) -> Game { Game(start: start, moves: moves + [PlayedMove(move: m, san: position.san(m))]) }
    public func undo(_ count: Int = 1) -> Game { Game(start: start, moves: Array(moves.dropLast(min(count, moves.count)))) }
    public func playSan(_ text: String) -> Game? { position.parseSan(text).map { play($0) } }

    public func isThreefoldRepetition() -> Bool {
        let cur = position
        return positions.filter { $0 == cur }.count >= 3
    }

    public func status() -> GameStatus { position.status() }

    /// "1. e4 e5 2. Nf3" style text, starting numbering from the start position.
    public func moveText() -> String {
        var s = ""
        var white = start.whiteToMove
        var n = start.fullmove
        for (i, pm) in moves.enumerated() {
            if white { s += "\(n). " } else if i == 0 { s += "\(n)... " }
            s += pm.san + " "
            if !white { n += 1 }
            white.toggle()
        }
        return s.trimmingCharacters(in: .whitespaces)
    }

    public static func new() -> Game { Game(start: Position.start) }
    public static func from(_ position: Position) -> Game { Game(start: position) }
}
