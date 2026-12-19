import XCTest
@testable import ChessScanCore

final class UciTests: XCTestCase {
    func testParsesCentipawnLine() {
        let i = UciParser.parseInfo("info depth 18 seldepth 25 multipv 2 score cp -34 nodes 123456 nps 2000000 hashfull 10 tbhits 0 time 61 pv e7e5 g1f3 b8c6")!
        XCTAssertEqual(i.depth, 18); XCTAssertEqual(i.multipv, 2); XCTAssertEqual(i.score.cp, -34); XCTAssertNil(i.score.mate)
        XCTAssertEqual(i.pv, ["e7e5", "g1f3", "b8c6"]); XCTAssertEqual(i.nps, 2000000)
    }
    func testParsesMateAndBounds() {
        XCTAssertEqual(UciParser.parseInfo("info depth 9 multipv 1 score mate 3 nodes 10 pv h5f7 e8f7")!.score.mate, 3)
        XCTAssertTrue(UciParser.parseInfo("info depth 9 multipv 1 score cp 120 lowerbound nodes 10 pv e2e4")!.score.lowerBound)
    }
    func testIgnoresStringAndEmptyInfo() {
        XCTAssertNil(UciParser.parseInfo("info string NNUE evaluation using nn-1234.nnue"))
        XCTAssertNil(UciParser.parseInfo("info depth 5 score cp 10"))
        XCTAssertNil(UciParser.parseInfo("bestmove e2e4"))
        XCTAssertEqual(UciParser.parseBestMove("bestmove e2e4 ponder e7e5"), "e2e4")
        XCTAssertNil(UciParser.parseBestMove("bestmove (none)"))
    }
    func testEvalText() {
        XCTAssertEqual(Eval(35).text(), "+0.35"); XCTAssertEqual(Eval(-120).text(), "-1.20"); XCTAssertEqual(Eval(0).text(), "0.00")
        XCTAssertEqual(Eval(30000, mate: 4).text(), "M4"); XCTAssertEqual(Eval(-30000, mate: -2).text(), "-M2")
        XCTAssertEqual(Eval(0).whiteShare(), 0.5, accuracy: 1e-9)
        XCTAssertEqual(UciScore(cp: 50, mate: nil).toWhite(false), Eval(-50))
    }

    private final class Collect: SearchListener {
        var updates: [Analysis] = []; var best: [String?] = []; var finals: [Analysis] = []
        func onUpdate(_ a: Analysis) { updates.append(a) }
        func onBestMove(_ b: String?, _ a: Analysis) { best.append(b); finals.append(a) }
    }

    private func readyEngine() -> (UciEngine, FakeTransport) {
        let t = FakeTransport()
        let e = UciEngine(transport: t, minEmitIntervalMs: 0)
        e.start()
        t.emit("id name Stockfish 19"); t.emit("option name UCI_Elo type spin default 1320 min 1320 max 3190"); t.emit("uciok"); t.emit("readyok")
        return (e, t)
    }

    func testHandshakeAndSearchLifecycle() {
        let (e, t) = readyEngine()
        XCTAssertEqual(e.engineName, "Stockfish 19"); XCTAssertEqual(e.eloRange, 1320...3190); XCTAssertEqual(e.currentPhase, .idle)
        XCTAssertTrue(t.sentLines().contains("setoption name Threads value 2"))
        let c = Collect()
        e.search(SearchRequest(id: 1, fen: Position.startFen, whiteToMove: true, multiPv: 2, movetimeMs: 500), c)
        XCTAssertTrue(t.sentLines().contains("setoption name MultiPV value 2")); XCTAssertEqual(t.sentLines().last, "go movetime 500")
        t.emit("info depth 10 multipv 1 score cp 30 pv e2e4 e7e5"); t.emit("info depth 10 multipv 2 score cp 20 pv d2d4 d7d5"); t.emit("bestmove e2e4")
        XCTAssertEqual(c.best, ["e2e4"]); XCTAssertEqual(c.finals[0].lines.map { $0.rank }, [1, 2]); XCTAssertTrue(c.finals[0].finished)
        XCTAssertEqual(e.currentPhase, .idle)
    }

    func testBlackScoresAreFlippedToWhiteAndNewSearchWaitsForBestmove() {
        let (e, t) = readyEngine()
        let c = Collect(), c2 = Collect()
        e.search(SearchRequest(id: 1, fen: "7k/8/8/8/8/8/4Q3/4K3 b - - 0 1", whiteToMove: false, multiPv: 1, movetimeMs: 100), c)
        t.emit("info depth 5 multipv 1 score cp -900 pv h8g8")
        XCTAssertEqual(c.updates.last?.lines[0].eval.cp, 900)
        e.search(SearchRequest(id: 2, fen: Position.startFen, whiteToMove: true, multiPv: 1, movetimeMs: 100), c2)
        XCTAssertEqual(t.sentLines().last, "stop")
        t.emit("info depth 6 multipv 1 score cp -10 pv h8g8"); t.emit("bestmove h8g8")      // stale output of search 1
        XCTAssertTrue(c.best.isEmpty); XCTAssertEqual(t.sentLines().last, "go movetime 100")
        t.emit("bestmove e2e4"); XCTAssertEqual(c2.best, ["e2e4"])
    }

    func testStrengthLimitIsClampedAndReset() {
        let (e, t) = readyEngine()
        e.search(SearchRequest(id: 1, fen: Position.startFen, whiteToMove: true, multiPv: 1, movetimeMs: 100, limitElo: 900), Collect())
        XCTAssertTrue(t.sentLines().contains("setoption name UCI_LimitStrength value true")); XCTAssertTrue(t.sentLines().contains("setoption name UCI_Elo value 1320"))
        t.emit("bestmove e2e4")
        e.search(SearchRequest(id: 2, fen: Position.startFen, whiteToMove: true, multiPv: 1, movetimeMs: 100), Collect())
        XCTAssertTrue(t.sentLines().contains("setoption name UCI_LimitStrength value false"))
    }

    func testEngineEndingReportsFailure() {
        let (e, t) = readyEngine()
        var msg: String?; e.onFailure { msg = $0 }
        t.emit(nil)
        XCTAssertEqual(msg, "Engine stopped unexpectedly"); XCTAssertEqual(e.currentPhase, .failed)
    }
}
