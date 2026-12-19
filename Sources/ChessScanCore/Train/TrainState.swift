import Foundation

public struct PuzzleRun {
    public var puzzle: Puzzle
    public var themeKey: String
    /// Solver, reply, solver, ...; `index` points at the solver move to find.
    public var line: [Move]
    public var index = 0
    public var mistakes = 0
    public var hints = 0
    public var hint: Move? = nil
    public var feedback: String? = nil
    public var solved = false
    public var revealed = false
    public var sessionSolved = 0
    public var sessionTried = 0
    /// Every puzzle of the theme was solved before, so this one is a repeat.
    public var repeatRun = false
    public var over: Bool { solved || revealed }
    public init(puzzle: Puzzle, themeKey: String, line: [Move], sessionSolved: Int = 0, sessionTried: Int = 0, repeatRun: Bool = false) {
        self.puzzle = puzzle; self.themeKey = themeKey; self.line = line
        self.sessionSolved = sessionSolved; self.sessionTried = sessionTried; self.repeatRun = repeatRun
    }
}

public struct DrillOutcome { public let success: Bool; public let text: String }

/// A drill is an ordinary game against the engine (UiState.vsEngine) plus a goal that is checked after every move.
public struct DrillRun {
    public var drill: Drill
    /// Plies already on the board when the drill began (sparring starts from an opening line).
    public var startPly: Int
    public var hint: Move? = nil
    public var hints = 0
    public var outcome: DrillOutcome? = nil
    public init(drill: Drill, startPly: Int) { self.drill = drill; self.startPly = startPly }
}

public enum QuizPhase { case reviewing, analysing, asking, answered, finished }

/// `played` / `lossCp` are only set when the position comes from a game review.
public struct QuizItem {
    public let fen: String, label: String, played: String?, lossCp: Int?
    public init(fen: String, label: String, played: String? = nil, lossCp: Int? = nil) { self.fen = fen; self.label = label; self.played = played; self.lossCp = lossCp }
}

/// "Find the best move" questions: the engine's top lines decide which answers count.
public struct QuizRun {
    public var title: String
    public var items: [QuizItem]
    public var index = 0
    public var phase: QuizPhase
    public var accepted: [Move] = []
    public var best: Move? = nil
    public var bestSan = ""
    public var bestEval = ""
    public var wrongTries = 0
    public var feedback: String? = nil
    public var revealed = false
    public var correct = 0
    public var reviewDone = 0
    public var reviewTotal = 0
    public init(title: String, items: [QuizItem], phase: QuizPhase) { self.title = title; self.items = items; self.phase = phase }
}

public enum CardKind { case name, idea
    public var label: String { self == .name ? "Name the opening" : "Opening ideas" } }

public struct CardQuestion {
    public let opening: Opening, prompt: String, choices: [String], correct: Int
    public init(opening: Opening, prompt: String, choices: [String], correct: Int) { self.opening = opening; self.prompt = prompt; self.choices = choices; self.correct = correct }
}

/// Multiple-choice opening questions; the board shows the position after the opening's moves.
public struct CardRun {
    public var kind: CardKind
    public var questions: [CardQuestion]
    public var index = 0
    public var score = 0
    public var chosen: Int? = nil
    public var finished: Bool { index >= questions.count }
    public init(kind: CardKind, questions: [CardQuestion]) { self.kind = kind; self.questions = questions }
}

/// What the Train feature is doing right now; at most one at a time (see UiState.train).
public enum TrainRun {
    case puzzle(PuzzleRun)
    case drill(DrillRun)
    case quiz(QuizRun)
    case card(CardRun)
}

public struct ThemeRow { public let key: String, label: String, blurb: String; public let solved: Int, total: Int }
public struct DrillRow { public let drill: Drill; public let done: Bool }
public struct DueOpening { public let opening: Opening; public let userWhite: Bool
    public init(opening: Opening, userWhite: Bool) { self.opening = opening; self.userWhite = userWhite } }
