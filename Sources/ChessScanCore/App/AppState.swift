import Foundation

public enum ThemeMode: String, CaseIterable { case system, light, dark
    public var label: String { switch self { case .system: return "Follow phone"; case .light: return "Light"; case .dark: return "Dark" } } }
public enum Palette: String, CaseIterable { case green, blue, wood, purple, mono
    public var label: String { switch self { case .green: return "Green"; case .blue: return "Blue"; case .wood: return "Wood"; case .purple: return "Purple"; case .mono: return "Grey" } } }

public struct AppSettings: Equatable {
    public var themeMode: ThemeMode = .system
    public var palette: Palette = .green
    /// Version (build number) whose release notes the user has already seen (0 = never).
    public var lastSeenVersion = 0
    /// Seconds the engine analyses each position; 0 = keep thinking until the position changes.
    public var thinkSeconds = 10
    public var opponentElo = 1800
    public var showHints = true
    public var lines = 5
    /// Keep each confirmed photo (and the corrected board) on the device so recognition can be improved with the user's own set.
    public var saveSamples = true
    public init() {}
}

public protocol SettingsStore: AnyObject { func load() -> AppSettings; func save(_ s: AppSettings) }
public final class MemorySettings: SettingsStore {
    private var s: AppSettings
    public init(_ s: AppSettings = AppSettings()) { self.s = s }
    public func load() -> AppSettings { s }
    public func save(_ s: AppSettings) { self.s = s }
}

/// Stores settings in UserDefaults.
public final class DefaultsSettings: SettingsStore {
    private let d: UserDefaults
    public init(_ d: UserDefaults = .standard) { self.d = d }
    public func load() -> AppSettings {
        var s = AppSettings()
        s.themeMode = ThemeMode(rawValue: d.string(forKey: "themeMode") ?? "") ?? s.themeMode
        s.palette = Palette(rawValue: d.string(forKey: "palette") ?? "") ?? s.palette
        s.lastSeenVersion = d.integer(forKey: "lastSeenVersion")
        if d.object(forKey: "thinkSeconds") != nil { s.thinkSeconds = d.integer(forKey: "thinkSeconds") }
        if d.object(forKey: "opponentElo") != nil { s.opponentElo = d.integer(forKey: "opponentElo") }
        if d.object(forKey: "showHints") != nil { s.showHints = d.bool(forKey: "showHints") }
        if d.object(forKey: "lines") != nil { s.lines = d.integer(forKey: "lines") }
        if d.object(forKey: "saveSamples") != nil { s.saveSamples = d.bool(forKey: "saveSamples") }
        return s
    }
    public func save(_ s: AppSettings) {
        d.set(s.themeMode.rawValue, forKey: "themeMode"); d.set(s.palette.rawValue, forKey: "palette")
        d.set(s.lastSeenVersion, forKey: "lastSeenVersion"); d.set(s.thinkSeconds, forKey: "thinkSeconds")
        d.set(s.opponentElo, forKey: "opponentElo"); d.set(s.showHints, forKey: "showHints")
        d.set(s.lines, forKey: "lines"); d.set(s.saveSamples, forKey: "saveSamples")
    }
}

public enum OnlinePhase { case connecting, waiting, searching, playing, finished }

/// State of an online game; the board itself lives in `UiState.game`.
public struct OnlineUi {
    public var phase: OnlinePhase
    public var code: String? = nil
    public var youWhite = true
    public var clockKey = "none"
    public var clock: ClockSpec? = nil
    public var remainingWhiteMs = 0
    public var remainingBlackMs = 0
    /// Local time (the controller's elapsed clock) at which the remaining times above were received.
    public var receivedAtMs = 0
    /// Time the side to move had already used when the state was received.
    public var moverUsedMs = 0
    public var connected = false
    public var opponentConnected = true
    /// nil = no draw offer; true = you offered; false = the opponent offered.
    public var drawOfferedByYou: Bool? = nil
    public var result: GameResult? = nil
    public var link: String? = nil
    /// Hints gifted by the opponent that you still hold, how many you gave that are unspent, how many more you may give.
    public var hintsHave = 0
    public var hintsOpponentHas = 0
    public var giftsLeft = 0
    /// The move your own engine suggested after you spent a hint; cleared when the position changes.
    public var hint: Move? = nil
    public var hintBusy = false
    public init(phase: OnlinePhase, code: String? = nil, clockKey: String = "none") { self.phase = phase; self.code = code; self.clockKey = clockKey }

    public var active: Bool { phase == .playing }

    /// Time left for a side, counting down for the side to move. nil when there is no clock.
    public func remainingMs(white: Bool, whiteToMove: Bool, nowMs: Int) -> Int? {
        if clock == nil { return nil }
        let rem = white ? remainingWhiteMs : remainingBlackMs
        if !active || white != whiteToMove { return rem }
        return max(0, rem - moverUsedMs - (nowMs - receivedAtMs))
    }
}

public protocol SessionStore: AnyObject { func load() -> Seat?; func save(_ seat: Seat?) }
public final class MemorySession: SessionStore {
    private var s: Seat?
    public init(_ s: Seat? = nil) { self.s = s }
    public func load() -> Seat? { s }
    public func save(_ seat: Seat?) { s = seat }
}

/// Keeps an unfinished online game across app restarts (the seat secret is the only thing stored).
public final class DefaultsSession: SessionStore {
    private let d: UserDefaults
    public init(_ d: UserDefaults = .standard) { self.d = d }
    public func load() -> Seat? {
        guard let code = d.string(forKey: "seat.code"), let secret = d.string(forKey: "seat.secret") else { return nil }
        return Seat(code: code, secret: secret, white: d.bool(forKey: "seat.white"), clockKey: d.string(forKey: "seat.clock") ?? "none")
    }
    public func save(_ seat: Seat?) {
        if let s = seat { d.set(s.code, forKey: "seat.code"); d.set(s.secret, forKey: "seat.secret"); d.set(s.white, forKey: "seat.white"); d.set(s.clockKey, forKey: "seat.clock") }
        else { for k in ["seat.code", "seat.secret", "seat.white", "seat.clock"] { d.removeObject(forKey: k) } }
    }
}

public func onlineResultText(_ r: GameResult, youWhite: Bool) -> String {
    func who(_ white: Bool) -> String { white ? "White" : "Black" }
    let w = r.winnerWhite
    switch r.reason {
    case "checkmate": return "Checkmate — \(who(w ?? true)) wins" + (w == youWhite ? " (you won)" : " (you lost)")
    case "resignation": return "\(who(!(w ?? true))) resigned — \(who(w ?? true)) wins"
    case "timeout": return "\(who(!(w ?? true))) ran out of time — \(who(w ?? true)) wins"
    case "stalemate": return "Stalemate — draw"
    case "agreement": return "Draw by agreement"
    case "abandoned": return "The game was abandoned"
    default: return "Draw"
    }
}

public struct VsEngine: Equatable { public let userWhite: Bool; public let elo: Int
    public init(userWhite: Bool, elo: Int) { self.userWhite = userWhite; self.elo = elo } }

/// study: step through the line yourself. practice: play your side from memory, hints allowed. test: same, no hints.
public enum LearnMode { case study, practice, test
    public var label: String { switch self { case .study: return "Study"; case .practice: return "Practice"; case .test: return "Test" } } }

/// Learn-the-opening session: the user must find the book move for their side; the other side's moves are played automatically.
public struct LearnState {
    public var opening: Opening
    public var line: [Move]
    public var userWhite: Bool
    public var mode: LearnMode
    /// Plies of the line already on the board.
    public var index = 0
    public var mistakes = 0
    public var hints = 0
    /// Wrong tries on the move currently being asked.
    public var wrongTries = 0
    /// Book move to draw as an arrow (hint).
    public var hint: Move? = nil
    public var feedback: String? = nil
    public init(opening: Opening, line: [Move], userWhite: Bool, mode: LearnMode) { self.opening = opening; self.line = line; self.userWhite = userWhite; self.mode = mode }

    public var finished: Bool { index >= line.count }
    public var userTurn: Bool { !finished && mode != .study && (index % 2 == 0) == userWhite }
    /// How many of the user's own moves the line contains, and how many are done.
    public var userMovesTotal: Int { (line.count + (userWhite ? 1 : 0)) / 2 }
    public var userMovesDone: Int { (index + (userWhite ? 1 : 0)) / 2 }
}

public enum EngineStatus { case starting, ready, missing, failed }
public struct PendingPromotion: Equatable { public let from: Int, to: Int }

/// tool: -1 = none (move nothing), 0 = erase, otherwise a piece code.
public struct EditorState {
    public var board: [Int]
    public var whiteToMove: Bool
    public var castling: Int
    /// File 0..7 of the en-passant target square, or -1 for none.
    public var epFile: Int
    public var tool = -1
    public var flipped = false
    public var errors: [String] = []
    public var fromPhoto = false
    /// Squares the recogniser was unsure about (highlighted for checking).
    public var suspect: Set<Int> = []
    /// With no tool chosen: the square of the piece picked up, to be moved with the next tap (-1 = none).
    public var moveFrom = -1
    public init(board: [Int], whiteToMove: Bool, castling: Int, epFile: Int, flipped: Bool = false, fromPhoto: Bool = false, suspect: Set<Int> = []) {
        self.board = board; self.whiteToMove = whiteToMove; self.castling = castling; self.epFile = epFile
        self.flipped = flipped; self.fromPhoto = fromPhoto; self.suspect = suspect
    }
}

/// Photo-import state; the heavy lifting lives in the vision package, the controller only tracks it.
public struct ScanUi: Equatable { public var busy = false; public var error: String? = nil
    public init(busy: Bool = false, error: String? = nil) { self.busy = busy; self.error = error } }

public struct ReleaseNote { public let version: Int, title: String, items: [String] }

public struct UiState {
    public var game = Game.new()
    public var flipped = false
    public var analysis: Analysis? = nil
    public var thinking = false
    public var engineStatus = EngineStatus.starting
    public var engineName = ""
    public var problems: [String] = []
    public var selected: Int? = nil
    public var targets: Set<Int> = []
    public var promotion: PendingPromotion? = nil
    public var vsEngine: VsEngine? = nil
    public var settings = AppSettings()
    public var editor: EditorState? = nil
    public var result: String? = nil
    public var message: String? = nil
    public var scan: ScanUi? = nil
    public var learn: LearnState? = nil
    /// Release notes to show (newest first) because the app was updated; empty when there is nothing new.
    public var whatsNew: [ReleaseNote] = []
    public var online: OnlineUi? = nil
    /// Puzzle, drill, quiz or opening-card session, if one is running.
    public var train: TrainRun? = nil
    /// Moves taken back with Back, next one first; valid only while the board is at `forwardFen`.
    public var forward: [Move] = []
    public var forwardFen = ""
    public init() {}

    public var position: Position { game.position }
    public var canForward: Bool { !forward.isEmpty && vsEngine == nil && forwardFen == position.toFen() }
    public var engineToMove: Bool { vsEngine != nil && position.whiteToMove != vsEngine!.userWhite }

    public var puzzle: PuzzleRun? { get { if case .puzzle(let r)? = train { return r }; return nil } set { if let n = newValue { train = .puzzle(n) } } }
    public var drill: DrillRun? { get { if case .drill(let r)? = train { return r }; return nil } set { if let n = newValue { train = .drill(n) } } }
    public var quiz: QuizRun? { get { if case .quiz(let r)? = train { return r }; return nil } set { if let n = newValue { train = .quiz(n) } } }
    public var card: CardRun? { get { if case .card(let r)? = train { return r }; return nil } set { if let n = newValue { train = .card(n) } } }
}

/// Newest first. Add an entry here for every release that users should hear about.
public enum ReleaseNotes {
    public static let all: [ReleaseNote] = [
        ReleaseNote(version: 1, title: "Version 1 (iOS)", items: [
            "Scan a photo of a chessboard, check the position and get Stockfish's five best moves.",
            "Play against Stockfish from 48 named openings, learn openings with spaced repetition, and play other people online.",
            "Train: tactics puzzles, opening traps, endgame drills, find the best move, game review and opening quizzes.",
        ]),
    ]
    public static func since(_ seen: Int, _ current: Int) -> [ReleaseNote] { all.filter { $0.version > seen && $0.version <= current } }
}
