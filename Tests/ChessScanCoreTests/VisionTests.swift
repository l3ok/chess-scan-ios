import XCTest
@testable import ChessScanCore

final class VisionTests: XCTestCase {
    private func fixture(_ name: String) -> Data { try! Data(contentsOf: Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")!) }
    private func net() -> PieceNet { try! PieceNet.bundled() }

    private struct LE { // little-endian reader
        let d: Data; var o = 0
        init(_ d: Data) { self.d = d }
        mutating func int() -> Int { let v = Int(Int32(bitPattern: UInt32(d[o]) | UInt32(d[o+1]) << 8 | UInt32(d[o+2]) << 16 | UInt32(d[o+3]) << 24)); o += 4; return v }
        mutating func float() -> Float { let v = Float(bitPattern: UInt32(d[o]) | UInt32(d[o+1]) << 8 | UInt32(d[o+2]) << 16 | UInt32(d[o+3]) << 24); o += 4; return v }
    }

    func testHomographyMapsCornersAndCentre() {
        let corners = [Pt(100, 50), Pt(500, 80), Pt(520, 470), Pt(80, 440)]
        let hm = Homography.board(corners)!
        for (i, p) in [Pt(0, 0), Pt(8, 0), Pt(8, 8), Pt(0, 8)].enumerated() {
            let q = hm.map(p.x, p.y); XCTAssertEqual(q.x, corners[i].x, accuracy: 1e-6); XCTAssertEqual(q.y, corners[i].y, accuracy: 1e-6)
        }
        XCTAssertNil(Homography.board([Pt(0, 0), Pt(0, 0), Pt(0, 0), Pt(0, 0)]))
    }

    func testCellToSquareRotations() {
        XCTAssertEqual(BoardRecognizer.cellToSquare(0, 0, 0), sq("a8")); XCTAssertEqual(BoardRecognizer.cellToSquare(7, 7, 0), sq("h1"))
        XCTAssertEqual(BoardRecognizer.cellToSquare(0, 0, 2), sq("h1")); XCTAssertEqual(BoardRecognizer.cellToSquare(0, 0, 1), sq("h8"))
        XCTAssertEqual(BoardRecognizer.cellToSquare(0, 0, 3), sq("a1")); XCTAssertEqual(BoardRecognizer.cellToSquare(0, 0, 4), sq("a8"))
        for k in 0...3 { XCTAssertEqual(Set((0..<64).map { BoardRecognizer.cellToSquare($0 % 8, $0 / 8, k) }).count, 64) }
    }

    private func flat() -> [[Float]] { (0..<64).map { _ in (0..<13).map { $0 == 0 ? 0.9 : 0.1 / 12 } } }
    private func set(_ p: inout [[Float]], _ s: String, _ cls: Int, _ prob: Float = 0.95) {
        var row = [Float](repeating: (1 - prob) / 12, count: 13); row[cls] = prob; p[sq(s)] = row
    }

    func testDecoderRepairsKingsAndPawns() {
        var p = flat()
        set(&p, "e1", 6); set(&p, "e8", 12)
        set(&p, "a1", 1, 0.9)     // pawn on the back rank is forbidden
        let r = BoardDecoder.decode(p)
        XCTAssertEqual(r.board[sq("e1")], makePiece(KING, true)); XCTAssertEqual(r.board[sq("e8")], makePiece(KING, false))
        XCTAssertNotEqual(r.board[sq("a1")], makePiece(PAWN, true)); XCTAssertTrue(r.suspect.contains(sq("a1")))
        var q = flat(); set(&q, "e8", 12)    // no white king: the likeliest square gets one
        XCTAssertEqual(BoardDecoder.decode(q).board.filter { $0 == makePiece(KING, true) }.count, 1)
        var many = flat(); set(&many, "e1", 6); set(&many, "e8", 12)
        for f in ["a", "b", "c", "d", "e", "f", "g", "h"] { set(&many, f + "2", 1, 0.9); set(&many, f + "3", 1, 0.8) }
        XCTAssertEqual(BoardDecoder.decode(many).board.filter { $0 == makePiece(PAWN, true) }.count, 8)
        for c in 0...12 { XCTAssertEqual(BoardDecoder.pieceToClass(BoardDecoder.classToPiece(c)), c) }
    }

    /// The Swift network must give the same scores as the PyTorch model it was exported from.
    func testNetworkMatchesPyTorch() {
        var r = LE(fixture("parity.bin")); let n = r.int(); let len = Cropper.cropSize; let net = net()
        for _ in 0..<n {
            let x = (0..<len).map { _ in r.float() }; let want = (0..<13).map { _ in r.float() }
            let got = net.logits(x)
            for i in 0..<13 { XCTAssertEqual(got[i], want[i], accuracy: 2e-3, "logit \(i)") }
        }
    }

    private struct Sample { let img: ArrayPixels; let corners: [Pt]; let meta: [String: Any] }
    private func sample() -> Sample {
        var r = LE(fixture("sample_board.raw")); let w = r.int(), h = r.int()
        var px = [UInt32](repeating: 0, count: w * h)
        for i in 0..<(w * h) { let rr = UInt32(r.d[r.o]), g = UInt32(r.d[r.o + 1]), b = UInt32(r.d[r.o + 2]); r.o += 3; px[i] = 0xFF000000 | rr << 16 | g << 8 | b }
        let meta = try! JSONSerialization.jsonObject(with: fixture("sample_board.json")) as! [String: Any]
        let c = meta["corners"] as! [[Double]]
        return Sample(img: ArrayPixels(width: w, height: h, pixels: px), corners: c.map { Pt($0[0], $0[1]) }, meta: meta)
    }

    /// Cell crops must match what the Python training pipeline produced.
    func testCropsMatchPythonPipeline() {
        let s = sample(); let hm = Homography.board(s.corners)!
        var r = LE(fixture("sample_crops.bin")); let len = Cropper.cropSize
        var buf = [Float]()
        for cell in s.meta["crop_cells"] as! [Int] {
            let want = (0..<len).map { _ in r.float() }
            Cropper.crop(s.img, hm, cell % 8, cell / 8, into: &buf)
            var worst: Float = 0
            for i in 0..<len { worst = max(worst, abs(want[i] - buf[i])) }
            XCTAssertLessThan(worst, 0.02, "cell \(cell)")
        }
    }

    func testRecognisesTheSamplePhoto() {
        let s = sample(); let net = net(); let labels = s.meta["labels"] as! [Int]; let hm = Homography.board(s.corners)!
        var right = 0; var buf = [Float]()
        for cell in 0..<64 {
            Cropper.crop(s.img, hm, cell % 8, cell / 8, into: &buf)
            let l = net.logits(buf)
            if l.firstIndex(of: l.max()!) == labels[cell] { right += 1 }
        }
        XCTAssertGreaterThanOrEqual(right, 54, "only \(right)/64 squares")
        let rec = BoardRecognizer.recognize(s.img, corners: s.corners, rotation: 0, net: net)
        XCTAssertNotNil(rec)
    }
}
