import Foundation

/// All app logic: the board, engine analysis, playing the engine, learning, training, online games and the editor.
/// Not tied to any UI framework; the SwiftUI layer observes `state` through `onChange`.
public final class AppController: TrainHost {
    public private(set) var state: UiState { didSet { onChange?(state) } }
    /// Called (on the thread that changed the state, normally the main thread) after every state change.
    public var onChange: ((UiState) -> Void)?

    private let engineFactory: () -> UciEngine?
    private let settingsStore: SettingsStore
    /// Runs a block on the thread that owns the state (engine and network callbacks arrive on other threads).
    private let post: (@escaping () -> Void) -> Void
    private let background: (@escaping () -> Void) -> Void
    private let clock: () -> Int
    private let onlineApi: OnlineApi?
    private let sessionStore: SessionStore
    /// Runs a task after a delay in milliseconds (used to retry a dropped connection).
    private let scheduler: (Int, @escaping () -> Void) -> Void
    /// Monotonic milliseconds, for the game clocks.
    private let elapsed: () -> Int

    private var engine: UciEngine?
    /// Called when a board that came from a photo is confirmed in the editor.
    public var onPhotoBoardConfirmed: ((Position) -> Void)?
    private var requestId = 0
    public private(set) var trainer: Trainer!

    public init(engineFactory: @escaping () -> UciEngine?,
                settingsStore: SettingsStore = MemorySettings(),
                post: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) },
                background: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.global().async(execute: $0) },
                clock: @escaping () -> Int = { Int(Date().timeIntervalSince1970 * 1000) },
                onlineApi: OnlineApi? = nil,
                sessionStore: SessionStore = MemorySession(),
                scheduler: @escaping (Int, @escaping () -> Void) -> Void = { ms, r in DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms), execute: r) },
                elapsed: @escaping () -> Int = { Int(DispatchTime.now().uptimeNanoseconds / 1_000_000) },
                puzzleSource: @escaping () -> [Puzzle] = { [] },
                progressStore: ProgressStore = MemoryProgress(),
                random: RandomNumberGenerator = SystemRandomNumberGenerator()) {
        self.engineFactory = engineFactory; self.settingsStore = settingsStore; self.post = post; self.background = background
        self.clock = clock; self.onlineApi = onlineApi; self.sessionStore = sessionStore; self.scheduler = scheduler; self.elapsed = elapsed
        var s = UiState(); s.settings = settingsStore.load()
        state = s
        trainer = Trainer(host: self, store: progressStore, puzzleSource: puzzleSource, random: random)
    }

    // MARK: TrainHost

    public var ui: UiState { state }
    public func update(_ f: (inout UiState) -> Void) { var s = state; f(&s); state = s }
    public func search(fen: String, whiteToMove: Bool, multiPv: Int, movetimeMs: Int, done: @escaping (Analysis?) -> Void) { trainSearch(fen, multiPv, movetimeMs, done) }
    public func cancelSearch() { requestId += 1; engine?.stop() }
    public func refresh() { refreshAnalysis() }
    public func now() -> Int { clock() }

    /// One engine search for the trainer; any newer search (or a cancel) makes this one's answer be dropped.
    private func trainSearch(_ fen: String, _ multiPv: Int, _ movetimeMs: Int, _ done: @escaping (Analysis?) -> Void) {
        engine?.stop()
        requestId += 1
        let id = requestId
        guard let e = ensureEngine(), let parsed = try? Position.fromFen(fen) else { done(nil); return }
        let pos = PositionValidator.sanitized(parsed)
        let req = SearchRequest(id: id, fen: pos.toFen(), whiteToMove: pos.whiteToMove, multiPv: multiPv, movetimeMs: movetimeMs)
        e.search(req, ClosureListener(best: { [weak self] _, analysis in self?.post { if let s = self, id == s.requestId { done(analysis) } } }))
    }

    // MARK: engine lifecycle

    public func start() { refreshAnalysis() }

    /// App went to the background: stop thinking so the engine doesn't drain the battery.
    public func pause() {
        requestId += 1
        engine?.stop()
        update { $0.thinking = false }
    }

    /// App is visible again: pick the analysis (or the engine's reply) back up.
    public func resume() {
        let s = state
        if s.quiz != nil { trainer.resume(); return }
        if s.puzzle != nil || s.card != nil { return }
        if let o = s.online { if conn == nil && lobby == nil && seat != nil && o.phase != .finished { connectGame() }; return }
        if s.editor != nil || s.scan != nil || s.thinking || s.analysis?.finished == true { return }
        refreshAnalysis()
    }

    public func shutdown() { engine?.close(); engine = nil }

    private func ensureEngine() -> UciEngine? {
        if let e = engine, e.currentPhase != .failed && e.currentPhase != .closed { return e }
        engine?.close(); engine = nil
        guard let e = engineFactory() else { update { $0.engineStatus = .missing }; return nil }
        update { $0.engineStatus = .starting }
        e.onReady { [weak self, weak e] in self?.post { guard let self = self, let e = e else { return }; self.update { $0.engineStatus = .ready; $0.engineName = e.engineName } } }
        e.onFailure { [weak self, weak e] msg in
            self?.post { guard let self = self, let e = e, self.engine === e else { return }; self.update { $0.engineStatus = .failed; $0.thinking = false; $0.message = msg } }
        }
        e.start()
        engine = e
        return e
    }

    // MARK: analysis

    private func resultText(_ g: Game) -> String? {
        switch g.status() {
        case .checkmate: return "Checkmate — \(g.position.whiteToMove ? "Black" : "White") wins"
        case .stalemate: return "Stalemate — draw"
        case .drawFiftyMoves: return "Draw by the fifty-move rule"
        case .drawInsufficientMaterial: return "Draw — insufficient material"
        case .ongoing: return g.isThreefoldRepetition() ? "Draw by repetition" : nil
        }
    }

    /// (Re)starts analysis, or the engine's reply, for the current position.
    private func refreshAnalysis() {
        switch state.train { case .puzzle?, .card?, .quiz?: return; default: break }   // these never use the live analysis
        engine?.stop()
        let s = state
        if s.learn != nil || s.online != nil {   // learning an opening, or playing a person: no engine involvement
            requestId += 1
            update { $0.analysis = nil; $0.thinking = false; $0.problems = []; $0.result = nil }
            return
        }
        let pos = s.game.position
        let problems = PositionValidator.validate(pos)
        let result = problems.isEmpty ? resultText(s.game) : nil
        requestId += 1
        update { $0.analysis = nil; $0.thinking = false; $0.problems = problems; $0.result = result }
        let isDrill = s.drill != nil
        if !problems.isEmpty || result != nil { if isDrill { trainer.drillFinished() }; return }
        if isDrill && trainer.drillFinished() { return }
        let vs = s.vsEngine
        let engineTurn = vs != nil && pos.whiteToMove != vs!.userWhite
        if !engineTurn && vs != nil && (!s.settings.showHints || isDrill) { _ = ensureEngine(); return }
        guard let e = ensureEngine() else { return }
        let safe = PositionValidator.sanitized(pos)
        let id = requestId
        update { $0.thinking = true }
        if engineTurn, let vs = vs {
            let req = SearchRequest(id: id, fen: safe.toFen(), whiteToMove: safe.whiteToMove, multiPv: 1, movetimeMs: 900,
                                    limitElo: vs.elo < Drills.fullStrength ? vs.elo : nil)
            e.search(req, ClosureListener(best: { [weak self] best, _ in self?.post { if let s = self, id == s.requestId { s.applyEngineMove(best) } } }))
        } else {
            let ms: Int? = s.settings.thinkSeconds <= 0 ? nil : s.settings.thinkSeconds * 1000
            let req = SearchRequest(id: id, fen: safe.toFen(), whiteToMove: safe.whiteToMove, multiPv: s.settings.lines, movetimeMs: ms)
            e.search(req, ClosureListener(
                update: { [weak self] a in self?.post { if let s = self, id == s.requestId { s.update { $0.analysis = a } } } },
                best: { [weak self] _, a in self?.post { if let s = self, id == s.requestId { s.update { $0.analysis = a; $0.thinking = false } } } }))
        }
    }

    private func applyEngineMove(_ uci: String?) {
        guard let u = uci, let m = state.game.position.parseUci(u) else { update { $0.thinking = false }; return }
        update { $0.game = $0.game.play(m); $0.selected = nil; $0.targets = []; $0.thinking = false }
        refreshAnalysis()
    }

    // MARK: board interaction

    public func onSquareTap(_ sq: Int) {
        let s = state
        if s.promotion != nil || s.editor != nil || s.result != nil || !s.problems.isEmpty || s.engineToMove { return }
        if let l = s.learn, !l.userTurn { return }
        if s.card != nil { return }
        if let p = s.puzzle, p.over { return }
        if let q = s.quiz, q.phase != .asking { return }
        if let d = s.drill, d.outcome != nil { return }
        if let o = s.online, !(o.active && s.position.whiteToMove == o.youWhite) { return }
        let pos = s.position
        let sel = s.selected
        if let sel = sel, s.targets.contains(sq) {
            let moves = pos.legalMoves(from: sel).filter { $0.to == sq }
            if moves.count > 1 { update { $0.promotion = PendingPromotion(from: sel, to: sq) } }
            else if moves.count == 1 { playMove(moves[0]) }
            return
        }
        let p = pos[sq]
        if p != EMPTY && isWhitePiece(p) == pos.whiteToMove && sq != sel {
            let targets = Set(pos.legalMoves(from: sq).map { $0.to })
            update { $0.selected = sq; $0.targets = targets }
        } else { update { $0.selected = nil; $0.targets = [] } }
    }

    public func choosePromotion(_ pieceType: Int) {
        guard let pr = state.promotion else { return }
        update { $0.promotion = nil }
        if let m = state.position.legalMoves().first(where: { $0.from == pr.from && $0.to == pr.to && $0.promo == pieceType }) { playMove(m) }
    }

    public func cancelPromotion() { update { $0.promotion = nil; $0.selected = nil; $0.targets = [] } }

    public func playMove(_ m: Move) {
        if state.learn != nil { learnMove(m); return }
        if state.online != nil { onlineMove(m); return }
        if let t = state.train { if case .drill = t {} else { trainer.onMove(m); return } }
        update {
            let g = $0.game.play(m)
            let keep = $0.canForward && $0.forward[0] == m
            $0.game = g; $0.selected = nil; $0.targets = []; $0.promotion = nil
            $0.forward = keep ? Array($0.forward.dropFirst()) : []; $0.forwardFen = g.position.toFen()
        }
        refreshAnalysis()
    }

    /// Plays again the move taken back with `undo` (free analysis only).
    public func redo() {
        let s = state
        guard s.canForward, s.learn == nil, s.online == nil, s.train == nil else { return }
        playMove(s.forward[0])
    }

    /// Plays the engine suggestion with the given 1-based rank (from the current analysis).
    public func playSuggestion(_ rank: Int) {
        let s = state
        if s.engineToMove { return }
        guard let line = s.analysis?.lines.first(where: { $0.rank == rank }), let u = line.moves.first, let m = s.position.parseUci(u) else { return }
        playMove(m)
    }

    public func undo() {
        let s = state
        if s.learn != nil || s.online != nil || s.train != nil || s.game.moves.isEmpty { return }
        var g = s.game.undo()
        if let vs = s.vsEngine, !g.moves.isEmpty, g.position.whiteToMove != vs.userWhite { g = g.undo() }
        let back: [Move] = s.vsEngine == nil ? [s.game.moves.last!.move] + (s.canForward ? s.forward : []) : []
        update { $0.game = g; $0.selected = nil; $0.targets = []; $0.promotion = nil; $0.forward = back; $0.forwardFen = g.position.toFen() }
        refreshAnalysis()
    }

    public func flipBoard() { update { $0.flipped.toggle() } }

    /// Changes who moves next. The board becomes a fresh game from this position (earlier moves can't be kept).
    public func setSideToMove(_ white: Bool) {
        let s = state
        if s.online != nil || s.position.whiteToMove == white { return }
        let p = PositionValidator.sanitized(s.position.withTurn(white))
        update { $0.game = Game.from(p); $0.selected = nil; $0.targets = []; $0.promotion = nil; $0.learn = nil; $0.train = nil }
        refreshAnalysis()
    }

    // MARK: new game

    public func newGame(userWhite: Bool, opening: Opening, playEngine: Bool, elo: Int) {
        if state.online != nil { return }
        let g = opening.toGame()
        update {
            $0.game = g; $0.flipped = !userWhite; $0.selected = nil; $0.targets = []; $0.promotion = nil; $0.editor = nil; $0.scan = nil
            $0.learn = nil; $0.train = nil; $0.vsEngine = playEngine ? VsEngine(userWhite: userWhite, elo: elo) : nil; $0.message = nil
        }
        refreshAnalysis()
    }

    /// Stop playing the engine but keep the position (continue as free analysis).
    public func endEngineGame() { update { $0.vsEngine = nil }; refreshAnalysis() }

    // MARK: learn an opening

    public func startLearning(_ opening: Opening, userWhite: Bool, mode: LearnMode) {
        if state.online != nil { return }
        let line = opening.toGame().moves.map { $0.move }
        if line.isEmpty { return }
        let (l, g) = autoReply(LearnState(opening: opening, line: line, userWhite: userWhite, mode: mode), Game.new())
        update {
            $0.game = g; $0.flipped = !userWhite; $0.selected = nil; $0.targets = []; $0.promotion = nil
            $0.editor = nil; $0.scan = nil; $0.vsEngine = nil; $0.message = nil; $0.learn = l; $0.train = nil
        }
        refreshAnalysis()
    }

    /// Plays the book replies for the side the user is not learning, until it is the user's turn or the line ends.
    private func autoReply(_ l0: LearnState, _ g0: Game) -> (LearnState, Game) {
        var l = l0, g = g0
        if l.mode != .study {
            while !l.finished && (l.index % 2 == 0) != l.userWhite { g = g.play(l.line[l.index]); l.index += 1 }
        }
        if l.finished { l.hint = nil; l.feedback = finishText(l) }
        return (l, g)
    }

    private func finishText(_ l: LearnState) -> String {
        switch l.mode {
        case .study: return "That is the whole line. Now try it from memory."
        default:
            if l.mistakes == 0 && l.hints == 0 { return "Perfect — the whole line with no mistakes." }
            return "Line complete — \(l.mistakes) wrong \(l.mistakes == 1 ? "try" : "tries"), \(l.hints) \(l.hints == 1 ? "hint" : "hints")."
        }
    }

    private func learnMove(_ m: Move) {
        let s = state
        guard var l = s.learn, l.userTurn else { return }
        let expected = l.line[l.index]
        if m.from == expected.from && m.to == expected.to && m.promo == expected.promo {
            let san = s.game.position.san(m)
            l.index += 1; l.wrongTries = 0; l.hint = nil; l.feedback = "\(san) — correct."
            let (nl, ng) = autoReply(l, s.game.play(m))
            update { $0.game = ng; $0.learn = nl; $0.selected = nil; $0.targets = []; $0.promotion = nil }
            if nl.finished { trainer.recordLearn(nl.opening, nl.userWhite, nl.mode, mistakes: nl.mistakes, hints: nl.hints) }
        } else {
            let tries = l.wrongTries + 1
            let auto = l.mode == .practice && tries >= 2
            l.mistakes += 1; l.wrongTries = tries
            if auto { if l.hint == nil { l.hints += 1 }; l.hint = expected }
            l.feedback = "That is not the book move — try again." + (auto ? " The arrow shows the move." : "")
            update { $0.learn = l; $0.selected = nil; $0.targets = []; $0.promotion = nil }
        }
        refreshAnalysis()
    }

    public func learnHint() {
        guard var l = state.learn, l.mode == .practice, l.userTurn, l.hint == nil else { return }
        l.hint = l.line[l.index]; l.hints += 1; l.feedback = "The arrow shows the book move."
        update { $0.learn = l }
    }

    /// Study mode: play the next move of the line.
    public func learnNext() {
        let s = state
        guard var l = s.learn, l.mode == .study, !l.finished else { return }
        let m = l.line[l.index]
        let san = s.game.position.san(m)
        l.index += 1; l.feedback = san
        if l.finished { l.feedback = finishText(l) }
        update { $0.game = $0.game.play(m); $0.learn = l; $0.selected = nil; $0.targets = [] }
        if l.finished { trainer.recordLearn(l.opening, l.userWhite, l.mode, mistakes: l.mistakes, hints: l.hints) }
    }

    public func learnBack() {
        guard var l = state.learn, l.mode == .study, l.index > 0 else { return }
        l.index -= 1; l.feedback = nil
        update { $0.game = $0.game.undo(); $0.learn = l; $0.selected = nil; $0.targets = [] }
    }

    public func learnRestart(_ mode: LearnMode? = nil) {
        guard let l = state.learn else { return }
        startLearning(l.opening, userWhite: l.userWhite, mode: mode ?? l.mode)
    }

    /// Leave learning but keep the position on the board (free analysis).
    public func exitLearning() { update { $0.learn = nil; $0.train = nil; $0.selected = nil; $0.targets = [] }; refreshAnalysis() }

    /// After finishing the line: continue the game against Stockfish from here.
    public func learnPlayOn() {
        let s = state
        guard let l = s.learn else { return }
        update { $0.learn = nil; $0.train = nil; $0.vsEngine = VsEngine(userWhite: l.userWhite, elo: s.settings.opponentElo); $0.selected = nil; $0.targets = [] }
        refreshAnalysis()
    }

    // MARK: what's new

    private var pendingVersion = 0

    /// Call once at start-up with the installed build number.
    public func checkWhatsNew(_ currentVersion: Int) {
        let seen = settingsStore.load().lastSeenVersion
        if seen >= currentVersion { return }
        let notes = ReleaseNotes.since(seen, currentVersion)
        if notes.isEmpty { markSeen(currentVersion); return }
        update { $0.whatsNew = notes }
        pendingVersion = currentVersion
    }

    public func showWhatsNew() { update { $0.whatsNew = Array(ReleaseNotes.all.prefix(3)) } }

    public func dismissWhatsNew() {
        update { $0.whatsNew = [] }
        if pendingVersion > 0 { markSeen(pendingVersion); pendingVersion = 0 }
    }

    private func markSeen(_ v: Int) { patchSettings { $0.lastSeenVersion = v } }

    /// Changes settings from inside the controller, keeping the saved copy and the UI copy in step.
    private func patchSettings(_ f: (inout AppSettings) -> Void) {
        var s = state.settings; f(&s)
        settingsStore.save(s)
        update { $0.settings = s }
    }

    // MARK: online games

    private var conn: Connection?
    private var lobby: Connection?
    private var seat: Seat?
    private var connGen = 0
    private var retries = 0

    /// Create a game and wait for a friend to join with the code.
    public func onlineCreate(color: String, clock: ClockChoice) {
        guard let api = onlineApi else { return showMessage("Online play is not available in this build") }
        if state.online != nil { return }
        beginOnline(OnlineUi(phase: .connecting, clockKey: clock.key))
        let gen = connGen
        background { [weak self] in
            let r = Result { try api.create(color: color, clockKey: clock.key) }
            self?.post {
                guard let self = self, gen == self.connGen else { return }
                switch r { case .success(let seat): self.enterOnline(seat); case .failure(let e): self.failOnline("Could not create the game: \(e)") }
            }
        }
    }

    /// Join a friend's game by its code.
    public func onlineJoin(_ code: String) {
        guard let api = onlineApi else { return showMessage("Online play is not available in this build") }
        if state.online != nil { return }
        let c = code.trimmingCharacters(in: .whitespaces).uppercased()
        beginOnline(OnlineUi(phase: .connecting, code: c))
        let gen = connGen
        background { [weak self] in
            let r = Result { try api.join(code: c) }
            self?.post {
                guard let self = self, gen == self.connGen else { return }
                switch r { case .success(let seat): self.enterOnline(seat); case .failure(let e): self.failOnline("\(e)") }
            }
        }
    }

    private final class LobbyListener: ConnectionListener {
        weak var owner: AppController?; let gen: Int
        init(_ o: AppController, _ g: Int) { owner = o; gen = g }
        func onOpen() {}
        func onMessage(_ text: String) {
            owner?.post { [weak self] in
                guard let o = self?.owner, self!.gen == o.connGen else { return }
                switch ServerProtocol.parse(text) {
                case .matched(let seat)?: o.lobby = nil; o.enterOnline(seat)
                case .noMatch?: o.failOnline("Nobody else was looking for a game. Try again, or invite a friend.")
                default: break
                }
            }
        }
        func onClosed(httpStatus: Int?, reason: String) {
            owner?.post { [weak self] in
                guard let o = self?.owner, self!.gen == o.connGen, o.lobby != nil else { return }
                o.failOnline(httpStatus == 426 ? "Please update Chess Scan to play online" : "Could not reach the game server")
            }
        }
    }

    /// Pair with whoever else is looking for a game with the same clock.
    public func onlineQuickMatch(clock: ClockChoice) {
        guard let api = onlineApi else { return showMessage("Online play is not available in this build") }
        if state.online != nil { return }
        beginOnline(OnlineUi(phase: .searching, clockKey: clock.key))
        lobbyListener = LobbyListener(self, connGen)
        lobby = api.connectLobby(clockKey: clock.key, listener: lobbyListener!)
    }
    private var lobbyListener: LobbyListener?
    private var gameListener: GameListener?

    /// Picks up a game that was in progress when the app was closed.
    public func restoreOnline() {
        guard let saved = sessionStore.load(), onlineApi != nil, state.online == nil else { return }
        beginOnline(OnlineUi(phase: .connecting, code: saved.code))
        enterOnline(saved)
    }

    private func beginOnline(_ o: OnlineUi) {
        engine?.stop(); requestId += 1
        connGen += 1
        update {
            $0.online = o; $0.game = Game.new(); $0.learn = nil; $0.train = nil; $0.vsEngine = nil; $0.editor = nil; $0.scan = nil; $0.analysis = nil; $0.thinking = false
            $0.problems = []; $0.result = nil; $0.selected = nil; $0.targets = []; $0.promotion = nil
        }
    }

    private func failOnline(_ msg: String) {
        lobby?.close(); lobby = nil; conn?.close(); conn = nil; connGen += 1
        sessionStore.save(nil); seat = nil
        update { $0.online = nil; $0.message = msg }
        refreshAnalysis()
    }

    private func enterOnline(_ s: Seat) {
        seat = s; retries = 0
        sessionStore.save(s)
        let link = onlineApi?.inviteLink(code: s.code)
        update {
            $0.flipped = !s.white
            var o = $0.online ?? OnlineUi(phase: .connecting)
            o.code = s.code; o.youWhite = s.white; o.link = link
            $0.online = o
        }
        connectGame()
    }

    private final class GameListener: ConnectionListener {
        weak var owner: AppController?; let gen: Int
        init(_ o: AppController, _ g: Int) { owner = o; gen = g }
        func onOpen() { owner?.post { [weak self] in
            guard let o = self?.owner, self!.gen == o.connGen else { return }
            o.retries = 0; o.update { if var on = $0.online { on.connected = true; $0.online = on } } } }
        func onMessage(_ text: String) { owner?.post { [weak self] in
            guard let o = self?.owner, self!.gen == o.connGen else { return }
            o.onServerMessage(ServerProtocol.parse(text)) } }
        func onClosed(httpStatus: Int?, reason: String) { owner?.post { [weak self] in
            guard let o = self?.owner, self!.gen == o.connGen else { return }
            o.onConnectionLost(httpStatus) } }
    }

    private func connectGame() {
        guard let api = onlineApi, let s = seat else { return }
        connGen += 1
        let gen = connGen
        conn?.close()
        gameListener = GameListener(self, gen)
        conn = api.connectGame(seat: s, listener: gameListener!)
    }

    private func onConnectionLost(_ httpStatus: Int?) {
        conn = nil
        guard var o = state.online else { return }
        o.connected = false
        update { $0.online = o }
        switch httpStatus {
        case 404?, 403?: if o.phase == .finished { return }; failOnline("That game has ended or is no longer available")
        case 426?: failOnline("Please update Chess Scan to play online")
        default:
            if o.phase == .finished { return }
            let gen = connGen
            let delay = min(15_000, 1_000 << min(retries, 4)); retries += 1
            scheduler(delay) { [weak self] in self?.post {
                guard let self = self, gen == self.connGen, self.conn == nil, self.state.online != nil else { return }
                self.connectGame() } }
        }
    }

    private func onServerMessage(_ m: ServerMessage?) {
        switch m {
        case .error(let msg)?: showMessage(msg)
        case .state(let s)?: applyServerState(s)
        case .hintOk?: runOnlineHint()
        default: break
        }
    }

    private func applyServerState(_ st: ServerState) {
        guard var o = state.online else { return }
        var g = Game.new()
        for u in st.moves {
            guard let mv = g.position.parseUci(u) else { failOnline("The game went out of sync"); return }
            g = g.play(mv)
        }
        let phase: OnlinePhase = st.status == "waiting" ? .waiting : (st.status == "active" ? .playing : .finished)
        o.phase = phase; o.code = st.code; o.youWhite = st.white; o.clock = st.clock
        o.remainingWhiteMs = st.remainingWhiteMs; o.remainingBlackMs = st.remainingBlackMs
        o.receivedAtMs = elapsed(); o.moverUsedMs = max(0, st.serverNowMs - st.turnSinceMs)
        o.connected = true; o.opponentConnected = st.opponentConnected
        o.drawOfferedByYou = st.drawOfferedByWhite.map { $0 == st.white }; o.result = st.result
        o.hintsHave = st.hintsHave; o.hintsOpponentHas = st.hintsOpponentHas; o.giftsLeft = st.giftsLeft
        if st.moves.count != state.game.moves.count { o.hint = nil }
        update {
            $0.game = g; $0.selected = nil; $0.targets = []; $0.promotion = nil
            $0.result = st.result.map { onlineResultText($0, youWhite: st.white) }
            $0.online = o
        }
        if phase == .finished { sessionStore.save(nil) }
    }

    private func onlineMove(_ m: Move) {
        let s = state
        guard let o = s.online, o.active, s.position.whiteToMove == o.youWhite else { return }
        // Show the move at once; the server's reply replaces the board with the truth (and corrects it if the move was refused).
        var o2 = o; o2.hint = nil
        update { $0.game = $0.game.play(m); $0.selected = nil; $0.targets = []; $0.promotion = nil; $0.online = o2 }
        conn?.send(ServerProtocol.move(m.uci))
    }

    public func nowMs() -> Int { elapsed() }
    /// Give the opponent one engine hint to use whenever they like (a few per game).
    public func onlineGiftHint() { conn?.send(ServerProtocol.simple("gift")) }
    /// Spend a hint the opponent gave you: the server checks it is your turn, then your own engine looks at the position.
    public func onlineUseHint() { if state.online?.hintBusy != true { conn?.send(ServerProtocol.simple("usehint")) } }

    private func runOnlineHint() {
        let s = state
        guard var o = s.online else { return }
        let pos = s.position
        o.hintBusy = true
        update { $0.online = o }
        trainSearch(pos.toFen(), 1, 1500) { [weak self] a in
            guard let self = self else { return }
            let m = a?.lines.first?.moves.first.flatMap { pos.parseUci($0) }
            self.update { cur in
                guard var on = cur.online else { return }
                on.hintBusy = false
                if cur.position == pos { on.hint = m }
                cur.online = on
            }
            if m == nil { self.showMessage("The engine is not available, so the hint could not be shown") }
        }
    }

    public func onlineResign() { conn?.send(ServerProtocol.simple("resign")) }
    public func onlineOfferDraw() { conn?.send(ServerProtocol.simple("draw")) }
    public func onlineAcceptDraw() { conn?.send(ServerProtocol.simple("accept")) }
    public func onlineDeclineDraw() { conn?.send(ServerProtocol.simple("decline")) }

    /// Leave the online screen. After a finished game the position stays for analysis; a game waiting for its opponent is cancelled.
    public func onlineLeave() {
        guard let o = state.online else { return }
        if o.phase == .playing { return }   // resign first: leaving would strand the opponent
        lobby?.close(); lobby = nil; conn?.close(); conn = nil; connGen += 1
        sessionStore.save(nil); seat = nil
        let keep = o.phase == .finished
        update { $0.online = nil; $0.result = nil; if !keep { $0.game = Game.new(); $0.flipped = false } }
        refreshAnalysis()
    }

    // MARK: settings

    public func updateSettings(_ s: AppSettings) {
        settingsStore.save(s)
        let old = state.settings
        let changed = old.thinkSeconds != s.thinkSeconds || old.opponentElo != s.opponentElo || old.showHints != s.showHints || old.lines != s.lines
        update { $0.settings = s }
        if changed { refreshAnalysis() }   // only engine-related settings restart the analysis
    }

    public func dismissMessage() { update { $0.message = nil } }
    public func showMessage(_ text: String) { update { $0.message = text } }

    // MARK: position editor

    public func openEditor() {
        let s = state
        if s.online != nil { return }
        let p = s.position
        update {
            $0.editor = self.validated(EditorState(board: p.board, whiteToMove: p.whiteToMove, castling: p.castling, epFile: p.ep >= 0 ? file(p.ep) : -1, flipped: s.flipped))
            $0.selected = nil; $0.targets = []; $0.promotion = nil; $0.learn = nil; $0.train = nil
        }
        engine?.stop()
    }

    /// Opens the editor with a recognised board. `suspect` marks squares to double-check.
    public func openEditorWith(board: [Int], whiteToMove: Bool, suspect: Set<Int>, flipped: Bool = false) {
        if state.online != nil { return }
        let probe = Position(board: board, whiteToMove: whiteToMove, castling: 0, ep: -1)
        update {
            $0.editor = self.validated(EditorState(board: board, whiteToMove: whiteToMove, castling: PositionValidator.possibleCastling(probe), epFile: -1,
                                                   flipped: flipped, fromPhoto: true, suspect: suspect))
            $0.scan = nil; $0.selected = nil; $0.targets = []; $0.promotion = nil; $0.learn = nil; $0.train = nil
        }
        engine?.stop()
    }

    private func toPosition(_ e: EditorState) -> Position {
        let probe = Position(board: e.board, whiteToMove: e.whiteToMove, castling: 0, ep: -1)
        let castling = e.castling & PositionValidator.possibleCastling(probe)
        let ep = (0...7).contains(e.epFile) ? square(e.epFile, e.whiteToMove ? 5 : 2) : -1
        return PositionValidator.sanitized(Position(board: e.board, whiteToMove: e.whiteToMove, castling: castling, ep: ep))
    }

    private func validated(_ e: EditorState) -> EditorState { var x = e; x.errors = PositionValidator.validate(toPosition(e)); return x }

    private func editor(_ f: (inout EditorState) -> Void) {
        guard var e = state.editor else { return }
        f(&e)
        update { $0.editor = self.validated(e) }
    }

    public func editorSelectTool(_ tool: Int) { editor { $0.tool = $0.tool == tool ? -1 : tool; $0.moveFrom = -1 } }
    public func editorTap(_ sq: Int) { editor { e in
        if e.tool >= 0 {
            e.board[sq] = e.board[sq] == e.tool ? EMPTY : e.tool
            e.suspect.remove(sq); e.moveFrom = -1
        } else if e.moveFrom < 0 {
            if e.board[sq] != EMPTY { e.moveFrom = sq }
        } else if sq == e.moveFrom {
            e.moveFrom = -1
        } else {
            e.board[sq] = e.board[e.moveFrom]; e.board[e.moveFrom] = EMPTY
            e.suspect.remove(sq); e.suspect.remove(e.moveFrom); e.moveFrom = -1
        }
    } }
    public func editorSetTurn(_ white: Bool) { editor { $0.whiteToMove = white; $0.epFile = -1 } }
    public func editorToggleCastle(_ bit: Int) { editor { $0.castling ^= bit } }
    public func editorSetEp(_ file: Int) { editor { $0.epFile = $0.epFile == file ? -1 : file } }
    public func editorClear() { editor { $0.board = [Int](repeating: EMPTY, count: 64); $0.castling = 0; $0.epFile = -1; $0.suspect = [] } }
    public func editorStartPosition() { editor { let p = Position.start; $0.board = p.board; $0.whiteToMove = true; $0.castling = p.castling; $0.epFile = -1; $0.suspect = [] } }
    public func editorFlip() { editor { $0.flipped.toggle() } }
    public func editorCancel() { update { $0.editor = nil }; refreshAnalysis() }

    /// Commits the edited position if valid. Returns true on success.
    @discardableResult
    public func editorApply() -> Bool {
        guard let e = state.editor else { return false }
        let errors = PositionValidator.validate(toPosition(e))
        if !errors.isEmpty { update { var x = e; x.errors = errors; $0.editor = x }; return false }
        let pos = toPosition(e)
        if e.fromPhoto { onPhotoBoardConfirmed?(pos) }
        update { $0.game = Game.from(pos); $0.editor = nil; $0.vsEngine = nil; $0.learn = nil; $0.train = nil; $0.flipped = e.flipped; $0.selected = nil; $0.targets = [] }
        refreshAnalysis()
        return true
    }

    /// The editor's current position (for sampling / tests).
    public func editorPosition() -> Position? { state.editor.map { toPosition($0) } }

    public func openScan() { if state.online != nil { return }; engine?.stop(); update { $0.scan = ScanUi(); $0.selected = nil; $0.targets = [] } }
    public func closeScan() { update { $0.scan = nil }; refreshAnalysis() }
    public func setScan(_ scan: ScanUi?) { update { $0.scan = scan } }
}
