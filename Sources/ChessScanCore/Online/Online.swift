import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Wire protocol version spoken with the game server (shared with the Android app and server/).
public let PROTOCOL = 1

/// Time controls offered: key as the server knows it, label for the user.
public enum ClockChoice: CaseIterable {
    case none, blitz3, blitz5, rapid10, rapid15
    public var key: String { switch self { case .none: return "none"; case .blitz3: return "3+2"; case .blitz5: return "5+0"; case .rapid10: return "10+0"; case .rapid15: return "15+10" } }
    public var label: String { switch self { case .none: return "No clock"; case .blitz3: return "3 + 2"; case .blitz5: return "5 min"; case .rapid10: return "10 min"; case .rapid15: return "15 + 10" } }
}

public struct ClockSpec: Equatable { public let baseMs: Int, incMs: Int
    public init(baseMs: Int, incMs: Int) { self.baseMs = baseMs; self.incMs = incMs } }

/// A seat in a game: `secret` proves who you are when you (re)connect.
public struct Seat: Equatable { public let code: String, secret: String, white: Bool, clockKey: String
    public init(code: String, secret: String, white: Bool, clockKey: String) { self.code = code; self.secret = secret; self.white = white; self.clockKey = clockKey } }

public struct GameResult: Equatable { public let winnerWhite: Bool?, reason: String
    public init(winnerWhite: Bool?, reason: String) { self.winnerWhite = winnerWhite; self.reason = reason } }

/// What the server says about a game (always the full picture, so a reconnect needs nothing else).
public struct ServerState: Equatable {
    public let code: String
    public let white: Bool
    public let status: String            // waiting / active / finished
    public let moves: [String]           // UCI
    public let clock: ClockSpec?
    public let remainingWhiteMs: Int, remainingBlackMs: Int
    public let turnSinceMs: Int          // server time when the side to move started
    public let serverNowMs: Int
    public let drawOfferedByWhite: Bool?
    public let result: GameResult?
    public let opponentConnected: Bool
    /// Engine hints: how many you hold (gifted by the opponent), how many the opponent holds, how many more you may give.
    public let hintsHave: Int, hintsOpponentHas: Int, giftsLeft: Int
}

public enum ServerMessage {
    case state(ServerState)
    case error(String)
    case matched(Seat)
    case noMatch
    /// The server accepted a request to spend a gifted hint: look at the position with your own engine now.
    case hintOk
}

public enum ServerProtocol {
    private static func int(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue }

    public static func parse(_ text: String) -> ServerMessage? {
        guard let data = text.data(using: .utf8), let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        switch o["t"] as? String {
        case "state":
            guard let code = o["code"] as? String, let you = o["you"] as? String, let status = o["status"] as? String,
                  let moves = o["moves"] as? [String], let rem = o["remaining"] as? [String: Any],
                  let w = int(rem["w"]), let b = int(rem["b"]), let since = int(o["turnSince"]), let now = int(o["serverNow"]) else { return nil }
            var clock: ClockSpec? = nil
            if let c = o["clock"] as? [String: Any], let base = int(c["base"]), let inc = int(c["inc"]) { clock = ClockSpec(baseMs: base, incMs: inc) }
            var result: GameResult? = nil
            if let r = o["result"] as? [String: Any], let reason = r["reason"] as? String {
                let win: Bool? = (r["winner"] as? String) == "w" ? true : ((r["winner"] as? String) == "b" ? false : nil)
                result = GameResult(winnerWhite: win, reason: reason)
            }
            let hints = o["hints"] as? [String: Any]
            let draw: Bool? = (o["drawOffer"] as? String) == "w" ? true : ((o["drawOffer"] as? String) == "b" ? false : nil)
            return .state(ServerState(code: code, white: you == "w", status: status, moves: moves, clock: clock, remainingWhiteMs: w, remainingBlackMs: b,
                                      turnSinceMs: since, serverNowMs: now, drawOfferedByWhite: draw, result: result,
                                      opponentConnected: (o["opponentConnected"] as? Bool) ?? false,
                                      hintsHave: int(hints?["have"]) ?? 0, hintsOpponentHas: int(hints?["opponentHas"]) ?? 0, giftsLeft: int(hints?["canGive"]) ?? 0))
        case "error": return .error((o["msg"] as? String) ?? "Error")
        case "matched":
            guard let code = o["code"] as? String, let secret = o["secret"] as? String, let color = o["color"] as? String else { return nil }
            return .matched(Seat(code: code, secret: secret, white: color == "w", clockKey: (o["clock"] as? String) ?? "none"))
        case "nomatch": return .noMatch
        case "hintok": return .hintOk
        default: return nil
        }
    }

    private static func json(_ d: [String: String]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
    public static func move(_ uci: String) -> String { json(["t": "move", "uci": uci]) }
    public static func simple(_ t: String) -> String { json(["t": t]) }
}

public protocol Connection: AnyObject { func send(_ text: String); func close() }

public protocol ConnectionListener: AnyObject {
    func onOpen()
    func onMessage(_ text: String)
    /// The socket ended. `httpStatus` is set when the server refused the connection (404 = game gone, 403 = not your seat, 426 = old app).
    func onClosed(httpStatus: Int?, reason: String)
}

public struct OnlineError: Error, CustomStringConvertible { public let description: String
    public init(_ d: String) { description = d } }

/// Talks to the game server. Calls that return are blocking; run them off the main thread.
public protocol OnlineApi: AnyObject {
    func create(color: String, clockKey: String) throws -> Seat
    func join(code: String) throws -> Seat
    func connectGame(seat: Seat, listener: ConnectionListener) -> Connection
    func connectLobby(clockKey: String, listener: ConnectionListener) -> Connection
    /// Link to put in an invitation, or nil when there is none.
    func inviteLink(code: String) -> String?
}

#if !os(Linux)
public final class HttpOnlineApi: NSObject, OnlineApi, URLSessionWebSocketDelegate {
    public static let defaultServer = "https://chess.annandale.me"
    private let baseUrl: String
    private lazy var session: URLSession = URLSession(configuration: .default, delegate: self, delegateQueue: nil)

    public init(baseUrl: String = HttpOnlineApi.defaultServer) { self.baseUrl = baseUrl }

    private func post(_ path: String, _ body: [String: String]) throws -> [String: Any] {
        var req = URLRequest(url: URL(string: baseUrl + path)!, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        var out: (Data?, URLResponse?, Error?) = (nil, nil, nil)
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { out = ($0, $1, $2); sem.signal() }.resume()
        sem.wait()
        if let e = out.2 { throw OnlineError(e.localizedDescription) }
        let code = (out.1 as? HTTPURLResponse)?.statusCode ?? 0
        let o = (out.0.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        if !(200...299).contains(code) { throw OnlineError((o["error"] as? String) ?? "The game server answered \(code)") }
        return o
    }

    private func seat(_ o: [String: Any]) throws -> Seat {
        guard let code = o["code"] as? String, let secret = o["secret"] as? String, let color = o["color"] as? String else { throw OnlineError("Unexpected answer from the server") }
        return Seat(code: code, secret: secret, white: color == "w", clockKey: (o["clock"] as? String) ?? "none")
    }

    public func create(color: String, clockKey: String) throws -> Seat { try seat(post("/api/create", ["color": color, "clock": clockKey])) }
    public func join(code: String) throws -> Seat { try seat(post("/api/join", ["code": code])) }
    public func inviteLink(code: String) -> String? { "\(baseUrl)/j/\(code)" }

    private var wsBase: String { baseUrl.replacingOccurrences(of: "http", with: "ws") }

    /// The seat secret goes in the Sec-WebSocket-Protocol header ("seat.<secret>"), not the URL, so it never lands in a log.
    private func open(_ url: String, _ secret: String?, _ listener: ConnectionListener) -> Connection {
        let task = session.webSocketTask(with: URL(string: url)!, protocols: secret.map { ["seat.\($0)"] } ?? [])
        let c = WsConnection(task, listener)
        lock.lock(); connections[task.taskIdentifier] = c; lock.unlock()
        task.resume()
        c.receiveLoop()
        return c
    }

    public func connectGame(seat: Seat, listener: ConnectionListener) -> Connection { open("\(wsBase)/ws/\(seat.code)?v=\(PROTOCOL)", seat.secret, listener) }
    public func connectLobby(clockKey: String, listener: ConnectionListener) -> Connection {
        let k = clockKey.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? clockKey
        return open("\(wsBase)/ws/lobby?v=\(PROTOCOL)&clock=\(k)", nil, listener)
    }

    private let lock = NSLock()
    private var connections: [Int: WsConnection] = [:]

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol `protocol`: String?) {
        lock.lock(); let c = connections[webSocketTask.taskIdentifier]; lock.unlock(); c?.listener?.onOpen()
    }
    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        finish(webSocketTask, status: nil, reason: reason.flatMap { String(data: $0, encoding: .utf8) } ?? "closed")
    }
    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let t = task as? URLSessionWebSocketTask else { return }
        let status = (task.response as? HTTPURLResponse)?.statusCode
        finish(t, status: status, reason: error?.localizedDescription ?? "connection failed")
    }
    private func finish(_ t: URLSessionWebSocketTask, status: Int?, reason: String) {
        lock.lock(); let c = connections.removeValue(forKey: t.taskIdentifier); lock.unlock()
        guard let c = c, let l = c.listener else { return }
        c.listener = nil          // report the end exactly once
        l.onClosed(httpStatus: status, reason: reason)
    }

    final class WsConnection: Connection {
        let task: URLSessionWebSocketTask
        var listener: ConnectionListener?
        init(_ t: URLSessionWebSocketTask, _ l: ConnectionListener) { task = t; listener = l }
        func send(_ text: String) { task.send(.string(text)) { _ in } }
        func close() { listener = nil; task.cancel(with: .normalClosure, reason: "bye".data(using: .utf8)) }
        func receiveLoop() {
            task.receive { [weak self] result in
                guard let self = self else { return }
                if case .success(let msg) = result {
                    if case .string(let s) = msg { self.listener?.onMessage(s) }
                    self.receiveLoop()
                }
            }
        }
    }
}
#endif
