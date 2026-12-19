import Foundation

public struct Recognition {
    /// Piece codes indexed by chess square (a1 = 0).
    public let board: [Int]
    /// Probability of the chosen class per chess square.
    public let confidence: [Float]
    /// Squares worth double-checking (low confidence, or altered by the chess-rule constraints).
    public let suspect: Set<Int>
}

public enum BoardDecoder {
    public static let suspectBelow: Float = 0.85

    /// Network class (0 empty, 1..6 white PNBRQK, 7..12 black pnbrqk) -> piece code.
    public static func classToPiece(_ cls: Int) -> Int { cls == 0 ? EMPTY : (cls <= 6 ? cls : cls + 2) }
    public static func pieceToClass(_ p: Int) -> Int { p == EMPTY ? 0 : (p <= 6 ? p : p - 2) }

    public static func softmax(_ logits: [Float]) -> [Float] {
        let m = logits.max() ?? 0
        let e = logits.map { Float(exp(Double($0 - m))) }
        let s = e.reduce(0, +)
        return e.map { $0 / s }
    }

    /// Index of the largest value (first one wins ties, like Kotlin's maxByOrNull).
    private static func argmax<S: Sequence>(_ items: S, _ key: (Int) -> Float) -> Int? where S.Element == Int {
        var best: Int? = nil; var bestV = -Float.infinity
        for i in items { let v = key(i); if best == nil || v > bestV { best = i; bestV = v } }
        return best
    }

    /// `probs` holds 13 class probabilities per chess square. Picks the most likely class per square, then repairs
    /// what chess forbids: pawns on the first/last rank, and anything but exactly one king per colour (and at most 8 pawns).
    public static func decode(_ probs: [[Float]]) -> Recognition {
        var p = probs
        for sq in 0..<64 where rank(sq) == 0 || rank(sq) == 7 { p[sq][1] = 0; p[sq][7] = 0 }
        var cls = (0..<64).map { sq in argmax(0..<p[sq].count) { p[sq][$0] }! }
        var changed = Set<Int>()

        func next(_ sq: Int, _ banned: Set<Int>) -> Int {
            argmax((0..<p[sq].count).filter { !banned.contains($0) }) { p[sq][$0] }!
        }

        for (king, pawn) in [(6, 1), (12, 7)] {
            let kings = (0..<64).filter { cls[$0] == king }
            if kings.count > 1 {
                let keep = argmax(kings) { p[$0][king] }!
                for sq in kings where sq != keep { cls[sq] = next(sq, [king]); changed.insert(sq) }
            } else if kings.isEmpty {
                let sq = argmax(0..<64) { p[$0][king] - p[$0][cls[$0]] }!
                cls[sq] = king; changed.insert(sq)
            }
            // stable sort by probability, like Kotlin's sortedBy
            let pawns = (0..<64).filter { cls[$0] == pawn }.enumerated().sorted {
                let a = p[$0.element][pawn], b = p[$1.element][pawn]
                return a != b ? a < b : $0.offset < $1.offset
            }.map { $0.element }
            if pawns.count > 8 { for sq in pawns.prefix(pawns.count - 8) { cls[sq] = next(sq, [pawn]); changed.insert(sq) } }
        }
        let board = cls.map { classToPiece($0) }
        let conf = (0..<64).map { probs[$0][cls[$0]] }
        let suspect = Set((0..<64).filter { conf[$0] < suspectBelow || changed.contains($0) })
        return Recognition(board: board, confidence: conf, suspect: suspect)
    }
}

public enum BoardRecognizer {
    /// Chess square shown in photo cell (col, row) (row 0 = top) once the picture has been turned clockwise `rotation` times
    /// (0..3) so that White is at the bottom.
    public static func cellToSquare(_ col: Int, _ row: Int, _ rotation: Int) -> Int {
        var c = col, r = row
        for _ in 0..<(((rotation % 4) + 4) % 4) { let nc = 7 - r; r = c; c = nc }
        return square(c, 7 - r)
    }

    /// `corners` are the board's TL, TR, BR, BL in the photo. Returns nil if the corners are degenerate.
    public static func recognize(_ img: PixelSource, corners: [Pt], rotation: Int, net: PieceNet) -> Recognition? {
        guard let hm = Homography.board(corners) else { return nil }
        var probs = [[Float]](repeating: [Float](repeating: 0, count: PieceNet.classes), count: 64)
        var buf = [Float](repeating: 0, count: Cropper.cropSize)
        for row in 0..<8 { for col in 0..<8 {
            Cropper.crop(img, hm, col, row, into: &buf)
            probs[cellToSquare(col, row, rotation)] = BoardDecoder.softmax(net.logits(buf))
        } }
        return BoardDecoder.decode(probs)
    }

    /// Upright, rectified picture of the board (size x size ARGB) for the orientation preview.
    public static func rectify(_ img: PixelSource, corners: [Pt], rotation: Int, size: Int) -> [UInt32]? {
        guard let hm = Homography.board(corners) else { return nil }
        var out = [UInt32](repeating: 0, count: size * size)
        let maxX = Double(img.width) - 1.001, maxY = Double(img.height) - 1.001
        for py in 0..<size { for px in 0..<size {
            var x = (Double(px) + 0.5) / Double(size) * 8
            var y = (Double(py) + 0.5) / Double(size) * 8
            for _ in 0..<(((rotation % 4) + 4) % 4) { let nx = y; y = 8 - x; x = nx }   // undo the clockwise turns
            let p = hm.map(x, y)
            let sx = min(max(p.x - 0.5, 0), maxX), sy = min(max(p.y - 0.5, 0), maxY)
            out[py * size + px] = img.argb(Int(sx), Int(sy)) | 0xFF000000
        } }
        return out
    }
}
