import SwiftUI
import ChessScanCore

func describe(_ eval: Eval) -> String {
    if let m = eval.mate { return m > 0 ? "White mates in \(m)" : "Black mates in \(-m)" }
    if abs(eval.cp) < 25 { return "Equal position" }
    let side = eval.cp > 0 ? "White" : "Black"
    let a = abs(eval.cp)
    if a < 80 { return "\(side) is slightly better" }
    if a < 200 { return "\(side) is better" }
    if a < 500 { return "\(side) is clearly better" }
    return "\(side) is winning"
}

/// The arrow to draw for a hint or a revealed answer, if any.
func trainArrowMove(_ t: TrainRun?) -> Move? {
    switch t {
    case .puzzle(let r)?: return r.hint
    case .drill(let r)?: return r.hint
    case .quiz(let r)?: return (r.phase == .answered && r.revealed) ? r.best : nil
    default: return nil
    }
}

struct MainView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.chessTheme) private var theme
    @State private var showNewGame = false
    @State private var showSettings = false
    @State private var showLearn = false
    @State private var showOnline = false
    @State private var showTrain = false
    @State private var toast: String?

    var body: some View {
        let state = model.state, c = model.controller
        let pos = state.position
        let analysis = state.analysis
        let best = analysis?.lines.first?.eval
        let free = state.learn == nil && state.online == nil && state.train == nil

        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Chess Scan").font(.title2.bold())
                        Spacer()
                        Group {
                            Button("Learn") { showLearn = true }.disabled(state.online != nil)
                            Button("Train") { showTrain = true }.disabled(state.online != nil)
                            Button("Online") { showOnline = true }.disabled(state.online != nil)
                            Button("Settings") { showSettings = true }
                        }.font(.subheadline)
                    }
                    BannerView(state: state)
                    if free { ScoreHeader(best: best, state: state); EvalBar(eval: best) }
                    if let o = state.online, o.phase != .searching { PlayerBar(o: o, state: state, c: c, top: true) }

                    BoardView(board: pos.board, flipped: state.flipped, lastMove: state.game.lastMove, selected: state.selected, targets: state.targets,
                              checkSquare: (state.problems.isEmpty && pos.isInCheck()) ? pos.kingSquare(pos.whiteToMove) : -1,
                              arrows: arrows(state), onTap: { c.onSquareTap($0) })

                    if let o = state.online, o.phase != .searching { PlayerBar(o: o, state: state, c: c, top: false) }
                    if let o = state.online { OnlinePanel(o: o, state: state, c: c) }
                    else if let t = state.train { TrainPanel(run: t, state: state, c: c) { showTrain = true } }
                    else if let l = state.learn { LearnPanel(l: l, c: c) { showLearn = true } }
                    else {
                        HStack(spacing: 8) {
                            Text("Next to move:").font(.subheadline.weight(.medium))
                            Chip(label: "White", selected: pos.whiteToMove) { c.setSideToMove(true) }
                            Chip(label: "Black", selected: !pos.whiteToMove) { c.setSideToMove(false) }
                            Spacer()
                            Button("Flip") { c.flipBoard() }.font(.subheadline)
                            Button("◀ Back") { c.undo() }.font(.subheadline).disabled(state.game.moves.isEmpty)
                            Button("▶") { c.redo() }.font(.subheadline).disabled(!state.canForward)
                        }
                    }
                    if free { BestMoves(state: state, c: c) }
                    if !state.game.moves.isEmpty { SmallText(state.game.moveText()) }
                    if state.train == nil, let vs = state.vsEngine {
                        HStack {
                            SmallText("Playing \(vs.userWhite ? "White" : "Black") against Stockfish (about \(vs.elo) Elo)", secondary: false)
                            Spacer()
                            Button("Stop playing") { c.endEngineGame() }.font(.subheadline)
                        }
                    }
                }.padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 16)
            }
            if state.online == nil {
                HStack(spacing: 8) {
                    ActionButton("Scan photo") { model.scan.clear(); c.openScan() }.frame(maxWidth: .infinity)
                    ActionButton("New game", prominent: false) { showNewGame = true }.frame(maxWidth: .infinity)
                    ActionButton("Edit board", prominent: false) { c.openEditor() }.frame(maxWidth: .infinity)
                }.padding(.horizontal, 12).padding(.vertical, 8).background(theme.surfaceVariant.opacity(0.6))
            }
        }
        .overlay(alignment: .bottom) {
            if let t = toast { Text(t).font(.subheadline).padding(12).background(Color.black.opacity(0.85)).foregroundColor(.white)
                .clipShape(RoundedRectangle(cornerRadius: 10)).padding(.bottom, 70).padding(.horizontal, 20).transition(.opacity) }
        }
        .onChange(of: state.message) { m in
            guard let m = m else { return }
            withAnimation { toast = m }
            c.dismissMessage()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { withAnimation { if toast == m { toast = nil } } }
        }
        .confirmationDialog("Promote to", isPresented: Binding(get: { state.promotion != nil }, set: { if !$0 { c.cancelPromotion() } }), titleVisibility: .visible) {
            Button("Queen") { c.choosePromotion(QUEEN) }
            Button("Rook") { c.choosePromotion(ROOK) }
            Button("Bishop") { c.choosePromotion(BISHOP) }
            Button("Knight") { c.choosePromotion(KNIGHT) }
            Button("Cancel", role: .cancel) { c.cancelPromotion() }
        }
        .sheet(isPresented: $showNewGame) {
            NewGameSheet(defaultElo: state.settings.opponentElo) { white, opening, vs, elo in
                showNewGame = false
                var s = c.state.settings; s.opponentElo = elo; c.updateSettings(s)
                c.newGame(userWhite: white, opening: opening, playEngine: vs, elo: elo)
            }
        }
        .sheet(isPresented: $showOnline) {
            OnlineSheet(onCreate: { color, clock in showOnline = false; c.onlineCreate(color: color, clock: clock) },
                        onJoin: { code in showOnline = false; c.onlineJoin(code) },
                        onQuick: { clock in showOnline = false; c.onlineQuickMatch(clock: clock) })
        }
        .sheet(isPresented: $showTrain) {
            TrainSheet(trainer: c.trainer, canQuiz: PositionValidator.validate(pos).isEmpty && !pos.legalMoves().isEmpty, canReview: state.game.moves.count >= 4,
                       dueCount: c.trainer.dueOpenings().count,
                       onOpenLearn: { showTrain = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showLearn = true } },
                       onStart: { start in showTrain = false; start() })
        }
        .sheet(isPresented: $showLearn) {
            LearnSheet(due: c.trainer.dueOpenings()) { opening, white, mode in showLearn = false; c.startLearning(opening, userWhite: white, mode: mode) }
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheet(settings: state.settings, savedScans: model.scan.sampleCount(), build: model.build,
                          onChange: { c.updateSettings($0) },
                          onWhatsNew: { showSettings = false; c.showWhatsNew() })
        }
    }

    private func arrows(_ state: UiState) -> [BoardArrow] {
        let green = AppTheme.lineColors[0]
        if let m = trainArrowMove(state.train) ?? state.online?.hint { return [BoardArrow(from: m.from, to: m.to, color: green, label: "")] }
        if let m = state.learn?.hint { return [BoardArrow(from: m.from, to: m.to, color: green, label: "")] }
        return (state.analysis?.lines ?? []).compactMap { l in
            guard let u = l.moves.first, let m = Move.fromUci(u) else { return nil }
            return BoardArrow(from: m.from, to: m.to, color: AppTheme.lineColors[min(max(l.rank - 1, 0), 4)], label: String(l.rank))
        }
    }
}

struct BannerView: View {
    @Environment(\.chessTheme) private var theme
    let state: UiState
    var body: some View {
        var texts: [(String, Bool)] = []
        switch state.engineStatus {
        case .missing: texts.append(("The chess engine is not installed in this build, so there is no analysis.", true))
        case .failed: texts.append(("The engine stopped. Make a move or change the position to restart it.", true))
        default: break
        }
        for p in state.problems { texts.append((p, true)) }
        if let r = state.result { texts.append((r, false)) }
        return VStack(spacing: 6) {
            ForEach(Array(texts.enumerated()), id: \.offset) { _, t in
                Text(t.0).font(.subheadline).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(t.1 ? theme.errorContainer : theme.secondaryContainer).clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

struct ScoreHeader: View {
    @Environment(\.chessTheme) private var theme
    let best: Eval?
    let state: UiState
    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            Text(best?.text() ?? "–").font(.system(size: 40, weight: .bold)).minimumScaleFactor(0.6).lineLimit(1)
            VStack(alignment: .leading, spacing: 2) {
                Text(headline).font(.subheadline.weight(.semibold))
                SmallText("Positive = White ahead (pawns)" + ((state.analysis?.depth ?? 0) > 0 ? " · depth \(state.analysis!.depth)" : ""))
            }.padding(.bottom, 6)
        }
    }
    private var headline: String {
        if let b = best { return describe(b) }
        if state.engineToMove && state.thinking { return "Engine is thinking…" }
        if !state.problems.isEmpty || state.result != nil { return "No evaluation" }
        if state.engineStatus == .ready || state.engineStatus == .starting { return "Analysing…" }
        return "No evaluation"
    }
}

struct EvalBar: View {
    let eval: Eval?
    var body: some View {
        let share = min(max(eval?.whiteShare() ?? 0.5, 0.03), 0.97)
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Color(argb: 0xFF222222)
                Color(argb: 0xFFF2F2F2).frame(width: g.size.width * CGFloat(share))
            }
        }.frame(height: 14).clipShape(RoundedRectangle(cornerRadius: 7))
    }
}

struct BestMoves: View {
    @Environment(\.chessTheme) private var theme
    let state: UiState
    let c: AppController
    var body: some View {
        let a = state.analysis
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Best moves").font(.headline)
                Spacer()
                if state.thinking { ProgressView().scaleEffect(0.8) } else if a != nil { SmallText("done") }
            }
            if a == nil || a!.lines.isEmpty {
                Text(emptyText).font(.subheadline).foregroundColor(theme.secondary)
            } else {
                let pos = state.position
                ForEach(a!.lines, id: \.rank) { line in
                    if let pv = PvFormat.format(pos, line.moves) {
                        let color = AppTheme.lineColors[min(max(line.rank - 1, 0), 4)]
                        Button { c.playSuggestion(line.rank) } label: {
                            HStack(spacing: 10) {
                                Text(String(line.rank)).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                                    .frame(width: 26, height: 26).background(color).clipShape(Circle())
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(pv.firstSan).font(.system(size: 18, weight: .bold))
                                    Text(pv.text).font(.footnote).foregroundColor(theme.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(line.eval.text()).font(.system(size: 17, weight: .semibold))
                            }
                            .padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity)
                            .background(theme.surfaceVariant).clipShape(RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain).disabled(state.engineToMove)
                    }
                }
                SmallText("Tap a suggestion to play it. Scores are from White's side.")
            }
        }
    }
    private var emptyText: String {
        if state.engineToMove { return "Waiting for the engine's reply…" }
        if !state.problems.isEmpty { return "Fix the position to get suggestions." }
        if state.result != nil { return "Game over." }
        if state.vsEngine != nil && !state.settings.showHints { return "Hints are off (Settings)." }
        return "Thinking…"
    }
}
