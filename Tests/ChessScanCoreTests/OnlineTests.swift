import XCTest
@testable import ChessScanCore

final class FakeOnlineApi: OnlineApi {
    final class Conn: Connection {
        let listener: ConnectionListener
        var sent: [String] = []
        init(_ l: ConnectionListener) { listener = l }
        func send(_ text: String) { sent.append(text) }
        func close() {}
    }
    var games: [Conn] = []
    func create(color: String, clockKey: String) throws -> Seat { Seat(code: "ABC234", secret: "s1", white: true, clockKey: clockKey) }
    func join(code: String) throws -> Seat { Seat(code: code, secret: "s2", white: false, clockKey: "none") }
    func connectGame(seat: Seat, listener: ConnectionListener) -> Connection { let c = Conn(listener); games.append(c); return c }
    func connectLobby(clockKey: String, listener: ConnectionListener) -> Connection { let c = Conn(listener); games.append(c); return c }
    func inviteLink(code: String) -> String? { "https://example.test/j/\(code)" }
}

final class OnlineTests: XCTestCase {
    func stateJson(_ you: String, _ moves: [String], hints: (Int, Int, Int)? = nil) -> String {
        var o: [String: Any] = ["v": 1, "t": "state", "code": "ABC234", "you": you, "status": "active", "moves": moves, "clock": NSNull(),
                                "remaining": ["w": 0, "b": 0], "turnSince": 1000, "serverNow": 1000, "drawOffer": NSNull(), "result": NSNull(), "opponentConnected": true]
        if let h = hints { o["hints"] = ["have": h.0, "opponentHas": h.1, "canGive": h.2] }
        return String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self)
    }

    func testStateParsingAndHintMessage() {
        guard case .state(let s)? = ServerProtocol.parse(stateJson("b", ["e2e4"], hints: (1, 0, 3))) else { return XCTFail() }
        XCTAssertEqual(s.hintsHave, 1); XCTAssertEqual(s.giftsLeft, 3); XCTAssertFalse(s.white); XCTAssertEqual(s.moves, ["e2e4"])
        guard case .state(let old)? = ServerProtocol.parse(stateJson("w", [])) else { return XCTFail() }   // an older server sends no hints
        XCTAssertEqual(old.hintsHave, 0)
        guard case .hintOk? = ServerProtocol.parse(#"{"v":1,"t":"hintok"}"#) else { return XCTFail() }
        XCTAssertEqual(ServerProtocol.move("e2e4"), #"{"t":"move","uci":"e2e4"}"#)
    }

    func testGiftedHintIsSpentAndAnsweredByTheLocalEngine() {
        let api = FakeOnlineApi(); let t = FakeTransport()
        let c = AppController(engineFactory: { UciEngine(transport: t, minEmitIntervalMs: 0) }, post: { $0() }, background: { $0() }, onlineApi: api)
        c.onlineJoin("abc234")
        let conn = api.games.last!
        conn.listener.onMessage(stateJson("b", ["e2e4"], hints: (1, 0, 3)))
        XCTAssertEqual(c.state.online!.hintsHave, 1)
        c.onlineGiftHint(); XCTAssertEqual(conn.sent.last, #"{"t":"gift"}"#)
        c.onlineUseHint(); XCTAssertEqual(conn.sent.last, #"{"t":"usehint"}"#)
        conn.listener.onMessage(#"{"v":1,"t":"hintok"}"#)
        XCTAssertTrue(c.state.online!.hintBusy)
        t.emit("id name Stockfish"); t.emit("uciok"); t.emit("readyok")
        t.emit("info depth 12 multipv 1 score cp -20 pv e7e5 g1f3"); t.emit("bestmove e7e5")
        XCTAssertFalse(c.state.online!.hintBusy); XCTAssertEqual(c.state.online!.hint, Move(sq("e7"), sq("e5")))
        conn.listener.onMessage(stateJson("b", ["e2e4"], hints: (0, 0, 3)))
        XCTAssertNotNil(c.state.online!.hint)
        conn.listener.onMessage(stateJson("b", ["e2e4", "e7e5"], hints: (0, 0, 3)))
        XCTAssertNil(c.state.online!.hint)
    }

    func testHintWithoutEngineSaysSo() {
        let api = FakeOnlineApi()
        let c = AppController(engineFactory: { nil }, post: { $0() }, background: { $0() }, onlineApi: api)
        c.onlineJoin("abc234")
        api.games.last!.listener.onMessage(stateJson("b", ["e2e4"], hints: (1, 0, 3)))
        api.games.last!.listener.onMessage(#"{"v":1,"t":"hintok"}"#)
        XCTAssertFalse(c.state.online!.hintBusy); XCTAssertNotNil(c.state.message)
    }
}
