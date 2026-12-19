import Foundation

/// A tactics puzzle in the Lichess layout: `fen` is the position BEFORE the opponent's move, `moves` are UCI and the first one
/// is that opponent move. The solver answers from the second move on; later odd moves are the opponent's forced replies.
public struct Puzzle: Equatable {
    public let id: String
    public let fen: String
    public let moves: [String]
    public let rating: Int
    public let themes: Set<String>
    /// Shown while solving (traps carry their name here).
    public let title: String
    /// Shown after solving.
    public let note: String

    public init(id: String, fen: String, moves: [String], rating: Int, themes: Set<String>, title: String = "", note: String = "") {
        self.id = id; self.fen = fen; self.moves = moves; self.rating = rating; self.themes = themes; self.title = title; self.note = note
    }

    public struct Prepared {
        public let game: Game
        public let line: [Move]
        public var solverWhite: Bool { game.position.whiteToMove }
    }

    /// The board after the opponent's move, and the solver's line (solver, reply, solver, ...); nil if the data is not legal.
    public func prepare() -> Prepared? {
        guard let start = try? Position.fromFen(fen), let first = moves.first, let setup = start.parseUci(first) else { return nil }
        let game = Game.from(start).play(setup)
        var p = game.position
        var line: [Move] = []
        for u in moves.dropFirst() {
            guard let m = p.parseUci(u) else { return nil }
            line.append(m); p = p.play(m)
        }
        if line.isEmpty { return nil }
        return Prepared(game: game, line: line)
    }
}

public struct PuzzleTheme { public let key: String, label: String, blurb: String }

public enum PuzzleThemes {
    public static let mixed = "mixed"
    public static let trap = "trap"

    public static let all: [PuzzleTheme] = [
        PuzzleTheme(key: "mateIn1", label: "Mate in 1", blurb: "Find the move that checkmates."),
        PuzzleTheme(key: "mateIn2", label: "Mate in 2", blurb: "Force mate on the next move, whatever the reply."),
        PuzzleTheme(key: "mateIn3", label: "Mate in 3", blurb: "A forced mate in three moves."),
        PuzzleTheme(key: "fork", label: "Forks", blurb: "One piece attacks two things at once."),
        PuzzleTheme(key: "pin", label: "Pins", blurb: "Use a piece that cannot move without exposing something more valuable."),
        PuzzleTheme(key: "skewer", label: "Skewers", blurb: "Attack a valuable piece so that it must move and drops the piece behind it."),
        PuzzleTheme(key: "backRankMate", label: "Back-rank mates", blurb: "The king is trapped behind its own pawns."),
        PuzzleTheme(key: "discoveredAttack", label: "Discovered attacks", blurb: "Move one piece to unleash another."),
        PuzzleTheme(key: "hangingPiece", label: "Hanging pieces", blurb: "Spot the piece left undefended."),
        PuzzleTheme(key: trap, label: "Opening traps", blurb: "Famous opening tricks: the opponent has just fallen in — punish it."),
    ]

    public static func label(_ key: String) -> String { all.first { $0.key == key }?.label ?? "Mixed puzzles" }

    /// Lines are tab separated: id, fen, uci moves, rating, themes (space separated). Bad lines are skipped.
    public static func parse(_ text: String) -> [Puzzle] {
        text.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" }).compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if f.count < 5 { return nil }
            let moves = f[2].split(separator: " ").map(String.init)
            guard let rating = Int(f[3].trimmingCharacters(in: .whitespaces)) else { return nil }
            let id = f[0].trimmingCharacters(in: .whitespaces)
            if moves.count < 2 || id.isEmpty { return nil }
            return Puzzle(id: id, fen: f[1].trimmingCharacters(in: .whitespaces), moves: moves, rating: rating,
                          themes: Set(f[4].split(separator: " ").map(String.init)))
        }
    }

    /// The 540 bundled puzzles (Resources/puzzles.tsv).
    public static func bundled() -> [Puzzle] {
        guard let d = BundledResources.data("puzzles", "tsv") else { return [] }
        return parse(String(decoding: d, as: UTF8.self))
    }
}

/// A famous opening trap: `setup` ends with the opponent's mistake, `solution` is the punishment (solver move first).
public struct Trap {
    public let name: String, note: String, setup: String, solution: String
    init(_ name: String, _ note: String, _ setup: String, _ solution: String) { self.name = name; self.note = note; self.setup = setup; self.solution = solution }

    public func toPuzzle(_ index: Int) -> Puzzle {
        var g = Game.new()
        let setupMoves = setup.split(separator: " ").map(String.init)
        for t in setupMoves.dropLast() { guard let n = g.playSan(t) else { fatalError("Trap '\(name)': illegal move \(t)") }; g = n }
        let before = g.position
        guard let last = before.parseSan(setupMoves.last!) else { fatalError("Trap '\(name)': illegal move \(setupMoves.last!)") }
        var p = before.play(last)
        var uci = [last.uci]
        for t in solution.split(separator: " ").map(String.init) {
            guard let m = p.parseSan(t) else { fatalError("Trap '\(name)': illegal move \(t)") }
            uci.append(m.uci); p = p.play(m)
        }
        return Puzzle(id: "trap-\(index)", fen: before.toFen(), moves: uci, rating: 1000 + index, themes: [PuzzleThemes.trap], title: name, note: note)
    }
}

public enum Traps {
    public static let all: [Trap] = [
        Trap("Scholar's mate", "A queen and bishop aimed at f7 end the game quickly when Black ignores the threat.",
             "e4 e5 Bc4 Nc6 Qh5 Nf6", "Qxf7#"),
        Trap("Légal's mate", "Black took the queen, but the bishop sacrifice on f7 and the knight on d5 mate with just minor pieces.",
             "e4 e5 Nf3 d6 Bc4 Bg4 Nc3 g6 Nxe5 Bxd1", "Bxf7+ Ke7 Nd5#"),
        Trap("Petrov trap", "After Nxe5 the e-file opens: the knight's discovered check wins Black's queen.",
             "e4 e5 Nf3 Nf6 Nxe5 Nxe4 Qe2 Nf6", "Nc6+ Qe7 Nxe7"),
        Trap("Fried Liver", "Sacrifice the knight on f7 to drag the king into the open.",
             "e4 e5 Nf3 Nc6 Bc4 Nf6 Ng5 d5 exd5 Nxd5", "Nxf7 Kxf7 Qf3+ Ke6 Nc3"),
        Trap("Elephant trap", "Greedy White took on d5 — the pin on the d-file wins a whole piece for Black.",
             "d4 d5 c4 e6 Nc3 Nf6 Bg5 Nbd7 cxd5 exd5 Nxd5", "Nxd5 Bxd8 Bb4+ Qd2 Kxd8"),
        Trap("Blackburne Shilling gambit", "White grabbed a pawn and a second one on f7; the queen on g2 and the knight on d4 turn it into a mating attack.",
             "e4 e5 Nf3 Nc6 Bc4 Nd4 Nxe5 Qg5 Nxf7", "Qxg2 Rf1 Qxe4+ Be2 Nf3#"),
        Trap("Budapest trap", "White's quiet a3 allowed Black's knight to take on e5 with a mate on d3.",
             "d4 Nf6 c4 e5 dxe5 Ng4 Bf4 Nc6 Nf3 Bb4+ Nbd2 Qe7 a3", "Ngxe5 axb4 Nd3#"),
        Trap("Lasker trap (Albin)", "Taking the bishop on b4 loses to the under-promotion: a knight with check wins the queen's rook.",
             "d4 d5 c4 e5 dxe5 d4 e3 Bb4+ Bd2 dxe3 Bxb4", "exf2+ Ke2 fxg1=N+ Rxg1 Bg4+"),
    ]

    public static func puzzles() -> [Puzzle] { all.enumerated().map { $0.element.toPuzzle($0.offset) } }
}
