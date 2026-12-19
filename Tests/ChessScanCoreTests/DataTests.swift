import XCTest
@testable import ChessScanCore

final class DataTests: XCTestCase {
    func testEveryBundledPuzzleIsLegal() {
        let all = PuzzleThemes.bundled()
        XCTAssertEqual(all.count, 540)
        for p in all { XCTAssertNotNil(p.prepare(), "puzzle \(p.id) is illegal") }
        for p in all where p.themes.contains("mateIn1") {
            let prep = p.prepare()!
            XCTAssertEqual(prep.game.position.play(prep.line[0]).status(), .checkmate, "mate-in-1 \(p.id)")
        }
    }
    func testParseIsRobust() {
        XCTAssertEqual(PuzzleThemes.parse("bad line\nx\tfen\tm\tnotanumber\tfork\n\n").count, 0)
        XCTAssertEqual(PuzzleThemes.parse("a\t6k1/5ppp/8/8/8/8/5PPP/R5K1 b - - 0 1\tg8h8 a1a8\t600\tmateIn1 short").count, 1)
    }
    func testTrapsDrillsAndIdeas() {
        for (i, t) in Traps.all.enumerated() { XCTAssertNotNil(t.toPuzzle(i).prepare(), t.name) }
        for d in Drills.all { let g = d.startGame(); XCTAssertTrue(PositionValidator.isValid(g.position), d.id); XCTAssertFalse(g.position.legalMoves().isEmpty, d.id) }
        for o in Openings.all { XCTAssertNotNil(OpeningIdeas.of(o.name), o.name) }
    }
    func testPieceNetLoadsAndDecodesEmptyBoardsSanely() throws {
        let net = try PieceNet.bundled()
        let out = net.logits([Float](repeating: 0, count: Cropper.cropSize))
        XCTAssertEqual(out.count, 13)
        XCTAssertEqual(BoardDecoder.softmax(out).reduce(0, +), 1, accuracy: 1e-4)
        XCTAssertThrowsError(try PieceNet(data: Data([1, 2, 3])))
    }
}
