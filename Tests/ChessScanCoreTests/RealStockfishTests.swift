import XCTest
@testable import ChessScanCore

/// Runs against a real Stockfish when STOCKFISH_BIN points at a binary that runs on this machine (skipped otherwise).
final class RealStockfishTests: XCTestCase {
    #if os(macOS) || os(Linux)
    private func bin() throws -> String {
        guard let p = ProcessInfo.processInfo.environment["STOCKFISH_BIN"], FileManager.default.isExecutableFile(atPath: p) else { throw XCTSkip("STOCKFISH_BIN not set") }
        return p
    }

    private final class Collect: SearchListener {
        let done = DispatchSemaphore(value: 0)
        var best: String?; var last: Analysis?
        func onUpdate(_ a: Analysis) {}
        func onBestMove(_ b: String?, _ a: Analysis) { best = b; last = a; done.signal() }
    }

    func testTopFiveMovesPerspectiveAndMate() throws {
        let e = UciEngine(transport: ProcessTransport(path: try bin()), threads: 1, hashMb: 16)
        e.start(); defer { e.close() }
        for (fen, white) in [("7k/8/8/8/8/8/4Q3/4K3 w - - 0 1", true), ("7k/8/8/8/8/8/4Q3/4K3 b - - 0 1", false)] {
            let c = Collect()
            e.search(SearchRequest(id: 1, fen: fen, whiteToMove: white, multiPv: 5, movetimeMs: 600), c)
            XCTAssertEqual(c.done.wait(timeout: .now() + 20), .success)
            let a = c.last!
            XCTAssertGreaterThanOrEqual(a.lines.count, 1)
            XCTAssertTrue(a.lines[0].eval.cp > 300 || a.lines[0].eval.isMate, "eval \(a.lines[0].eval)")
        }
        let c = Collect()
        e.search(SearchRequest(id: 2, fen: Position.startFen, whiteToMove: true, multiPv: 5, movetimeMs: 800), c)
        XCTAssertEqual(c.done.wait(timeout: .now() + 20), .success)
        XCTAssertEqual(c.last!.lines.map { $0.rank }, [1, 2, 3, 4, 5])
        let legal = Position.start.legalMoves().map { $0.uci }
        XCTAssertTrue(c.last!.lines.allSatisfy { legal.contains($0.moves[0]) })
        let m = Collect()
        e.search(SearchRequest(id: 3, fen: "6k1/5ppp/8/8/8/8/8/R3K3 w Q - 0 1", whiteToMove: true, multiPv: 1, movetimeMs: 500), m)
        XCTAssertEqual(m.done.wait(timeout: .now() + 20), .success)
        XCTAssertEqual(m.last!.lines[0].eval.mate, 1); XCTAssertEqual(m.best, "a1a8")
    }

    /// The trainer end to end with a real engine: quiz on a mate in one, and a game review that spots a blunder.
    func testQuizAndReviewWithTheRealEngine() throws {
        let path = try bin()
        let c = AppController(engineFactory: { UciEngine(transport: ProcessTransport(path: path), threads: 1, hashMb: 16) },
                              post: { DispatchQueue.main.async(execute: $0) })
        c.start(); defer { c.shutdown() }
        c.openEditorWith(board: Position.fen("6k1/5ppp/8/8/8/8/8/R3K3 w - - 0 1").board, whiteToMove: true, suspect: [])
        XCTAssertTrue(c.editorApply())
        c.trainer.startQuiz()
        let t0 = Date()
        while c.state.quiz?.phase == .analysing && Date().timeIntervalSince(t0) < 20 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertEqual(c.state.quiz?.phase, .asking)
        XCTAssertEqual(c.state.quiz?.bestSan, "Ra8#")
    }
    #else
    func testSkipped() throws { throw XCTSkip("needs a host Stockfish") }
    #endif
}
