import XCTest
@testable import ChessScanCore

final class TrainerTests: XCTestCase {
    var t: FakeTransport!
    var c: AppController!
    var store: MemoryProgress!
    var now = 1_000_000
    var ui: UiState { c.state }
    func tap(_ a: String, _ b: String) { c.onSquareTap(sq(a)); c.onSquareTap(sq(b)) }

    // Two tiny puzzles in the Lichess layout: the first move is the opponent's.
    let mate1 = Puzzle(id: "m1", fen: "6k1/5ppp/8/8/8/8/5PPP/R5K1 b - - 0 1", moves: ["g8h8", "a1a8"], rating: 600, themes: ["mateIn1"])
    let fork = Puzzle(id: "f1", fen: "r3k3/7p/8/3N4/8/8/8/4K3 b - - 0 1", moves: ["h7h6", "d5c7", "e8d7", "c7a8"], rating: 900, themes: ["fork"])

    override func setUp() {
        t = FakeTransport(); store = MemoryProgress(); now = 1_000_000
        c = AppController(engineFactory: { UciEngine(transport: self.t, minEmitIntervalMs: 0) }, post: { $0() }, background: { $0() }, clock: { self.now },
                          puzzleSource: { [self.fork, self.mate1] }, progressStore: store, random: SeededRandom(seed: 1))
        c.start()
        t.emit("id name Stockfish 19"); t.emit("option name UCI_Elo type spin default 1320 min 1320 max 3190")
        t.emit("uciok"); t.emit("readyok"); t.emit("bestmove e2e4")
    }

    func lastFen() -> String { String(t.sentLines().last { $0.hasPrefix("position fen") }!.dropFirst("position fen ".count)) }
    /// Plays the part of the engine for the search that is running now.
    func answer(_ lines: String...) { lines.forEach { t.emit($0) }; t.emit("bestmove e2e4") }

    // MARK: puzzles

    func testPuzzlesStartEasiestFirstAndShowTheOpponentsMove() {
        c.trainer.startPuzzles(PuzzleThemes.mixed)
        XCTAssertEqual(ui.puzzle?.puzzle.id, "m1")
        XCTAssertEqual(ui.game.lastMove?.to, sq("h8"))
        XCTAssertFalse(ui.flipped); XCTAssertNil(ui.analysis)
    }

    func testSolvingMateInOneMarksItSolvedAndSavesIt() {
        c.trainer.startPuzzles("mateIn1")
        tap("a1", "a8")
        let run = ui.puzzle!
        XCTAssertTrue(run.solved); XCTAssertEqual(run.sessionSolved, 1); XCTAssertTrue(run.feedback!.contains("solved"))
        XCTAssertTrue(store.load().puzzles.contains("m1"))
        c.onSquareTap(sq("g1")); XCTAssertNil(ui.selected)
    }

    func testWrongMoveIsNotPlayed() {
        c.trainer.startPuzzles("mateIn1")
        tap("a1", "a7")
        XCTAssertEqual(ui.puzzle!.mistakes, 1); XCTAssertFalse(ui.puzzle!.solved)
        XCTAssertEqual(ui.position.board[sq("a1")], makePiece(ROOK, true))
        XCTAssertFalse(store.load().puzzles.contains("m1"))
    }

    func testAnyMovingThatMatesIsAccepted() {
        let two = Puzzle(id: "two", fen: "6k1/5ppp/8/8/8/8/5PPP/R2Q2K1 b - - 0 1", moves: ["g8h8", "a1a8"], rating: 700, themes: ["mateIn1"])
        let c2 = AppController(engineFactory: { nil }, post: { $0() }, puzzleSource: { [two] })
        c2.trainer.startPuzzles("mateIn1")
        c2.onSquareTap(sq("d1")); c2.onSquareTap(sq("d8"))
        XCTAssertTrue(c2.state.puzzle!.solved)
    }

    func testMultiMovePuzzleAutoPlaysTheReplies() {
        c.trainer.startPuzzles("fork")
        XCTAssertEqual(ui.puzzle!.line.count, 3)
        tap("d5", "c7")
        XCTAssertFalse(ui.puzzle!.solved); XCTAssertEqual(ui.puzzle!.index, 2)
        XCTAssertEqual(ui.game.moves.count, 3); XCTAssertEqual(ui.game.moves.last!.san, "Kd7")
        tap("c7", "a8")
        XCTAssertTrue(ui.puzzle!.solved); XCTAssertTrue(store.load().puzzles.contains("f1"))
    }

    func testHintAndReveal() {
        c.trainer.startPuzzles("mateIn1")
        c.trainer.puzzleHint()
        XCTAssertEqual(ui.puzzle!.hint, Move(sq("a1"), sq("a8"))); XCTAssertEqual(ui.puzzle!.hints, 1)
        c.trainer.puzzleReveal()
        XCTAssertTrue(ui.puzzle!.revealed && ui.puzzle!.over); XCTAssertTrue(ui.puzzle!.feedback!.contains("Ra8#"))
        XCTAssertFalse(store.load().puzzles.contains("m1"))
    }

    func testNextPuzzleSkipsSolvedAndKeepsTheTally() {
        c.trainer.startPuzzles(PuzzleThemes.mixed)
        tap("a1", "a8")
        c.trainer.nextPuzzle()
        XCTAssertEqual(ui.puzzle!.puzzle.id, "f1"); XCTAssertEqual(ui.puzzle!.sessionSolved, 1); XCTAssertEqual(ui.puzzle!.sessionTried, 2)
        let row = c.trainer.themeRows().first { $0.key == "mateIn1" }!
        XCTAssertEqual(row.solved, 1); XCTAssertEqual(row.total, 1)
    }

    func testRepeatsWhenEverythingIsSolved() {
        store.save(TrainProgress(puzzles: ["m1"]))
        let c2 = AppController(engineFactory: { nil }, post: { $0() }, puzzleSource: { [self.mate1] }, progressStore: store)
        c2.trainer.startPuzzles("mateIn1")
        XCTAssertTrue(c2.state.puzzle!.repeatRun)
    }

    func testTrapsAreOfferedAsPuzzles() {
        c.trainer.startPuzzles(PuzzleThemes.trap)
        XCTAssertFalse(ui.puzzle!.puzzle.title.isEmpty)
        XCTAssertEqual(c.trainer.themeRows().first { $0.key == PuzzleThemes.trap }!.total, Traps.all.count)
    }

    func testExitReturnsToTheBoardYouHad() {
        tap("e2", "e4")
        c.trainer.startPuzzles("mateIn1")
        c.trainer.exit()
        XCTAssertNil(ui.train); XCTAssertEqual(ui.game.moves.map { $0.san }, ["e4"])
    }

    // MARK: drills

    func drill(_ fen: String, _ goal: DrillGoal, _ white: Bool, limit: Int = 0) -> Drill {
        Drill("t-\(goal)", "Endgames", "test", goal, white, limit, "note", fen: fen)
    }

    func testDrillPlaysAtFullStrengthWithoutLiveHints() {
        c.trainer.startDrill(Drills.byId("krk")!)
        XCTAssertEqual(ui.vsEngine, VsEngine(userWhite: true, elo: 3190)); XCTAssertNotNil(ui.drill)
        tap("e1", "d1")
        XCTAssertTrue(t.sentLines().contains("setoption name UCI_LimitStrength value false"))
        XCTAssertTrue(t.sentLines().allSatisfy { !$0.hasPrefix("setoption name UCI_Elo") })
        XCTAssertTrue(t.sentLines().last!.hasPrefix("go movetime")); XCTAssertNil(ui.analysis)
    }

    func testMatingTheEngineCompletesAWinDrill() {
        c.trainer.startDrill(drill("7k/8/5K2/6Q1/8/8/8/8 w - - 0 1", .win, true))
        tap("g5", "g7")
        XCTAssertTrue(ui.drill!.outcome!.success); XCTAssertTrue(store.load().drills.contains("t-win"))
        c.onSquareTap(sq("f6")); XCTAssertNil(ui.selected)
    }

    func testBeingMatedFails() {
        c.trainer.startDrill(drill("7k/8/5K2/6Q1/8/8/8/8 w - - 0 1", .hold, false))
        XCTAssertNil(ui.drill!.outcome)
        t.emit("bestmove g5g7")
        XCTAssertFalse(ui.drill!.outcome!.success); XCTAssertTrue(ui.drill!.outcome!.text.contains("checkmated")); XCTAssertTrue(store.load().drills.isEmpty)
    }

    func testDrawIsAWinForHoldAndAFailureForWin() {
        let stalemate = "7k/5Q2/5K2/8/8/8/8/8 b - - 0 1"
        c.trainer.startDrill(drill(stalemate, .hold, false)); XCTAssertTrue(ui.drill!.outcome!.success)
        c.trainer.startDrill(drill(stalemate, .win, false)); XCTAssertFalse(ui.drill!.outcome!.success)
    }

    func testMoveLimit() {
        let fen = "4k3/8/8/8/8/8/8/R3K3 w - - 0 1"
        c.trainer.startDrill(drill(fen, .hold, true, limit: 1))
        tap("a1", "a2"); t.emit("bestmove e8d8")
        XCTAssertTrue(ui.drill!.outcome!.success)
        c.trainer.restartDrill(); XCTAssertNil(ui.drill!.outcome)
        c.trainer.startDrill(drill(fen, .win, true, limit: 1))
        tap("a1", "a2"); t.emit("bestmove e8d8")
        XCTAssertFalse(ui.drill!.outcome!.success); XCTAssertTrue(ui.drill!.outcome!.text.contains("Out of moves"))
    }

    func testDrillHint() {
        c.trainer.startDrill(drill("4k3/8/8/8/8/8/8/R3K3 w - - 0 1", .win, true))
        c.trainer.drillHint()
        t.emit("info depth 12 multipv 1 score cp 900 pv a1a7"); t.emit("bestmove a1a7")
        XCTAssertEqual(ui.drill!.hint, Move(sq("a1"), sq("a7"))); XCTAssertEqual(ui.drill!.hints, 1)
        tap("e1", "e2")
        XCTAssertNil(ui.drill!.hint)
    }

    func testSparringUsesSettingsStrength() {
        var s = ui.settings; s.opponentElo = 1500; c.updateSettings(s)
        c.trainer.startDrill(Drills.byId("sp-london")!)
        XCTAssertEqual(ui.vsEngine!.elo, 1500); XCTAssertTrue(ui.game.moves.count > 6); XCTAssertFalse(ui.engineToMove)
    }

    // MARK: quiz / review

    func startQuizAnswered() {
        c.trainer.startQuiz()
        XCTAssertEqual(ui.quiz!.phase, .analysing)
        XCTAssertTrue(t.sentLines().contains("setoption name MultiPV value 4"))
        answer("info depth 14 multipv 1 score cp 30 pv e2e4 e7e5", "info depth 14 multipv 2 score cp 25 pv d2d4 d7d5",
               "info depth 14 multipv 3 score cp 22 pv g1f3 d7d5", "info depth 14 multipv 4 score cp -40 pv a2a3 e7e5")
    }

    func testQuizAcceptsTopMovesAndRejectsOthers() {
        startQuizAnswered()
        XCTAssertEqual(ui.quiz!.phase, .asking); XCTAssertEqual(ui.quiz!.accepted.count, 3); XCTAssertEqual(ui.quiz!.bestSan, "e4")
        tap("a2", "a3")
        XCTAssertEqual(ui.quiz!.wrongTries, 1); XCTAssertEqual(ui.quiz!.phase, .asking)
        tap("d2", "d4")
        XCTAssertEqual(ui.quiz!.phase, .answered); XCTAssertEqual(ui.quiz!.correct, 1); XCTAssertTrue(ui.quiz!.feedback!.contains("correct"))
    }

    func testQuizRevealsAfterTwoWrongTries() {
        startQuizAnswered()
        tap("a2", "a3"); tap("h2", "h3")
        XCTAssertEqual(ui.quiz!.phase, .answered); XCTAssertTrue(ui.quiz!.revealed); XCTAssertTrue(ui.quiz!.feedback!.contains("e4")); XCTAssertEqual(ui.quiz!.correct, 0)
        c.trainer.quizNext()
        XCTAssertEqual(ui.quiz!.phase, .finished)
    }

    func testQuizLockedUntilEngineAnswers() {
        c.trainer.startQuiz()
        tap("e2", "e4")
        XCTAssertEqual(ui.game.moves.count, 0); XCTAssertEqual(ui.quiz!.phase, .analysing)
    }

    func testQuizWithoutEngine() {
        let c2 = AppController(engineFactory: { nil }, post: { $0() })
        c2.trainer.startQuiz()
        XCTAssertEqual(c2.state.quiz!.phase, .finished); XCTAssertTrue(c2.state.quiz!.feedback!.contains("not available"))
    }

    func testReviewFindsTheBigMistake() {
        for m in ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4"] { c.playMove(ui.position.parseUci(m)!); t.emit("bestmove e2e4") }
        let positions = ui.game.positions
        XCTAssertEqual(positions.count, 8)
        let white = [20, 20, 20, 20, 20, 20, 450, 450]    // Black's 3...a6 drops 4.3 pawns
        c.trainer.startReview()
        var guardN = 0
        while ui.quiz!.phase == .reviewing && guardN < 20 {
            guardN += 1
            let fen = lastFen()
            let i = positions.firstIndex { $0.toFen() == fen }
            XCTAssertNotNil(i); if i == nil { return }
            let stm = positions[i!].whiteToMove ? white[i!] : -white[i!]
            answer("info depth 8 multipv 1 score cp \(stm) pv e2e4")
        }
        let q = ui.quiz!
        XCTAssertEqual(q.phase, .analysing); XCTAssertEqual(q.items.count, 1); XCTAssertEqual(q.items[0].played, "a6")
        XCTAssertTrue(q.items[0].label.contains("3...")); XCTAssertEqual(q.items[0].lossCp, 430)
        XCTAssertFalse(ui.position.whiteToMove); XCTAssertTrue(ui.flipped)
        c.trainer.exit()
        XCTAssertEqual(ui.game.moves.count, 7); XCTAssertNil(ui.train)
    }

    func testReviewWithoutMistakesAndNeedsAGame() {
        c.trainer.startReview(); XCTAssertNil(ui.train); XCTAssertNotNil(ui.message)
        for m in ["e2e4", "e7e5", "g1f3", "b8c6"] { c.playMove(ui.position.parseUci(m)!); t.emit("bestmove e2e4") }
        c.trainer.startReview()
        var g = 0
        while ui.quiz!.phase == .reviewing && g < 20 { g += 1; answer("info depth 8 multipv 1 score cp 10 pv e2e4") }
        XCTAssertEqual(ui.quiz!.phase, .finished); XCTAssertTrue(ui.quiz!.feedback!.contains("No big mistakes"))
    }

    func testReviewOfEngineGameOnlyCountsUsersMoves() {
        c.newGame(userWhite: true, opening: Openings.none, playEngine: true, elo: 1500)
        func userMove(_ u: String, _ reply: String) {
            c.playMove(ui.position.parseUci(u)!)
            var g = 0
            while ui.engineToMove && g < 3 { g += 1; t.emit("bestmove \(reply)") }
        }
        userMove("e2e4", "e7e5"); userMove("g1f3", "b8c6")
        XCTAssertEqual(ui.game.moves.count, 4)
        let positions = ui.game.positions
        let white = [0, 0, 600, 600, 600]     // Black's 1...e5 "loses" six pawns; White's moves are fine
        c.trainer.startReview()
        var g = 0
        while ui.quiz!.phase == .reviewing && g < 20 {
            g += 1
            let i = positions.firstIndex { $0.toFen() == lastFen() }!
            let stm = positions[i].whiteToMove ? white[i] : -white[i]
            answer("info depth 8 multipv 1 score cp \(stm) pv e2e4")
        }
        XCTAssertEqual(ui.quiz!.phase, .finished)
        c.trainer.exit()
        XCTAssertEqual(ui.vsEngine, VsEngine(userWhite: true, elo: 1500))
    }

    // MARK: cards, progress, learn

    func testCardsScoreAndAdvance() {
        c.trainer.startCards(.name, count: 3)
        XCTAssertEqual(ui.card!.questions.count, 3)
        for i in 0..<3 {
            let q = ui.card!.questions[i]
            XCTAssertEqual(q.choices.count, 4); XCTAssertTrue(q.choices[q.correct] == q.opening.name)
            c.trainer.cardAnswer(q.correct); c.trainer.cardNext()
        }
        XCTAssertTrue(ui.card!.finished); XCTAssertEqual(ui.card!.score, 3)
    }

    func testIdeaCardsHaveFourDistinctChoices() {
        c.trainer.startCards(.idea, count: 5)
        for q in ui.card!.questions { XCTAssertEqual(Set(q.choices).count, 4) }
    }

    func testLearningFeedsSpacedRepetition() {
        let o = Openings.all.first { $0.name == "Italian Game" }!
        c.startLearning(o, userWhite: true, mode: .study)
        while ui.learn?.finished == false { c.learnNext() }
        XCTAssertEqual(store.load().cards["Italian Game|W"], OpeningCard(box: 0, dueMs: now))
        XCTAssertEqual(c.trainer.dueOpenings().map { $0.opening.name }, ["Italian Game"])
        c.startLearning(o, userWhite: true, mode: .test)
        while ui.learn?.finished == false { let l = ui.learn!; c.playMove(l.line[l.index]) }
        XCTAssertEqual(store.load().cards["Italian Game|W"]!.box, 1)
        XCTAssertTrue(c.trainer.dueOpenings().isEmpty)
        now += 4 * Spaced.dayMs
        XCTAssertEqual(c.trainer.dueOpenings().count, 1)
    }

    func testSpacedAndProgressRoundTrip() {
        XCTAssertEqual(Spaced.after(OpeningCard(box: 2, dueMs: 0), mistakes: 0, hints: 0, now: 0).box, 3)
        XCTAssertEqual(Spaced.after(OpeningCard(box: 2, dueMs: 0), mistakes: 1, hints: 0, now: 0).box, 1)
        XCTAssertEqual(Spaced.after(OpeningCard(box: 4, dueMs: 0), mistakes: 5, hints: 0, now: 0).box, 0)
        XCTAssertEqual(Spaced.after(OpeningCard(box: 5, dueMs: 0), mistakes: 0, hints: 0, now: 0).box, 5)
        let p = TrainProgress(puzzles: ["a", "b"], drills: ["krk"], cards: ["X|W": OpeningCard(box: 3, dueMs: 99)])
        XCTAssertEqual(TrainProgress.decode(p.encode()), p)
        XCTAssertEqual(TrainProgress.decode("garbage\no\tX|W\tx\ty\n"), TrainProgress())
    }

    func testModesAreExclusive() {
        c.trainer.startPuzzles("mateIn1"); XCTAssertNotNil(ui.train)
        c.startLearning(Openings.all[0], userWhite: true, mode: .study)
        XCTAssertNil(ui.train); XCTAssertNotNil(ui.learn)
        c.trainer.startCards(.name); XCTAssertNil(ui.learn); XCTAssertNotNil(ui.train)
    }

    func testEditorMovesAPlacedPieceWithoutATool() {
        c.openEditor()
        c.editorTap(sq("e2")); XCTAssertEqual(c.state.editor!.moveFrom, sq("e2"))
        c.editorTap(sq("e4"))
        let e = c.state.editor!
        XCTAssertEqual(e.board[sq("e2")], EMPTY); XCTAssertEqual(e.board[sq("e4")], makePiece(PAWN, true)); XCTAssertEqual(e.moveFrom, -1)
        c.editorTap(sq("e5")); XCTAssertEqual(c.state.editor!.moveFrom, -1)
        c.editorTap(sq("a1")); c.editorTap(sq("a1")); XCTAssertEqual(c.state.editor!.moveFrom, -1)
    }

    func testBackAndForwardAndBothSidesCanMove() {
        for u in ["e2e4", "e7e5", "g1f3"] { c.playMove(ui.position.parseUci(u)!) }
        c.undo(); c.undo()
        XCTAssertEqual(ui.game.moves.count, 1); XCTAssertTrue(ui.canForward)
        c.redo(); XCTAssertEqual(ui.game.moves.last!.san, "e5")
        c.undo(); c.playMove(ui.position.parseUci("c7c5")!)
        XCTAssertFalse(ui.canForward)
        for _ in 0..<4 { c.undo() }
        XCTAssertEqual(ui.game.moves.count, 0)
        c.redo(); c.redo(); XCTAssertEqual(ui.game.moveText(), "1. e4 c5")
    }
}
