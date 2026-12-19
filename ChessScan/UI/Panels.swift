import SwiftUI
import ChessScanCore

private func sideName(_ white: Bool) -> String { white ? "White" : "Black" }

struct LearnPanel: View {
    let l: LearnState
    let c: AppController
    let onPickAnother: () -> Void

    var body: some View {
        Panel {
            Text(l.opening.name + (l.opening.eco.isEmpty ? "" : " (\(l.opening.eco))")).font(.headline)
            SmallText("You play \(sideName(l.userWhite)) · \(l.mode.label)", secondary: false)
            if l.mode == .study || l.finished, let idea = OpeningIdeas.of(l.opening.name) { SmallText("Idea: \(idea)", secondary: false) }
            if l.mode != .study {
                ProgressView(value: Double(l.userMovesDone), total: Double(max(l.userMovesTotal, 1)))
                SmallText("Your moves: \(l.userMovesDone) of \(l.userMovesTotal)   ·   wrong tries: \(l.mistakes)", secondary: false)
            } else {
                ProgressView(value: Double(l.index), total: Double(max(l.line.count, 1)))
                SmallText("Move \(l.index) of \(l.line.count)", secondary: false)
            }
            let status = l.feedback ?? (l.userTurn ? "Your move — play the book move." : (l.mode == .study ? "Press Next to see the line." : ""))
            if !status.isEmpty { Text(status).font(.subheadline.weight(.semibold)) }
            HStack {
                if l.finished {
                    if l.mode == .study { ActionButton("Practise it") { c.learnRestart(.practice) } }
                    else { ActionButton("Again") { c.learnRestart() } }
                    ActionButton("Play on", prominent: false) { c.learnPlayOn() }
                    if l.mode == .study { ActionButton("Back", prominent: false) { c.learnBack() } }
                } else {
                    switch l.mode {
                    case .study:
                        ActionButton("Back", prominent: false) { c.learnBack() }.disabled(l.index == 0)
                        ActionButton("Next") { c.learnNext() }
                    case .practice:
                        ActionButton("Hint", prominent: false) { c.learnHint() }.disabled(!(l.userTurn && l.hint == nil))
                        ActionButton("Restart", prominent: false) { c.learnRestart() }
                    case .test:
                        ActionButton("Restart", prominent: false) { c.learnRestart() }
                    }
                }
            }
            HStack {
                Button("Other opening", action: onPickAnother)
                Button("Exit to analysis") { c.exitLearning() }
            }.font(.subheadline)
        }
    }
}

func formatClock(_ ms: Int) -> String {
    let total = (ms + 999) / 1000
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

/// Name and clock of one player, shown above (the opponent) and below (you) the board.
struct PlayerBar: View {
    @Environment(\.chessTheme) private var theme
    let o: OnlineUi
    let state: UiState
    let c: AppController
    let top: Bool

    var body: some View {
        // The side drawn at the top is the one that is not at the bottom: you are at the bottom unless the board is flipped.
        let white = top ? !o.youWhite : o.youWhite
        let label = (white ? "White" : "Black") + (top ? "" : " (you)")
        let toMove = state.position.whiteToMove == white && o.active
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let ms = o.remainingMs(white: white, whiteToMove: state.position.whiteToMove, nowMs: c.nowMs())
            HStack {
                Text(label + ((top && !o.opponentConnected && o.active) ? " — disconnected" : "")).font(.subheadline.weight(.semibold))
                Spacer()
                if let ms = ms {
                    Text(formatClock(ms)).font(.system(size: 22, weight: .bold)).monospacedDigit()
                        .foregroundColor((ms < 20_000 && toMove) ? Color(argb: 0xFFD32F2F) : theme.onSurface)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(toMove ? theme.primaryContainer : theme.surfaceVariant).clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}

struct OnlinePanel: View {
    let o: OnlineUi
    let state: UiState
    let c: AppController
    @State private var confirmResign = false
    @State private var sharing: String?

    var body: some View {
        Panel {
            switch o.phase {
            case .connecting:
                Text("Connecting…").font(.headline)
                Button("Cancel") { c.onlineLeave() }.font(.subheadline)
            case .searching:
                HStack(spacing: 10) { ProgressView(); Text("Looking for an opponent…").font(.headline) }
                SmallText("Matching with someone who chose the same clock (\(ClockChoice.allCases.first { $0.key == o.clockKey }?.label ?? o.clockKey)). This waits up to two minutes.", secondary: false)
                Button("Cancel") { c.onlineLeave() }.font(.subheadline)
            case .waiting:
                Text("Waiting for your opponent").font(.headline)
                SmallText("Share this code. They open Chess Scan, tap Online and enter it.", secondary: false)
                Text(o.code ?? "").font(.system(size: 36, weight: .bold)).kerning(6).frame(maxWidth: .infinity)
                SmallText("You play \(sideName(o.youWhite)).", secondary: false)
                HStack {
                    if let code = o.code {
                        ShareLink(item: "Play chess with me in Chess Scan! Game code: \(code)" + (o.link.map { "\n\($0)" } ?? "")) {
                            Text("Share invite").font(.subheadline.weight(.semibold))
                        }.buttonStyle(.borderedProminent)
                    }
                    Button("Cancel game") { c.onlineLeave() }.font(.subheadline)
                }
            case .playing:
                let myTurn = state.position.whiteToMove == o.youWhite
                Text(!o.connected ? "Reconnecting…" : (myTurn ? "Your move" : "Opponent's move")).font(.headline)
                SmallText("You play \(sideName(o.youWhite)) · game \(o.code ?? ""). Engine help is off unless your opponent gifts you a hint.", secondary: false)
                if o.drawOfferedByYou == false {
                    Text("Your opponent offers a draw.").font(.subheadline.weight(.semibold))
                    HStack { ActionButton("Accept") { c.onlineAcceptDraw() }; ActionButton("Decline", prominent: false) { c.onlineDeclineDraw() } }
                } else if o.drawOfferedByYou == true {
                    Text("Draw offered — waiting for an answer.").font(.subheadline)
                }
                if o.hintsOpponentHas > 0 { SmallText("Your opponent holds \(o.hintsOpponentHas) hint\(o.hintsOpponentHas == 1 ? "" : "s") from you.", secondary: false) }
                if o.hintsHave > 0 { Text("Your opponent gave you \(o.hintsHave) hint\(o.hintsHave == 1 ? "" : "s"). Use one on your own turn.").font(.subheadline.weight(.semibold)) }
                HStack {
                    if o.hintsHave > 0 { ActionButton(o.hintBusy ? "Thinking…" : "Use hint (\(o.hintsHave))") { c.onlineUseHint() }.disabled(!myTurn || o.hintBusy) }
                    ActionButton("Gift a hint (\(o.giftsLeft) left)", prominent: false) { c.onlineGiftHint() }.disabled(o.giftsLeft <= 0)
                }
                HStack {
                    ActionButton("Resign", prominent: false) { confirmResign = true }
                    ActionButton("Offer draw", prominent: false) { c.onlineOfferDraw() }.disabled(o.drawOfferedByYou != nil)
                }
            case .finished:
                Text(state.result ?? "Game over").font(.headline)
                ActionButton("Close and analyse the game") { c.onlineLeave() }
            }
        }
        .alert("Resign this game?", isPresented: $confirmResign) {
            Button("Resign", role: .destructive) { c.onlineResign() }
            Button("Keep playing", role: .cancel) {}
        }
    }
}

// MARK: training panel

struct TrainPanel: View {
    @Environment(\.chessTheme) private var theme
    let run: TrainRun
    let state: UiState
    let c: AppController
    let onPickAnother: () -> Void

    var body: some View {
        Panel {
            switch run {
            case .puzzle(let r): PuzzleBody(r: r, state: state, c: c)
            case .drill(let r): DrillBody(r: r, state: state, c: c)
            case .quiz(let r): QuizBody(r: r, state: state, c: c)
            case .card(let r): CardBody(r: r, c: c)
            }
            HStack {
                Button("Other training", action: onPickAnother)
                Button("Back to my board") { c.trainer.exit() }
            }.font(.subheadline)
        }
    }
}

private struct Heading: View {
    let title: String, sub: String
    var body: some View { Text(title).font(.headline); if !sub.isEmpty { SmallText(sub, secondary: false) } }
}

private struct Status: View {
    let text: String?
    var body: some View { if let t = text, !t.isEmpty { Text(t).font(.subheadline.weight(.semibold)) } }
}

private struct PuzzleBody: View {
    let r: PuzzleRun, state: UiState, c: AppController
    var body: some View {
        var sub = r.puzzle.title.isEmpty ? "Rating \(r.puzzle.rating)" : "Opening trap"
        sub += "  ·  solved this session: \(r.sessionSolved) of \(r.sessionTried)"
        if r.repeatRun { sub += "  ·  all done before — repeating" }
        let themeKey = r.themeKey == PuzzleThemes.mixed ? (r.puzzle.themes.sorted().first ?? r.themeKey) : r.themeKey
        let title = r.puzzle.title.isEmpty ? PuzzleThemes.label(themeKey) : r.puzzle.title
        return VStack(alignment: .leading, spacing: 6) {
            Heading(title: title, sub: sub)
            Status(text: r.feedback ?? "\(sideName(state.position.whiteToMove)) to move — find the best move.")
            HStack {
                if r.over { ActionButton("Next puzzle") { c.trainer.nextPuzzle() } }
                else {
                    ActionButton("Hint", prominent: false) { c.trainer.puzzleHint() }.disabled(r.hint != nil)
                    ActionButton("Show solution", prominent: false) { c.trainer.puzzleReveal() }
                }
            }
        }
    }
}

private struct DrillBody: View {
    let r: DrillRun, state: UiState, c: AppController
    var body: some View {
        let d = r.drill
        return VStack(alignment: .leading, spacing: 6) {
            Heading(title: d.title, sub: "You play \(sideName(d.userWhite))  ·  \(d.goalText)")
            SmallText(d.note, secondary: false)
            if let o = r.outcome {
                Status(text: o.text)
                ActionButton(o.success ? "Again" : "Try again") { c.trainer.restartDrill() }
            } else {
                let plies = state.game.moves.count - r.startPly
                if d.moveLimit > 0 { SmallText("Move \(plies / 2 + 1) of \(d.moveLimit)", secondary: false) }
                Status(text: state.engineToMove ? "Stockfish is thinking…" : "Your move.")
                HStack {
                    ActionButton("Hint", prominent: false) { c.trainer.drillHint() }.disabled(state.engineToMove || r.hint != nil)
                    ActionButton("Restart", prominent: false) { c.trainer.restartDrill() }
                }
            }
        }
    }
}

private struct QuizBody: View {
    let r: QuizRun, state: UiState, c: AppController
    var body: some View {
        let engineDown = state.engineStatus == .failed || state.engineStatus == .missing
        return VStack(alignment: .leading, spacing: 6) {
            Heading(title: r.title, sub: r.items.count > 1 ? "Question \(r.index + 1) of \(r.items.count)" : "")
            switch r.phase {
            case .reviewing:
                ProgressView(value: Double(r.reviewDone), total: Double(max(r.reviewTotal, 1)))
                Text(engineDown ? "The engine is not running." : "Looking through your game (\(r.reviewDone) of \(r.reviewTotal) positions)…").font(.subheadline)
            case .analysing:
                HStack(spacing: 10) {
                    if !engineDown { ProgressView() }
                    Text(engineDown ? "The engine is not running." : "Getting the question ready…").font(.subheadline)
                }
                if r.index < r.items.count { SmallText(r.items[r.index].label, secondary: false) }
            case .asking:
                if r.index < r.items.count { SmallText(r.items[r.index].label, secondary: false) }
                Status(text: r.feedback ?? "Your move.")
                ActionButton("Show answer", prominent: false) { c.trainer.quizReveal() }
            case .answered:
                Status(text: r.feedback)
                ActionButton(r.index + 1 < r.items.count ? "Next question" : "Finish") { c.trainer.quizNext() }
            case .finished:
                Status(text: r.feedback)
            }
        }
    }
}

private struct CardBody: View {
    @Environment(\.chessTheme) private var theme
    let r: CardRun, c: AppController
    var body: some View {
        if r.finished {
            return AnyView(VStack(alignment: .leading, spacing: 6) {
                Heading(title: r.kind.label, sub: "")
                Status(text: "You got \(r.score) of \(r.questions.count).")
                ActionButton("Again") { c.trainer.startCards(r.kind) }
            })
        }
        let q = r.questions[r.index]
        return AnyView(VStack(alignment: .leading, spacing: 6) {
            Heading(title: r.kind.label, sub: "Question \(r.index + 1) of \(r.questions.count)  ·  score \(r.score)")
            Text(q.prompt).font(.subheadline.weight(.semibold))
            ForEach(Array(q.choices.enumerated()), id: \.offset) { i, text in
                let fill: Color = r.chosen == nil ? theme.background : (i == q.correct ? theme.primaryContainer : (i == r.chosen ? theme.errorContainer : theme.background))
                Button { c.trainer.cardAnswer(i) } label: {
                    Text(text).font(.subheadline).multilineTextAlignment(.leading).padding(.horizontal, 12).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading).background(fill).clipShape(RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).disabled(r.chosen != nil)
            }
            if let chosen = r.chosen {
                Status(text: chosen == q.correct ? "Correct!" : "Not quite — the answer is highlighted.")
                ActionButton(r.index + 1 < r.questions.count ? "Next" : "Finish") { c.trainer.cardNext() }
            }
        })
    }
}
