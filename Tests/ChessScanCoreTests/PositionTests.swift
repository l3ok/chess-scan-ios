import XCTest
@testable import ChessScanCore

final class PositionTests: XCTestCase {
    private func perft(_ fen: String, _ d: Int) -> Int { Position.fen(fen).perft(d) }

    func testPerftStart() {
        XCTAssertEqual(perft(Position.startFen, 1), 20); XCTAssertEqual(perft(Position.startFen, 2), 400)
        XCTAssertEqual(perft(Position.startFen, 3), 8902); XCTAssertEqual(perft(Position.startFen, 4), 197281)
    }
    func testPerftKiwipete() {
        let f = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"
        XCTAssertEqual(perft(f, 1), 48); XCTAssertEqual(perft(f, 2), 2039); XCTAssertEqual(perft(f, 3), 97862)
    }
    func testPerftPosition3() {
        let f = "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1"
        XCTAssertEqual(perft(f, 1), 14); XCTAssertEqual(perft(f, 2), 191); XCTAssertEqual(perft(f, 3), 2812); XCTAssertEqual(perft(f, 4), 43238)
    }
    func testPerftPosition4() {
        let f = "r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1"
        XCTAssertEqual(perft(f, 1), 6); XCTAssertEqual(perft(f, 2), 264); XCTAssertEqual(perft(f, 3), 9467)
    }
    func testPerftPosition5() {
        let f = "rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8"
        XCTAssertEqual(perft(f, 1), 44); XCTAssertEqual(perft(f, 2), 1486); XCTAssertEqual(perft(f, 3), 62379)
    }
    func testPerftPosition6() {
        let f = "r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10"
        XCTAssertEqual(perft(f, 1), 46); XCTAssertEqual(perft(f, 2), 2079); XCTAssertEqual(perft(f, 3), 89890)
    }

    func testFenRoundTrip() {
        XCTAssertEqual(Position.start.toFen(), Position.startFen)
        let f = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"
        XCTAssertEqual(Position.fen(f).toFen(), f)
        XCTAssertThrowsError(try Position.fromFen("nonsense"))
    }

    func testEnPassantOnlyKeptWhenCapturable() {
        let afterE4 = Position.start.play(Move.fromUci("e2e4")!)
        XCTAssertEqual(afterE4.toFen(), "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1")
        let q = Position.start.play(Move.fromUci("d2d4")!).play(Move.fromUci("a7a6")!).play(Move.fromUci("d4d5")!).play(Move.fromUci("e7e5")!)
        XCTAssertEqual(q.ep, squareFromName("e6"))
        XCTAssertNotNil(q.parseSan("dxe6"))
    }

    func testSanBasicsAndDisambiguation() {
        let p = Position.start
        XCTAssertEqual(p.san(p.parseUci("e2e4")!), "e4")
        XCTAssertEqual(p.san(p.parseUci("g1f3")!), "Nf3")
        let r = Position.fen("4k3/8/8/8/8/8/4K3/R6R w - - 0 1")
        XCTAssertEqual(r.san(r.parseUci("a1d1")!), "Rad1"); XCTAssertEqual(r.san(r.parseUci("h1d1")!), "Rhd1")
        let d = Position.fen("4k3/8/8/8/8/8/8/R3K2R w KQ - 0 1")
        XCTAssertEqual(d.san(d.parseUci("a1d1")!), "Rd1"); XCTAssertEqual(d.san(d.parseUci("e1g1")!), "O-O"); XCTAssertEqual(d.san(d.parseUci("e1c1")!), "O-O-O")
        let promo = Position.fen("4k3/P7/8/8/8/8/8/4K3 w - - 0 1")
        XCTAssertEqual(promo.san(promo.parseUci("a7a8q")!), "a8=Q+"); XCTAssertEqual(promo.san(promo.parseUci("a7a8n")!), "a8=N")
    }

    func testSanParsingAcceptsVariants() {
        let p = Position.start
        XCTAssertEqual(p.parseSan("e4")!.uci, "e2e4"); XCTAssertEqual(p.parseSan("Nf3")!.uci, "g1f3"); XCTAssertNil(p.parseSan("Nf6"))
        let d = Position.fen("4k3/8/8/8/8/8/8/R3K2R w KQ - 0 1")
        XCTAssertEqual(d.parseSan("O-O")!.uci, "e1g1"); XCTAssertEqual(d.parseSan("0-0-0")!.uci, "e1c1")
    }

    func testMateAndStalemate() {
        XCTAssertEqual(Position.fen("rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3").status(), .checkmate)
        XCTAssertEqual(Position.fen("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1").status(), .stalemate)
        XCTAssertEqual(Position.fen("8/8/4k3/8/8/3KB3/8/8 w - - 0 1").status(), .drawInsufficientMaterial)
        XCTAssertEqual(Position.start.status(), .ongoing)
        let p = Position.fen("rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq - 0 2")
        XCTAssertEqual(p.san(p.parseSan("Qh4")!), "Qh4#")
    }

    func testValidatorFindsProblems() {
        XCTAssertTrue(PositionValidator.isValid(Position.start))
        XCTAssertTrue(PositionValidator.validate(Position.fen("8/8/8/8/8/8/8/4K3 w - - 0 1")).contains { $0.contains("no king") })
        XCTAssertTrue(PositionValidator.validate(Position.fen("4k3/8/8/8/8/8/8/3KK3 w - - 0 1")).contains { $0.contains("2 kings") })
        XCTAssertTrue(PositionValidator.validate(Position.fen("P3k3/8/8/8/8/8/8/4K3 w - - 0 1")).contains { $0.contains("pawn") })
        var b = Position.fen("4k3/8/8/8/8/8/8/R3K3 w - - 0 1").board
        b[squareFromName("a1")] = EMPTY; b[squareFromName("e2")] = makePiece(ROOK, true)
        let illegal = Position.fen("4k3/8/8/8/8/8/8/R3K3 w - - 0 1").with(board: b)
        XCTAssertTrue(PositionValidator.validate(illegal).contains { $0.contains("in check") })
        XCTAssertTrue(PositionValidator.isValid(illegal.withTurn(false)))
    }

    func testSanitizeDropsImpossibleCastlingAndEp() {
        let s = PositionValidator.sanitized(Position.fen("4k3/8/8/8/8/8/8/4K2R w KQkq e3 0 1"))
        XCTAssertEqual(s.castling, CASTLE_WK); XCTAssertEqual(s.ep, -1)
        XCTAssertEqual(PositionValidator.possibleCastling(Position.start), CASTLE_WK | CASTLE_WQ | CASTLE_BK | CASTLE_BQ)
    }

    func testOpeningsAreAllLegalAndGameText() {
        XCTAssertEqual(Openings.all.count, 48)
        for o in Openings.all { _ = o.toGame() }
        let g = Openings.all.first { $0.name == "Italian Game" }!.toGame()
        XCTAssertEqual(g.moveText(), "1. e4 e5 2. Nf3 Nc6 3. Bc4")
        XCTAssertEqual(g.undo(2).moveText(), "1. e4 e5 2. Nf3")
        XCTAssertEqual(PvFormat.format(Position.start, ["e2e4", "e7e5", "g1f3"])!.text, "1.e4 e5 2.Nf3")
    }
}
