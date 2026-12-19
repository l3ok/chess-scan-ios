import XCTest
@testable import ChessScan
import ChessScanCore

/// Runs the real in-process Stockfish inside the app (needs the network file fetched by scripts/fetch-stockfish.sh).
final class EngineIntegrationTests: XCTestCase {
    final class Collect: SearchListener {
        let done = DispatchSemaphore(value: 0)
        var best: String?
        var last: Analysis?
        func onUpdate(_ a: Analysis) {}
        func onBestMove(_ b: String?, _ a: Analysis) { best = b; last = a; done.signal() }
    }

    func testStockfishFindsMateInOne() throws {
        guard let engine = StockfishTransport.makeEngine() else { throw XCTSkip("network file missing from the app bundle") }
        engine.start()
        defer { engine.close() }
        let c = Collect()
        engine.search(SearchRequest(id: 1, fen: "6k1/5ppp/8/8/8/8/8/R3K3 w Q - 0 1", whiteToMove: true, multiPv: 1, movetimeMs: 500), c)
        XCTAssertEqual(c.done.wait(timeout: .now() + 30), .success)
        XCTAssertEqual(c.best, "a1a8")
        XCTAssertEqual(c.last?.lines.first?.eval.mate, 1)
    }

    func testControllerQuizUsesTheEngine() throws {
        guard StockfishTransport.networkPath() != nil else { throw XCTSkip("network file missing from the app bundle") }
        let c = AppController(engineFactory: { StockfishTransport.makeEngine() })
        defer { c.shutdown() }
        c.openEditorWith(board: Position.fen("6k1/5ppp/8/8/8/8/8/R3K3 w - - 0 1").board, whiteToMove: true, suspect: [])
        XCTAssertTrue(c.editorApply())
        c.trainer.startQuiz()
        let t0 = Date()
        while c.state.quiz?.phase == .analysing && Date().timeIntervalSince(t0) < 30 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertEqual(c.state.quiz?.bestSan, "Ra8#")
    }
}
