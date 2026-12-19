import Foundation

/// Checks that a (possibly photo-derived) position is something the engine can safely be given.
public enum PositionValidator {
    /// Human-readable problems; an empty list means the position is fine to analyse.
    public static func validate(_ pos: Position) -> [String] {
        var errors: [String] = []
        var wk = 0, bk = 0, wp = 0, bp = 0, wTotal = 0, bTotal = 0
        for sq in 0..<64 {
            let p = pos[sq]
            if p == EMPTY { continue }
            let white = isWhitePiece(p)
            if white { wTotal += 1 } else { bTotal += 1 }
            switch pieceType(p) {
            case KING: if white { wk += 1 } else { bk += 1 }
            case PAWN:
                if white { wp += 1 } else { bp += 1 }
                if rank(sq) == 0 || rank(sq) == 7 { errors.append("A pawn can't be on \(squareName(sq))") }
            default: break
            }
        }
        if wk != 1 { errors.append(wk == 0 ? "White has no king" : "White has \(wk) kings") }
        if bk != 1 { errors.append(bk == 0 ? "Black has no king" : "Black has \(bk) kings") }
        if wp > 8 { errors.append("White has \(wp) pawns") }
        if bp > 8 { errors.append("Black has \(bp) pawns") }
        if wTotal > 16 { errors.append("White has \(wTotal) pieces") }
        if bTotal > 16 { errors.append("Black has \(bTotal) pieces") }
        if wk == 1 && bk == 1 && pos.isInCheck(!pos.whiteToMove) {
            let who = pos.whiteToMove ? "Black" : "White"
            errors.append("\(who) is in check but it's \(pos.whiteToMove ? "White" : "Black")'s turn")
        }
        return errors
    }

    public static func isValid(_ pos: Position) -> Bool { validate(pos).isEmpty }

    /// Castling rights that the piece placement actually allows.
    public static func possibleCastling(_ pos: Position) -> Int {
        var c = 0
        if pos[4] == makePiece(KING, true) {
            if pos[7] == makePiece(ROOK, true) { c |= CASTLE_WK }
            if pos[0] == makePiece(ROOK, true) { c |= CASTLE_WQ }
        }
        if pos[60] == makePiece(KING, false) {
            if pos[63] == makePiece(ROOK, false) { c |= CASTLE_BK }
            if pos[56] == makePiece(ROOK, false) { c |= CASTLE_BQ }
        }
        return c
    }

    /// True if an en-passant target on `sq` is consistent with the board and side to move.
    public static func isPlausibleEp(_ pos: Position, _ sq: Int) -> Bool {
        if sq < 0 { return false }
        let white = pos.whiteToMove
        if rank(sq) != (white ? 5 : 2) { return false }
        let pawnSq = white ? sq - 8 : sq + 8
        let behindSq = white ? sq + 8 : sq - 8
        if pos[sq] != EMPTY || pos[behindSq] != EMPTY { return false }
        if pos[pawnSq] != makePiece(PAWN, !white) { return false }
        let mine = makePiece(PAWN, white)
        let f = file(pawnSq)
        return (f > 0 && pos[pawnSq - 1] == mine) || (f < 7 && pos[pawnSq + 1] == mine)
    }

    /// Drops castling rights / en-passant squares that the board cannot support, so the engine never sees them.
    public static func sanitized(_ pos: Position) -> Position {
        let castling = pos.castling & possibleCastling(pos)
        let ep = isPlausibleEp(pos, pos.ep) ? pos.ep : -1
        return Position(board: pos.board, whiteToMove: pos.whiteToMove, castling: castling, ep: ep, halfmove: pos.halfmove, fullmove: pos.fullmove)
    }
}
