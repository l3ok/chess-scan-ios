import Foundation

/// Piece codes: 0 = empty, 1..6 = white P N B R Q K, 9..14 = black p n b r q k.
public let EMPTY = 0
public let PAWN = 1
public let KNIGHT = 2
public let BISHOP = 3
public let ROOK = 4
public let QUEEN = 5
public let KING = 6

@inline(__always) public func pieceType(_ p: Int) -> Int { p & 7 }
@inline(__always) public func isWhitePiece(_ p: Int) -> Bool { p >= 1 && p <= 6 }
@inline(__always) public func isBlackPiece(_ p: Int) -> Bool { p >= 9 && p <= 14 }
@inline(__always) public func makePiece(_ type: Int, _ white: Bool) -> Int { white ? type : type + 8 }

private let pieceChars: [Character] = ["P", "N", "B", "R", "Q", "K"]

public func pieceChar(_ p: Int) -> Character {
    if p == EMPTY { return "." }
    let c = pieceChars[pieceType(p) - 1]
    return isWhitePiece(p) ? c : Character(c.lowercased())
}

public func pieceFromChar(_ c: Character) -> Int {
    guard let i = pieceChars.firstIndex(of: Character(c.uppercased())) else { return EMPTY }
    return makePiece(i + 1, c.isUppercase)
}

/// Squares are 0..63 with a1 = 0, b1 = 1, ... h1 = 7, a2 = 8, ... h8 = 63.
@inline(__always) public func file(_ sq: Int) -> Int { sq & 7 }
@inline(__always) public func rank(_ sq: Int) -> Int { sq >> 3 }
@inline(__always) public func square(_ file: Int, _ rank: Int) -> Int { rank * 8 + file }

public func squareName(_ sq: Int) -> String {
    let f = Character(UnicodeScalar(UInt8(97 + file(sq))))
    let r = Character(UnicodeScalar(UInt8(49 + rank(sq))))
    return "\(f)\(r)"
}

public func squareFromName(_ s: String) -> Int {
    let u = Array(s.utf8)
    guard u.count == 2, u[0] >= 97, u[0] <= 104, u[1] >= 49, u[1] <= 56 else { return -1 }
    return square(Int(u[0]) - 97, Int(u[1]) - 49)
}

/// `promo` is 0 or one of KNIGHT, BISHOP, ROOK, QUEEN.
public struct Move: Hashable, CustomStringConvertible {
    public let from: Int
    public let to: Int
    public let promo: Int
    public init(_ from: Int, _ to: Int, _ promo: Int = 0) { self.from = from; self.to = to; self.promo = promo }

    public var uci: String {
        squareName(from) + squareName(to) + (promo != 0 ? String(pieceChars[promo - 1]).lowercased() : "")
    }
    public var description: String { uci }

    public static func fromUci(_ s: String) -> Move? {
        let c = Array(s)
        if c.count < 4 { return nil }
        let f = squareFromName(String(c[0..<2])), t = squareFromName(String(c[2..<4]))
        if f < 0 || t < 0 { return nil }
        var promo = 0
        if c.count >= 5 {
            guard let i = pieceChars.firstIndex(of: Character(c[4].uppercased())) else { return nil }
            promo = i + 1
            if promo < KNIGHT || promo > QUEEN { return nil }
        }
        return Move(f, t, promo)
    }
}

public enum GameStatus { case ongoing, checkmate, stalemate, drawFiftyMoves, drawInsufficientMaterial }

public let CASTLE_WK = 1
public let CASTLE_WQ = 2
public let CASTLE_BK = 4
public let CASTLE_BQ = 8
