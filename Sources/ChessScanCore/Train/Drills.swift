import Foundation

/// WIN: checkmate the engine. HOLD: do not lose — a draw, or still alive when the move limit is reached.
public enum DrillGoal { case win, hold }

/// A practice position played against Stockfish. `fen` or `san` (moves from the start) gives the position; `elo` nil means the
/// opponent strength from Settings (sparring), otherwise a fixed Elo (3190 = full strength).
public struct Drill {
    public let id: String, group: String, title: String
    public let goal: DrillGoal
    public let userWhite: Bool
    /// Moves of the user's side allowed (win: to deliver mate; hold: to survive). 0 = no limit.
    public let moveLimit: Int
    public let note: String
    public let fen: String?, san: String?
    public let elo: Int?

    init(_ id: String, _ group: String, _ title: String, _ goal: DrillGoal, _ userWhite: Bool, _ moveLimit: Int, _ note: String,
         fen: String? = nil, san: String? = nil, elo: Int? = 3190) {
        self.id = id; self.group = group; self.title = title; self.goal = goal; self.userWhite = userWhite; self.moveLimit = moveLimit
        self.note = note; self.fen = fen; self.san = san; self.elo = elo
    }

    public func startGame() -> Game {
        if let fen = fen { return Game.from(Position.fen(fen)) }
        var g = Game.new()
        for t in (san ?? "").split(separator: " ") { guard let n = g.playSan(String(t)) else { fatalError("Drill '\(title)': illegal move \(t)") }; g = n }
        return g
    }

    public var goalText: String {
        switch goal {
        case .win: return "Checkmate Stockfish" + (moveLimit > 0 ? " within \(moveLimit) moves." : ".")
        case .hold: return "Don't lose: " + (moveLimit > 0 ? "draw, or survive \(moveLimit) moves." : "get a draw.")
        }
    }
}

public enum Drills {
    public static let endgames = "Endgames"
    public static let sparring = "Sparring"
    public static let fullStrength = 3190

    public static let all: [Drill] = [
        Drill("kqk", endgames, "King and queen vs king", .win, true, 25,
              "Use the queen to shrink the king's box, bring your king up, and avoid stalemate.", fen: "8/8/8/8/5k2/8/8/Q3K3 w - - 0 1"),
        Drill("krk", endgames, "King and rook vs king", .win, true, 40,
              "Cut the king off with the rook, then use the opposition to drive it to the edge and mate.", fen: "8/8/8/8/8/4k3/8/R3K3 w - - 0 1"),
        Drill("kbbk", endgames, "Two bishops vs king", .win, true, 60,
              "The bishops side by side form a wall; march the king in behind them.", fen: "8/8/8/4k3/8/8/8/2B1KB2 w - - 0 1"),
        Drill("kbnk", endgames, "Bishop and knight vs king", .win, true, 50,
              "The hardest basic mate: drive the king to a corner the bishop controls.", fen: "8/8/8/4k3/8/8/8/2B1K1N1 w - - 0 1"),
        Drill("kpk-key", endgames, "King and pawn: key squares", .win, true, 40,
              "Get your king in front of the pawn, promote, then mate.", fen: "4k3/8/4K3/4P3/8/8/8/8 w - - 0 1"),
        Drill("kpk-lead", endgames, "King and pawn: escort it home", .win, true, 40,
              "The king leads and the pawn follows; use the opposition when the kings meet.", fen: "8/8/8/8/4K3/4P3/8/4k3 w - - 0 1"),
        Drill("lucena", endgames, "Rook ending: Lucena position", .win, true, 30,
              "Build a bridge with the rook on the fourth rank to shield your king from checks.", fen: "1K1k4/1P6/8/8/8/8/r7/2R5 w - - 0 1"),
        Drill("philidor", endgames, "Rook ending: Philidor defence", .hold, false, 30,
              "Keep the rook on the third rank until the pawn advances, then check from behind.", fen: "4k3/8/r7/4PK2/8/8/8/1R6 b - - 0 1"),
        Drill("kpk-hold", endgames, "King and pawn: hold the draw", .hold, false, 20,
              "Stay in front of the pawn and take the opposition when you can.", fen: "8/8/8/8/4k3/8/4P3/4K3 b - - 0 1"),

        Drill("sp-london", sparring, "London System: equal middlegame", .win, true, 0,
              "A balanced position. Outplay the engine at the strength you set in Settings.", san: "d4 d5 Nf3 Nf6 Bf4 e6 e3 c5 c3 Nc6 Nbd2 Bd6", elo: nil),
        Drill("sp-najdorf", sparring, "Najdorf, Poisoned Pawn: sharp and level", .win, true, 0,
              "White has sacrificed the b-pawn for activity. Make the initiative count.", san: "e4 c5 Nf3 d6 d4 cxd4 Nxd4 Nf6 Nc3 a6 Bg5 e6 f4 Qb6 Qd2 Qxb2", elo: nil),
        Drill("sp-caro", sparring, "Caro-Kann: equal, Black to outplay", .win, false, 0,
              "White is a touch better but it is a long game. Win it.", san: "e4 c6 d4 d5 Nc3 dxe4 Nxe4 Bf5 Ng3 Bg6 h4 h6 Nf3 Nd7", elo: nil),
        Drill("sp-albin", sparring, "Albin Countergambit: stay afloat", .hold, false, 25,
              "Black is a pawn down for activity. Survive 25 moves without losing.", san: "d4 d5 c4 e5 dxe5 d4 Nf3 Nc6", elo: nil),
        Drill("sp-liver", sparring, "Fried Liver: defend the king", .hold, false, 25,
              "White sacrificed a knight; Black's king is exposed. Survive 25 moves.", san: "e4 e5 Nf3 Nc6 Bc4 Nf6 Ng5 d5 exd5 Nxd5 Nxf7 Kxf7 Qf3+ Ke6 Nc3 Nb4", elo: nil),
        Drill("sp-kga", sparring, "King's Gambit: keep the position together", .hold, true, 25,
              "White is a pawn down for open lines. Survive 25 moves.", san: "e4 e5 f4 exf4 Nf3 g5 h4 g4 Ne5", elo: nil),
        Drill("sp-danish", sparring, "Danish Gambit: make the pawns count", .hold, true, 25,
              "White is two pawns down for development. Survive 25 moves.", san: "e4 e5 d4 exd4 c3 dxc3 Bc4 cxb2 Bxb2", elo: nil),
    ]

    public static func group(_ g: String) -> [Drill] { all.filter { $0.group == g } }
    public static func byId(_ id: String) -> Drill? { all.first { $0.id == id } }
}
