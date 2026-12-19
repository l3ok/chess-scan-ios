import Foundation

/// What the trainer needs from the app controller.
public protocol TrainHost: AnyObject {
    var ui: UiState { get }
    func update(_ f: (inout UiState) -> Void)
    /// Runs one engine search; `done` gets the final analysis, or nil if there is no engine. A newer search or `cancelSearch` drops it.
    func search(fen: String, whiteToMove: Bool, multiPv: Int, movetimeMs: Int, done: @escaping (Analysis?) -> Void)
    func cancelSearch()
    func refresh()
    func now() -> Int
}

/// Deterministic-when-seeded random source (SplitMix64) so tests can reproduce a run.
public struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// Puzzles, endgame/sparring drills, "find the best move" quizzes, game review and opening cards.
public final class Trainer {
    private unowned let host: TrainHost
    private let store: ProgressStore
    private let puzzleSource: () -> [Puzzle]
    private var rng: RandomNumberGenerator
    public private(set) var progress: TrainProgress

    private struct Saved { let game: Game; let flipped: Bool; let vsEngine: VsEngine? }
    private var saved: Saved?
    private var restart: (() -> Void)?
    private lazy var puzzles: [Puzzle] = puzzleSource() + Traps.puzzles()
    private var unusable = Set<String>()

    public init(host: TrainHost, store: ProgressStore = MemoryProgress(), puzzleSource: @escaping () -> [Puzzle] = { [] },
                random: RandomNumberGenerator = SystemRandomNumberGenerator()) {
        self.host = host; self.store = store; self.puzzleSource = puzzleSource; self.rng = random
        progress = store.load()
    }

    private func save(_ f: (inout TrainProgress) -> Void) { f(&progress); store.save(progress) }

    // MARK: shared plumbing

    private func begin(_ game: Game, flipped: Bool, run: TrainRun, vs: VsEngine? = nil) {
        host.cancelSearch()
        let cur = host.ui
        if cur.train == nil { saved = Saved(game: cur.game, flipped: cur.flipped, vsEngine: cur.vsEngine) }
        host.update {
            $0.game = game; $0.flipped = flipped; $0.train = run; $0.vsEngine = vs; $0.learn = nil; $0.editor = nil; $0.scan = nil
            $0.analysis = nil; $0.thinking = false; $0.problems = []; $0.result = nil
            $0.selected = nil; $0.targets = []; $0.promotion = nil; $0.message = nil
        }
    }

    /// Back to the board that was showing before training began.
    public func exit() {
        host.cancelSearch(); restart = nil
        let sv = saved; saved = nil
        host.update {
            $0.train = nil
            if let sv = sv { $0.game = sv.game; $0.flipped = sv.flipped }
            $0.vsEngine = sv?.vsEngine
            $0.selected = nil; $0.targets = []; $0.promotion = nil; $0.result = nil
        }
        host.refresh()
    }

    /// A move on the board while a puzzle or quiz is on. (Drills use the normal game flow.)
    public func onMove(_ m: Move) {
        switch host.ui.train {
        case .puzzle?: puzzleMove(m)
        case .quiz?: quizMove(m)
        default: break
        }
    }

    /// The app came back to the foreground: restart whatever analysis the pause cancelled.
    public func resume() {
        guard let q = host.ui.quiz else { return }
        if q.phase == .reviewing || q.phase == .analysing { restart?() }
    }

    private func sideName(_ white: Bool) -> String { white ? "White" : "Black" }
    private func clearSelection(_ s: inout UiState) { s.selected = nil; s.targets = []; s.promotion = nil }

    // MARK: puzzles

    public func themeRows() -> [ThemeRow] {
        PuzzleThemes.all.map { t in
            let ids = puzzles.filter { $0.themes.contains(t.key) }.map { $0.id }
            return ThemeRow(key: t.key, label: t.label, blurb: t.blurb, solved: ids.filter { progress.puzzles.contains($0) }.count, total: ids.count)
        }
    }

    private func pool(_ themeKey: String) -> [Puzzle] {
        let base = themeKey == PuzzleThemes.mixed ? puzzles.filter { !$0.themes.contains(PuzzleThemes.trap) } : puzzles.filter { $0.themes.contains(themeKey) }
        return base.filter { !unusable.contains($0.id) }.sorted { $0.rating < $1.rating }
    }

    /// Easiest unsolved puzzle first.
    public func startPuzzles(_ themeKey: String) { launchPuzzle(themeKey, 0, 0) }

    public func nextPuzzle() {
        guard let r = host.ui.puzzle else { return }
        launchPuzzle(r.themeKey, r.sessionSolved, r.sessionTried)
    }

    private func launchPuzzle(_ themeKey: String, _ solved: Int, _ tried: Int) {
        let all = pool(themeKey)
        if all.isEmpty { host.update { $0.message = "No puzzles available for this theme" }; return }
        let fresh = all.filter { !progress.puzzles.contains($0.id) }
        let repeatRun = fresh.isEmpty
        let p = repeatRun ? all[Int.random(in: 0..<all.count, using: &rng)] : fresh[0]
        guard let prep = p.prepare() else { unusable.insert(p.id); launchPuzzle(themeKey, solved, tried); return }
        let run = PuzzleRun(puzzle: p, themeKey: themeKey, line: prep.line, sessionSolved: solved, sessionTried: tried + 1, repeatRun: repeatRun)
        begin(prep.game, flipped: !prep.solverWhite, run: .puzzle(run))
    }

    private func puzzleMove(_ m: Move) {
        let s = host.ui
        guard var run = s.puzzle, !run.over else { return }
        let expected = run.line[run.index]
        let after = s.position.play(m)
        let mates = after.status() == .checkmate
        let right = (m.from == expected.from && m.to == expected.to && m.promo == expected.promo) || mates
        if !right {
            host.update {
                run.mistakes += 1; run.feedback = "That is not the move — try again."
                $0.puzzle = run; self.clearSelection(&$0)
            }
            return
        }
        var game = s.game.play(m)
        let san = game.moves.last!.san
        var idx = run.index
        var solved = mates || idx == run.line.count - 1
        if !solved {
            game = game.play(run.line[idx + 1])
            solved = idx + 1 == run.line.count - 1
            idx += 2
        }
        run.index = idx; run.hint = nil
        if solved {
            save { $0.puzzles.insert(run.puzzle.id) }
            run.solved = true; run.sessionSolved += 1
            run.feedback = "\(san) — solved!" + (run.puzzle.note.isEmpty ? "" : " \(run.puzzle.note)")
        } else { run.feedback = "\(san) — correct, keep going." }
        host.update { $0.game = game; $0.puzzle = run; self.clearSelection(&$0) }
    }

    public func puzzleHint() {
        guard var run = host.ui.puzzle, !run.over, run.hint == nil else { return }
        run.hint = run.line[run.index]; run.hints += 1; run.feedback = "The arrow shows the move to find."
        host.update { $0.puzzle = run }
    }

    public func puzzleReveal() {
        let s = host.ui
        guard var run = s.puzzle, !run.over else { return }
        let m = run.line[run.index]
        run.revealed = true; run.hint = m; run.feedback = "The solution starts with \(s.position.san(m))."
        host.update { $0.puzzle = run }
    }

    // MARK: drills

    public func drillRows(_ group: String) -> [DrillRow] { Drills.group(group).map { DrillRow(drill: $0, done: progress.drills.contains($0.id)) } }

    public func startDrill(_ d: Drill) {
        let game = d.startGame()
        let elo = d.elo ?? host.ui.settings.opponentElo
        begin(game, flipped: !d.userWhite, run: .drill(DrillRun(drill: d, startPly: game.moves.count)), vs: VsEngine(userWhite: d.userWhite, elo: elo))
        host.refresh()
    }

    public func restartDrill() {
        guard let r = host.ui.drill else { return }
        startDrill(r.drill)
    }

    /// Checks the drill's goal against the board; true when the drill is over (the engine should not move).
    @discardableResult
    public func drillFinished() -> Bool {
        let s = host.ui
        guard var run = s.drill else { return false }
        if run.outcome != nil { return true }
        let d = run.drill, g = s.game
        let plies = g.moves.count - run.startPly
        var outcome: DrillOutcome? = nil
        if g.status() == .checkmate {
            outcome = (!g.position.whiteToMove) == d.userWhite ? DrillOutcome(success: true, text: "Checkmate — well done!") : DrillOutcome(success: false, text: "You were checkmated.")
        } else if g.status() != .ongoing || g.isThreefoldRepetition() {
            outcome = d.goal == .hold ? DrillOutcome(success: true, text: "Draw — you held the position.") : DrillOutcome(success: false, text: "It is a draw, but the goal was to win.")
        } else if d.moveLimit > 0 && plies >= 2 * d.moveLimit {
            outcome = d.goal == .hold ? DrillOutcome(success: true, text: "You survived \(d.moveLimit) moves — position held.") : DrillOutcome(success: false, text: "Out of moves (\(d.moveLimit)). Try again.")
        }
        guard let o = outcome else {
            if run.hint != nil { run.hint = nil; host.update { $0.drill = run } }
            return false
        }
        if o.success { save { $0.drills.insert(d.id) } }
        run.outcome = o; run.hint = nil
        host.update { $0.drill = run }
        return true
    }

    public func drillHint() {
        let s = host.ui
        guard let run = s.drill, run.outcome == nil, !s.engineToMove, run.hint == nil else { return }
        let pos = s.position
        let fen = pos.toFen()
        host.search(fen: fen, whiteToMove: pos.whiteToMove, multiPv: 1, movetimeMs: 700) { [weak self] a in
            guard let self = self else { return }
            if let u = a?.lines.first?.moves.first, let m = pos.parseUci(u) {
                self.host.update { cur in
                    if var r = cur.drill, cur.position.toFen() == fen { r.hint = m; r.hints += 1; cur.drill = r }
                }
            }
        }
    }

    // MARK: find the best move / game review

    /// A mover's-eye score in centipawns, mates counted as +-1000.
    private func forMover(_ e: Eval, _ white: Bool) -> Int { min(max(e.sortKey * (white ? 1 : -1), -1000), 1000) }

    public func startQuiz() {
        let pos = host.ui.position
        if !PositionValidator.validate(pos).isEmpty || pos.legalMoves().isEmpty {
            host.update { $0.message = "Set up a valid position that is not finished to use this" }
            return
        }
        beginQuiz("Find the best move", [QuizItem(fen: pos.toFen(), label: "\(sideName(pos.whiteToMove)) to move — find the best move.")])
    }

    private func beginQuiz(_ title: String, _ items: [QuizItem]) {
        let pos = Position.fen(items[0].fen)
        begin(Game.from(pos), flipped: !pos.whiteToMove, run: .quiz(QuizRun(title: title, items: items, phase: .analysing)))
        restart = { [weak self] in self?.analyseQuizItem() }
        analyseQuizItem()
    }

    private func analyseQuizItem() {
        guard var run = host.ui.quiz else { return }
        let item = run.items[run.index]
        let pos = Position.fen(item.fen)
        let index = run.index
        run.phase = .analysing
        host.update { $0.quiz = run }
        host.search(fen: item.fen, whiteToMove: pos.whiteToMove, multiPv: 4, movetimeMs: 1500) { [weak self] a in
            guard let self = self else { return }
            self.host.update { s in
                guard var r = s.quiz, r.index == index, r.phase == .analysing else { return }
                guard let a = a, !a.lines.isEmpty else {
                    r.phase = .finished; r.feedback = "The engine is not available, so answers cannot be checked."
                    s.quiz = r; return
                }
                let lines = a.lines.sorted { $0.rank < $1.rank }
                let white = pos.whiteToMove
                let top = self.forMover(lines[0].eval, white)
                let accepted = lines.prefix(3).filter { self.forMover($0.eval, white) >= top - 35 }.compactMap { l in l.moves.first.flatMap { pos.parseUci($0) } }
                let best = accepted.first ?? lines[0].moves.first.flatMap { pos.parseUci($0) }
                r.phase = .asking; r.accepted = accepted; r.best = best; r.bestSan = best.map { pos.san($0) } ?? ""
                r.bestEval = lines[0].eval.text(); r.wrongTries = 0; r.revealed = false; r.feedback = nil
                s.quiz = r
            }
        }
    }

    private func quizMove(_ m: Move) {
        let s = host.ui
        guard var run = s.quiz, run.phase == .asking else { return }
        if run.accepted.contains(where: { $0.from == m.from && $0.to == m.to && $0.promo == m.promo }) {
            let game = s.game.play(m)
            let san = game.moves.last!.san
            let also = (!run.bestSan.isEmpty && san != run.bestSan) ? " The engine's first choice is \(run.bestSan)." : ""
            run.phase = .answered; run.correct += 1; run.feedback = "\(san) — correct!\(also)"
            host.update { $0.game = game; $0.quiz = run; self.clearSelection(&$0) }
        } else {
            let tries = run.wrongTries + 1
            host.update { self.clearSelection(&$0) }
            if tries >= 2 { quizReveal(tries: tries) }
            else { run.wrongTries = tries; run.feedback = "Not the engine's choice — try again."; host.update { $0.quiz = run } }
        }
    }

    public func quizReveal(tries: Int? = nil) {
        guard var run = host.ui.quiz, run.phase == .asking else { return }
        run.phase = .answered; run.revealed = true; run.wrongTries = tries ?? run.wrongTries
        run.feedback = "The engine prefers \(run.bestSan) (\(run.bestEval))."
        host.update { $0.quiz = run }
    }

    public func quizNext() {
        guard var run = host.ui.quiz, run.phase == .answered else { return }
        let next = run.index + 1
        if next >= run.items.count {
            run.phase = .finished; run.feedback = "You found \(run.correct) of \(run.items.count)."
            host.update { $0.quiz = run }
            return
        }
        let pos = Position.fen(run.items[next].fen)
        run.index = next; run.phase = .analysing; run.accepted = []; run.best = nil; run.feedback = nil; run.revealed = false; run.wrongTries = 0
        host.update { $0.game = Game.from(pos); $0.flipped = !pos.whiteToMove; $0.selected = nil; $0.targets = []; $0.quiz = run }
        analyseQuizItem()
    }

    /// Looks through the moves of the current game for the biggest mistakes and turns them into questions.
    public func startReview() {
        let s = host.ui
        let game = s.game
        if game.moves.count < 4 { host.update { $0.message = "Play or load a game of at least 4 moves first" }; return }
        let userSide = s.vsEngine?.userWhite
        let positions = game.positions
        var run = QuizRun(title: "Review your game", items: [], phase: .reviewing)
        run.reviewTotal = positions.count
        begin(game, flipped: s.flipped, run: .quiz(run), vs: nil)
        let evals = Box([Int](repeating: 0, count: positions.count))
        restart = { [weak self] in self?.reviewStep(game, positions, 0, evals, userSide) }
        restart?()
    }

    private final class Box<T> { var v: T; init(_ v: T) { self.v = v } }

    private func reviewStep(_ game: Game, _ positions: [Position], _ i: Int, _ evals: Box<[Int]>, _ userSide: Bool?) {
        if i >= positions.count { finishReview(game, positions, evals.v, userSide); return }
        let p = positions[i]
        if p.legalMoves().isEmpty {
            evals.v[i] = p.isInCheck() ? (p.whiteToMove ? -1000 : 1000) : 0
            reviewStep(game, positions, i + 1, evals, userSide)
            return
        }
        host.update { if var q = $0.quiz { q.reviewDone = i; $0.quiz = q } }
        host.search(fen: p.toFen(), whiteToMove: p.whiteToMove, multiPv: 1, movetimeMs: 250) { [weak self] a in
            guard let self = self else { return }
            guard let e = a?.lines.first?.eval else {
                self.host.update { if var q = $0.quiz { q.phase = .finished; q.feedback = "The engine is not available, so the game cannot be reviewed."; $0.quiz = q } }
                return
            }
            evals.v[i] = self.forMover(e, true)
            self.reviewStep(game, positions, i + 1, evals, userSide)
        }
    }

    private func finishReview(_ game: Game, _ positions: [Position], _ evals: [Int], _ userSide: Bool?) {
        var found: [(ply: Int, loss: Int)] = []
        for i in 0..<game.moves.count {
            let white = positions[i].whiteToMove
            let before = white ? evals[i] : -evals[i]
            let after = white ? evals[i + 1] : -evals[i + 1]
            let loss = before - after
            if loss >= 150 && before > -800 && (userSide == nil || userSide == white) { found.append((i, loss)) }
        }
        // stable: biggest loss first, earlier ply first on ties (as Kotlin's sortedByDescending)
        let picked = found.enumerated().sorted { $0.element.loss != $1.element.loss ? $0.element.loss > $1.element.loss : $0.offset < $1.offset }
            .prefix(8).map { $0.element }.sorted { $0.ply < $1.ply }
        if picked.isEmpty {
            host.update { if var q = $0.quiz {
                q.phase = .finished; q.reviewDone = positions.count
                q.feedback = "No big mistakes found: every move stayed within 1.5 pawns of the engine's best."; $0.quiz = q } }
            return
        }
        let items: [QuizItem] = picked.map { m in
            let p = positions[m.ply]
            let move = game.moves[m.ply]
            let num = "\(p.fullmove)\(p.whiteToMove ? "." : "...")"
            let pawns = String(format: "%.1f", Double(m.loss) / 100.0)
            return QuizItem(fen: p.toFen(), label: "Move \(num) \(sideName(p.whiteToMove)) to move. In the game \(move.san) was played, which gave away about \(pawns) pawns. Find a better move.",
                            played: move.san, lossCp: m.loss)
        }
        let pos = Position.fen(items[0].fen)
        host.update { $0.game = Game.from(pos); $0.flipped = !pos.whiteToMove; $0.selected = nil; $0.targets = []
            $0.quiz = QuizRun(title: "Review your game", items: items, phase: .analysing) }
        restart = { [weak self] in self?.analyseQuizItem() }
        analyseQuizItem()
    }

    // MARK: opening cards

    public func startCards(_ kind: CardKind, count: Int = 10) {
        let pool = Array(Openings.all.shuffled(using: &rng).prefix(count))
        let questions: [CardQuestion] = pool.map { o in
            let others = Openings.all.filter { $0 != o && $0.forWhite == o.forWhite }.shuffled(using: &rng)
            let correctText: String, wrong: [String], prompt: String
            if kind == .name {
                correctText = o.name; wrong = Array(NSOrderedSet(array: others.map { $0.name }).array.prefix(3).map { $0 as! String })
                prompt = "Which opening is this?  \(o.moves)"
            } else {
                let idea = OpeningIdeas.of(o.name) ?? ""
                correctText = idea
                wrong = Array(NSOrderedSet(array: others.compactMap { OpeningIdeas.of($0.name) }.filter { $0 != idea }).array.prefix(3).map { $0 as! String })
                prompt = "What is the main idea of the \(o.name)?"
            }
            let choices = (wrong + [correctText]).shuffled(using: &rng)
            return CardQuestion(opening: o, prompt: prompt, choices: choices, correct: choices.firstIndex(of: correctText)!)
        }
        showCard(CardRun(kind: kind, questions: questions), first: true)
    }

    private func showCard(_ run: CardRun, first: Bool = false) {
        let q = run.index < run.questions.count ? run.questions[run.index] : nil
        let game = q?.opening.toGame() ?? Game.new()
        let flipped = q?.opening.forWhite == false
        if first { begin(game, flipped: flipped, run: .card(run)) }
        else { host.update { $0.game = game; $0.flipped = flipped; $0.card = run } }
    }

    public func cardAnswer(_ choice: Int) {
        guard var run = host.ui.card, run.chosen == nil, !run.finished else { return }
        let ok = choice == run.questions[run.index].correct
        run.chosen = choice; run.score += ok ? 1 : 0
        host.update { $0.card = run }
    }

    public func cardNext() {
        guard var run = host.ui.card, run.chosen != nil, !run.finished else { return }
        run.index += 1; run.chosen = nil
        showCard(run)
    }

    // MARK: spaced repetition of learned openings

    public func recordLearn(_ opening: Opening, _ userWhite: Bool, _ mode: LearnMode, mistakes: Int, hints: Int) {
        let key = TrainProgress.cardKey(opening.name, userWhite)
        let old = progress.cards[key]
        let now = host.now()
        let card = mode == .study ? Spaced.studied(old, now: now) : Spaced.after(old, mistakes: mistakes, hints: hints, now: now)
        save { $0.cards[key] = card }
    }

    public func dueOpenings() -> [DueOpening] {
        let now = host.now()
        return progress.cards.filter { $0.value.dueMs <= now }.sorted { $0.value.dueMs < $1.value.dueMs }.compactMap { (k, _) in
            guard let bar = k.lastIndex(of: "|") else { return nil }
            let name = String(k[k.startIndex..<bar]); let white = k.hasSuffix("|W")
            return Openings.all.first { $0.name == name }.map { DueOpening(opening: $0, userWhite: white) }
        }
    }
}
