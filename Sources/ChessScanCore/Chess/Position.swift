import Foundation

/// An immutable chess position with legal move generation, SAN and FEN support.
/// `board` is indexed by square (a1 = 0 ... h8 = 63).
public struct Position: Equatable, Hashable {
    public let board: [Int]
    public let whiteToMove: Bool
    public let castling: Int
    /// En-passant target square, or -1. Only kept when an enemy pawn could actually capture there.
    public let ep: Int
    public let halfmove: Int
    public let fullmove: Int

    public init(board: [Int], whiteToMove: Bool, castling: Int, ep: Int, halfmove: Int = 0, fullmove: Int = 1) {
        precondition(board.count == 64)
        self.board = board; self.whiteToMove = whiteToMove; self.castling = castling; self.ep = ep
        self.halfmove = halfmove; self.fullmove = fullmove
    }

    public subscript(sq: Int) -> Int { board[sq] }

    public func kingSquare(_ white: Bool) -> Int {
        let k = makePiece(KING, white)
        for i in 0..<64 where board[i] == k { return i }
        return -1
    }

    public func withTurn(_ white: Bool) -> Position {
        Position(board: board, whiteToMove: white, castling: castling, ep: -1, halfmove: halfmove, fullmove: fullmove)
    }

    public func with(board: [Int]? = nil, whiteToMove: Bool? = nil, castling: Int? = nil, ep: Int? = nil) -> Position {
        Position(board: board ?? self.board, whiteToMove: whiteToMove ?? self.whiteToMove, castling: castling ?? self.castling,
                 ep: ep ?? self.ep, halfmove: halfmove, fullmove: fullmove)
    }

    public static func == (a: Position, b: Position) -> Bool {
        a.whiteToMove == b.whiteToMove && a.castling == b.castling && a.ep == b.ep && a.board == b.board
    }
    public func hash(into h: inout Hasher) { h.combine(board); h.combine(whiteToMove); h.combine(castling); h.combine(ep) }

    // MARK: attacks

    private static let knightOffsets: [(Int, Int)] = [(1, 2), (2, 1), (2, -1), (1, -2), (-1, -2), (-2, -1), (-2, 1), (-1, 2)]
    private static let rookDirs: [(Int, Int)] = [(1, 0), (-1, 0), (0, 1), (0, -1)]
    private static let bishopDirs: [(Int, Int)] = [(1, 1), (1, -1), (-1, 1), (-1, -1)]

    /// Is `sq` attacked by any piece of the given colour?
    public func isAttacked(_ sq: Int, byWhite: Bool) -> Bool {
        let f = file(sq), r = rank(sq)
        let pawnRank = byWhite ? r - 1 : r + 1
        if (0...7).contains(pawnRank) {
            let pawn = makePiece(PAWN, byWhite)
            if f > 0 && board[square(f - 1, pawnRank)] == pawn { return true }
            if f < 7 && board[square(f + 1, pawnRank)] == pawn { return true }
        }
        let knight = makePiece(KNIGHT, byWhite)
        for o in Position.knightOffsets {
            let nf = f + o.0, nr = r + o.1
            if nf >= 0 && nf <= 7 && nr >= 0 && nr <= 7 && board[square(nf, nr)] == knight { return true }
        }
        let king = makePiece(KING, byWhite)
        for df in -1...1 { for dr in -1...1 {
            if df == 0 && dr == 0 { continue }
            let nf = f + df, nr = r + dr
            if nf >= 0 && nf <= 7 && nr >= 0 && nr <= 7 && board[square(nf, nr)] == king { return true }
        } }
        let rook = makePiece(ROOK, byWhite), bishop = makePiece(BISHOP, byWhite), queen = makePiece(QUEEN, byWhite)
        for d in Position.rookDirs {
            var nf = f + d.0, nr = r + d.1
            while nf >= 0 && nf <= 7 && nr >= 0 && nr <= 7 {
                let p = board[square(nf, nr)]
                if p != EMPTY { if p == rook || p == queen { return true }; break }
                nf += d.0; nr += d.1
            }
        }
        for d in Position.bishopDirs {
            var nf = f + d.0, nr = r + d.1
            while nf >= 0 && nf <= 7 && nr >= 0 && nr <= 7 {
                let p = board[square(nf, nr)]
                if p != EMPTY { if p == bishop || p == queen { return true }; break }
                nf += d.0; nr += d.1
            }
        }
        return false
    }

    public func isInCheck(_ white: Bool? = nil) -> Bool {
        let w = white ?? whiteToMove
        let k = kingSquare(w)
        return k >= 0 && isAttacked(k, byWhite: !w)
    }

    // MARK: move generation

    private func pseudoMoves() -> [Move] {
        var out: [Move] = []
        out.reserveCapacity(48)
        let white = whiteToMove
        for from in 0..<64 {
            let p = board[from]
            if p == EMPTY || isWhitePiece(p) != white { continue }
            let f = file(from), r = rank(from)
            switch pieceType(p) {
            case PAWN:
                let dir = white ? 1 : -1
                let startRank = white ? 1 : 6
                let lastRank = white ? 7 : 0
                let r1 = r + dir
                if r1 >= 0 && r1 <= 7 {
                    if board[square(f, r1)] == EMPTY {
                        addPawn(&out, from, square(f, r1), r1 == lastRank)
                        if r == startRank && board[square(f, r + 2 * dir)] == EMPTY { out.append(Move(from, square(f, r + 2 * dir))) }
                    }
                    for df in [-1, 1] {
                        let nf = f + df
                        if nf < 0 || nf > 7 { continue }
                        let to = square(nf, r1)
                        let t = board[to]
                        if t != EMPTY && isWhitePiece(t) != white { addPawn(&out, from, to, r1 == lastRank) }
                        else if t == EMPTY && to == ep && board[white ? to - 8 : to + 8] == makePiece(PAWN, !white) { out.append(Move(from, to)) }
                    }
                }
            case KNIGHT:
                for o in Position.knightOffsets { addStep(&out, from, f + o.0, r + o.1, white) }
            case KING:
                for df in -1...1 { for dr in -1...1 where df != 0 || dr != 0 { addStep(&out, from, f + df, r + dr, white) } }
                addCastling(&out, from, white)
            case BISHOP: addSliding(&out, from, Position.bishopDirs, white)
            case ROOK: addSliding(&out, from, Position.rookDirs, white)
            case QUEEN:
                addSliding(&out, from, Position.bishopDirs, white)
                addSliding(&out, from, Position.rookDirs, white)
            default: break
            }
        }
        return out
    }

    private func addPawn(_ out: inout [Move], _ from: Int, _ to: Int, _ promotes: Bool) {
        if promotes {
            out.append(Move(from, to, QUEEN)); out.append(Move(from, to, ROOK))
            out.append(Move(from, to, BISHOP)); out.append(Move(from, to, KNIGHT))
        } else { out.append(Move(from, to)) }
    }

    private func addStep(_ out: inout [Move], _ from: Int, _ nf: Int, _ nr: Int, _ white: Bool) {
        if nf < 0 || nf > 7 || nr < 0 || nr > 7 { return }
        let to = square(nf, nr)
        let t = board[to]
        if t == EMPTY || isWhitePiece(t) != white { out.append(Move(from, to)) }
    }

    private func addSliding(_ out: inout [Move], _ from: Int, _ dirs: [(Int, Int)], _ white: Bool) {
        for d in dirs {
            var nf = file(from) + d.0, nr = rank(from) + d.1
            while nf >= 0 && nf <= 7 && nr >= 0 && nr <= 7 {
                let to = square(nf, nr)
                let t = board[to]
                if t == EMPTY { out.append(Move(from, to)) }
                else {
                    if isWhitePiece(t) != white { out.append(Move(from, to)) }
                    break
                }
                nf += d.0; nr += d.1
            }
        }
    }

    private func addCastling(_ out: inout [Move], _ from: Int, _ white: Bool) {
        let home = white ? 4 : 60
        if from != home { return }
        let kSide = white ? CASTLE_WK : CASTLE_BK
        let qSide = white ? CASTLE_WQ : CASTLE_BQ
        let rook = makePiece(ROOK, white)
        if castling & (kSide | qSide) == 0 { return }
        if isAttacked(home, byWhite: !white) { return }
        if castling & kSide != 0 && board[home + 3] == rook && board[home + 1] == EMPTY && board[home + 2] == EMPTY
            && !isAttacked(home + 1, byWhite: !white) { out.append(Move(home, home + 2)) }
        if castling & qSide != 0 && board[home - 4] == rook && board[home - 1] == EMPTY && board[home - 2] == EMPTY
            && board[home - 3] == EMPTY && !isAttacked(home - 1, byWhite: !white) { out.append(Move(home, home - 2)) }
    }

    public func legalMoves() -> [Move] {
        let white = whiteToMove
        return pseudoMoves().filter { m in
            let next = play(m)
            let k = next.kingSquare(white)
            return k >= 0 && !next.isAttacked(k, byWhite: !white)
        }
    }

    public func legalMoves(from sq: Int) -> [Move] { legalMoves().filter { $0.from == sq } }

    // MARK: playing a move

    /// Applies `m` (assumed legal) and returns the resulting position.
    public func play(_ m: Move) -> Position {
        var b = board
        let p = b[m.from]
        let white = isWhitePiece(p)
        let type = pieceType(p)
        let target = b[m.to]
        var isCapture = target != EMPTY
        var newCastling = castling
        b[m.from] = EMPTY
        if type == PAWN && m.to == ep && target == EMPTY && file(m.from) != file(m.to) {
            b[white ? m.to - 8 : m.to + 8] = EMPTY
            isCapture = true
        }
        b[m.to] = m.promo != 0 ? makePiece(m.promo, white) : p
        if type == KING && abs(m.to - m.from) == 2 {
            if m.to > m.from { b[m.from + 1] = b[m.from + 3]; b[m.from + 3] = EMPTY }
            else { b[m.from - 1] = b[m.from - 4]; b[m.from - 4] = EMPTY }
        }
        if type == KING { newCastling &= ~(white ? (CASTLE_WK | CASTLE_WQ) : (CASTLE_BK | CASTLE_BQ)) }
        for s in [m.from, m.to] {
            switch s {
            case 0: newCastling &= ~CASTLE_WQ
            case 7: newCastling &= ~CASTLE_WK
            case 56: newCastling &= ~CASTLE_BQ
            case 63: newCastling &= ~CASTLE_BK
            default: break
            }
        }
        var newEp = -1
        if type == PAWN && abs(m.to - m.from) == 16 {
            let enemyPawn = makePiece(PAWN, !white)
            let f = file(m.to)
            if (f > 0 && b[m.to - 1] == enemyPawn) || (f < 7 && b[m.to + 1] == enemyPawn) { newEp = (m.from + m.to) / 2 }
        }
        let half = (type == PAWN || isCapture) ? 0 : halfmove + 1
        return Position(board: b, whiteToMove: !white, castling: newCastling, ep: newEp, halfmove: half, fullmove: white ? fullmove : fullmove + 1)
    }

    // MARK: game status

    public func status() -> GameStatus {
        if legalMoves().isEmpty { return isInCheck() ? .checkmate : .stalemate }
        if hasInsufficientMaterial() { return .drawInsufficientMaterial }
        if halfmove >= 100 { return .drawFiftyMoves }
        return .ongoing
    }

    public func hasInsufficientMaterial() -> Bool {
        var minors: [Int] = []
        var light = 0, dark = 0
        for i in 0..<64 {
            let p = board[i]
            switch pieceType(p) {
            case PAWN, ROOK, QUEEN: if p != EMPTY { return false }
            case KNIGHT: minors.append(i)
            case BISHOP: minors.append(i); if (file(i) + rank(i)) % 2 == 1 { light += 1 } else { dark += 1 }
            default: break
            }
        }
        if minors.count <= 1 { return true }
        let onlyBishops = minors.allSatisfy { pieceType(board[$0]) == BISHOP }
        return onlyBishops && (light == 0 || dark == 0)
    }

    // MARK: SAN

    private static let pieceLetters: [Character] = ["P", "N", "B", "R", "Q", "K"]

    public func san(_ m: Move, legal: [Move]? = nil) -> String {
        let legal = legal ?? legalMoves()
        let p = board[m.from]
        let type = pieceType(p)
        var s = ""
        if type == KING && abs(m.to - m.from) == 2 {
            s = m.to > m.from ? "O-O" : "O-O-O"
        } else {
            let capture = board[m.to] != EMPTY || (type == PAWN && file(m.from) != file(m.to))
            if type == PAWN {
                if capture { s += String(UnicodeScalar(UInt8(97 + file(m.from)))) + "x" }
                s += squareName(m.to)
                if m.promo != 0 { s += "=" + String(Position.pieceLetters[m.promo - 1]) }
            } else {
                s += String(Position.pieceLetters[type - 1])
                let others = legal.filter { $0.to == m.to && $0.from != m.from && board[$0.from] == p }
                if !others.isEmpty {
                    let sameFile = others.contains { file($0.from) == file(m.from) }
                    let sameRank = others.contains { rank($0.from) == rank(m.from) }
                    if !sameFile { s += String(UnicodeScalar(UInt8(97 + file(m.from)))) }
                    else if !sameRank { s += String(UnicodeScalar(UInt8(49 + rank(m.from)))) }
                    else { s += squareName(m.from) }
                }
                if capture { s += "x" }
                s += squareName(m.to)
            }
        }
        let after = play(m)
        if after.isInCheck() { s += after.legalMoves().isEmpty ? "#" : "+" }
        return s
    }

    private static func stripSan(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "+", with: "").replacingOccurrences(of: "#", with: "")
            .replacingOccurrences(of: "!", with: "").replacingOccurrences(of: "?", with: "")
            .replacingOccurrences(of: "0-0-0", with: "O-O-O").replacingOccurrences(of: "0-0", with: "O-O")
            .replacingOccurrences(of: "=", with: "").replacingOccurrences(of: " ", with: "")
    }

    /// Parses a SAN move (check marks and annotations optional). Returns nil if it isn't legal here.
    public func parseSan(_ text: String) -> Move? {
        let wanted = Position.stripSan(text)
        if wanted.isEmpty { return nil }
        let legal = legalMoves()
        if let m = legal.first(where: { Position.stripSan(san($0, legal: legal)) == wanted }) { return m }
        return legal.first { Position.stripSan(san($0, legal: legal)).replacingOccurrences(of: "x", with: "") == wanted.replacingOccurrences(of: "x", with: "") }
    }

    public func parseUci(_ text: String) -> Move? {
        guard let m = Move.fromUci(text) else { return nil }
        return legalMoves().first { $0 == m }
    }

    // MARK: FEN

    public func toFen() -> String {
        var s = ""
        for r in stride(from: 7, through: 0, by: -1) {
            var empty = 0
            for f in 0...7 {
                let p = board[square(f, r)]
                if p == EMPTY { empty += 1 } else {
                    if empty > 0 { s += String(empty); empty = 0 }
                    s.append(pieceChar(p))
                }
            }
            if empty > 0 { s += String(empty) }
            if r > 0 { s += "/" }
        }
        s += whiteToMove ? " w " : " b "
        var c = ""
        if castling & CASTLE_WK != 0 { c += "K" }
        if castling & CASTLE_WQ != 0 { c += "Q" }
        if castling & CASTLE_BK != 0 { c += "k" }
        if castling & CASTLE_BQ != 0 { c += "q" }
        s += (c.isEmpty ? "-" : c) + " "
        s += (ep >= 0 ? squareName(ep) : "-") + " \(halfmove) \(fullmove)"
        return s
    }

    public func perft(_ depth: Int) -> Int {
        if depth == 0 { return 1 }
        let moves = legalMoves()
        if depth == 1 { return moves.count }
        var n = 0
        for m in moves { n += play(m).perft(depth - 1) }
        return n
    }

    public static let startFen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    public static let start: Position = try! fromFen(startFen)

    public static func empty(whiteToMove: Bool = true) -> Position {
        Position(board: [Int](repeating: 0, count: 64), whiteToMove: whiteToMove, castling: 0, ep: -1)
    }

    public struct FenError: Error, CustomStringConvertible { public let description: String }

    /// Parses a FEN string; castling/en-passant fields are taken as given (use `PositionValidator.sanitized` to repair them).
    public static func fromFen(_ fen: String) throws -> Position {
        let parts = fen.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).map(String.init)
        guard parts.count >= 2 else { throw FenError(description: "FEN needs at least a board and a side to move") }
        let rows = parts[0].split(separator: "/", omittingEmptySubsequences: false)
        guard rows.count == 8 else { throw FenError(description: "FEN board needs 8 ranks") }
        var b = [Int](repeating: 0, count: 64)
        for (i, row) in rows.enumerated() {
            let r = 7 - i
            var f = 0
            for ch in row {
                if let d = ch.wholeNumberValue, ch >= "1" && ch <= "8" { f += d }
                else {
                    let p = pieceFromChar(ch)
                    guard p != EMPTY && f < 8 else { throw FenError(description: "Bad FEN piece '\(ch)'") }
                    b[square(f, r)] = p
                    f += 1
                }
            }
            guard f == 8 else { throw FenError(description: "FEN rank \(r + 1) does not have 8 files") }
        }
        let white: Bool
        switch parts[1] { case "w": white = true; case "b": white = false; default: throw FenError(description: "Bad side to move") }
        var castling = 0
        if parts.count > 2 { for c in parts[2] { switch c {
            case "K": castling |= CASTLE_WK
            case "Q": castling |= CASTLE_WQ
            case "k": castling |= CASTLE_BK
            case "q": castling |= CASTLE_BQ
            default: break
        } } }
        let ep = parts.count > 3 ? squareFromName(parts[3]) : -1
        let half = parts.count > 4 ? (Int(parts[4]) ?? 0) : 0
        let full = parts.count > 5 ? (Int(parts[5]) ?? 1) : 1
        return Position(board: b, whiteToMove: white, castling: castling, ep: ep, halfmove: half, fullmove: full)
    }

    /// Convenience for known-good FEN strings.
    public static func fen(_ s: String) -> Position { try! fromFen(s) }
}
