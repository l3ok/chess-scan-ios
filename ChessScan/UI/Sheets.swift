import SwiftUI
import ChessScanCore

/// A titled screen presented as a sheet, with a Close button.
struct SheetFrame<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.chessTheme) private var theme
    let title: String
    var closeLabel = "Close"
    let content: Content
    init(_ title: String, closeLabel: String = "Close", @ViewBuilder content: () -> Content) { self.title = title; self.closeLabel = closeLabel; self.content = content() }
    var body: some View {
        NavigationStack {
            ScrollView { VStack(alignment: .leading, spacing: 10) { content }.padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                .background(theme.background.ignoresSafeArea())
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(closeLabel) { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}

private struct Label_: View { let text: String
    var body: some View { Text(text).font(.subheadline.weight(.semibold)) } }

/// A list row with a radio indicator (used for opening pickers).
struct OpeningRow: View {
    @Environment(\.chessTheme) private var theme
    let name: String, moves: String, selected: Bool, action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle").foregroundColor(theme.primary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.subheadline)
                    if !moves.isEmpty { Text(moves).font(.footnote).foregroundColor(theme.secondary).lineLimit(1) }
                }
                Spacer()
            }.padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct NewGameSheet: View {
    @Environment(\.dismiss) private var dismiss
    let defaultElo: Int
    let onStart: (Bool, Opening, Bool, Int) -> Void
    @State private var side = "White"
    @State private var playEngine = true
    @State private var elo: Double
    @State private var opening = Openings.none
    @State private var showAll = false

    init(defaultElo: Int, onStart: @escaping (Bool, Opening, Bool, Int) -> Void) {
        self.defaultElo = defaultElo; self.onStart = onStart
        _elo = State(initialValue: Double(defaultElo))
    }

    var body: some View {
        let userWhiteForList = side != "Black"
        let list = showAll ? Openings.all : Openings.forSide(userWhiteForList)
        SheetFrame("New game") {
            Label_(text: "I play as")
            HStack { ForEach(["White", "Black", "Random"], id: \.self) { s in Chip(label: s, selected: side == s) { side = s; opening = Openings.none } } }
            Toggle("Play against Stockfish", isOn: $playEngine)
            if playEngine {
                SmallText("Opponent strength: about \(Int(elo)) Elo")
                Slider(value: $elo, in: 1320...3190)
            }
            Label_(text: showAll ? "Opening (all)" : (userWhiteForList ? "Opening (White's choices)" : "Opening (Black's defences)"))
            ForEach([Openings.none] + list, id: \.name) { o in
                OpeningRow(name: o.name, moves: o.moves, selected: opening == o) { opening = o }
            }
            Button(showAll ? "Only my side's openings" : "Show all openings") { showAll.toggle(); opening = Openings.none }.font(.subheadline)
            ActionButton("Start") {
                let white: Bool = side == "White" ? true : (side == "Black" ? false : Bool.random())
                onStart(white, opening, playEngine, Int(elo))
            }
        }
    }
}

struct LearnSheet: View {
    let due: [DueOpening]
    let onStart: (Opening, Bool, LearnMode) -> Void
    @State private var white = true
    @State private var mode = LearnMode.study
    @State private var picked: Opening?
    @State private var showAll = false

    var body: some View {
        let list = showAll ? Openings.all : Openings.forSide(white)
        SheetFrame("Learn an opening") {
            Label_(text: "I play as")
            HStack { Chip(label: "White", selected: white) { white = true; picked = nil }; Chip(label: "Black", selected: !white) { white = false; picked = nil } }
            Label_(text: "How")
            HStack { ForEach([LearnMode.study, .practice, .test], id: \.label) { m in Chip(label: m.label, selected: mode == m) { mode = m } } }
            SmallText(mode == .study ? "Step through the line with Next and Back."
                      : (mode == .practice ? "Play your side from memory. Hint shows the move; two wrong tries show it automatically."
                         : "Play your side from memory with no hints. Wrong tries are counted."))
            if !due.isEmpty {
                Label_(text: "Due for review — tap to practise")
                ForEach(Array(due.prefix(4).enumerated()), id: \.offset) { _, d in
                    Button("\(d.opening.name) (\(d.userWhite ? "White" : "Black"))") { onStart(d.opening, d.userWhite, .practice) }.font(.subheadline)
                }
                if due.count > 4 { SmallText("…and \(due.count - 4) more") }
            }
            ForEach(list, id: \.name) { o in OpeningRow(name: o.name, moves: o.moves, selected: picked == o) { picked = o } }
            Button(showAll ? "Only my side's openings" : "Show all openings") { showAll.toggle(); picked = nil }.font(.subheadline)
            ActionButton("Start") { if let o = picked { onStart(o, white, mode) } }.disabled(picked == nil)
        }
    }
}

struct OnlineSheet: View {
    let onCreate: (String, ClockChoice) -> Void
    let onJoin: (String) -> Void
    let onQuick: (ClockChoice) -> Void
    @State private var side = "random"
    @State private var clock = ClockChoice.rapid10
    @State private var code = ""

    var body: some View {
        SheetFrame("Play online") {
            Label_(text: "Game settings")
            HStack { ForEach([("White", "w"), ("Black", "b"), ("Random", "random")], id: \.1) { l, v in Chip(label: l, selected: side == v) { side = v } } }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack { ForEach(ClockChoice.allCases, id: \.key) { c in Chip(label: c.label, selected: clock == c) { clock = c } } }
            }
            SmallText("Clock: minutes, or minutes + seconds added per move.")
            ActionButton("Create a game and invite a friend") { onCreate(side, clock) }
            ActionButton("Find an opponent now") { onQuick(clock) }
            SmallText("(Side applies to invitations. A quick match picks colours at random.)")
            Divider()
            Label_(text: "Have a code?")
            HStack {
                TextField("Game code", text: $code).textFieldStyle(.roundedBorder).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    .onChange(of: code) { v in
                        let f = String(v.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(6))
                        if f != v { code = f }
                    }
                ActionButton("Join") { onJoin(code) }.disabled(code.count != 6)
            }
        }
    }
}

struct SettingsSheet: View {
    let settings: AppSettings
    let savedScans: Int
    let build: Int
    let onChange: (AppSettings) -> Void
    let onWhatsNew: () -> Void
    @State private var shareURL: URL?

    private func edit(_ f: (inout AppSettings) -> Void) { var s = settings; f(&s); onChange(s) }

    var body: some View {
        SheetFrame("Settings", closeLabel: "Done") {
            Label_(text: "Appearance")
            HStack { ForEach(ThemeMode.allCases, id: \.rawValue) { m in Chip(label: m.label, selected: settings.themeMode == m) { edit { $0.themeMode = m } } } }
            Label_(text: "Colours")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack { ForEach(Palette.allCases, id: \.rawValue) { p in Chip(label: p.label, selected: settings.palette == p) { edit { $0.palette = p } } } }
            }
            Label_(text: "Think time per position")
            HStack { ForEach([("3 s", 3), ("10 s", 10), ("30 s", 30), ("Until I move", 0)], id: \.1) { l, s in Chip(label: l, selected: settings.thinkSeconds == s) { edit { $0.thinkSeconds = s } } } }
            SmallText("Longer = stronger suggestions, but uses more battery.")
            Label_(text: "Moves to suggest")
            HStack { ForEach([1, 3, 5], id: \.self) { n in Chip(label: String(n), selected: settings.lines == n) { edit { $0.lines = n } } } }
            Toggle("Show suggestions while I play the engine", isOn: Binding(get: { settings.showHints }, set: { v in edit { $0.showHints = v } }))
            Toggle(isOn: Binding(get: { settings.saveSamples }, set: { v in edit { $0.saveSamples = v } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep scanned photos on this phone")
                    SmallText("Photo, corner positions and the board you confirmed, so recognition can be retrained on your own set. Nothing is uploaded unless you share it.")
                }
            }
            Button("What's new") { onWhatsNew() }.font(.subheadline)
            if savedScans > 0, let url = shareURL {
                ShareLink(item: url) { Text("Share \(savedScans) saved scan\(savedScans == 1 ? "" : "s") (zip)").font(.subheadline) }
            }
            if build > 0 { SmallText("Installed: build \(build)") }
        }
        .onAppear { shareURL = ScanCoordinator.zipSamples() }
    }
}

struct WhatsNewSheet: View {
    let notes: [ReleaseNote]
    let onClose: () -> Void
    var body: some View {
        SheetFrame("What's new", closeLabel: "Got it") {
            ForEach(Array(notes.enumerated()), id: \.offset) { _, n in
                Text(n.title).font(.headline)
                ForEach(Array(n.items.enumerated()), id: \.offset) { _, i in Text("•  \(i)").font(.subheadline) }
            }
        }
        .onDisappear(perform: onClose)
    }
}

struct TrainSheet: View {
    @Environment(\.chessTheme) private var theme
    let trainer: Trainer
    let canQuiz: Bool, canReview: Bool
    let dueCount: Int
    let onOpenLearn: () -> Void
    let onStart: (() -> Void) -> Void

    private func section(_ t: String) -> some View { Text(t).font(.subheadline.weight(.semibold)).foregroundColor(theme.primary).padding(.top, 10) }

    private func row(_ title: String, _ sub: String, trailing: String = "", enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline).foregroundColor(enabled ? theme.onSurface : theme.secondary.opacity(0.6))
                    if !sub.isEmpty { Text(sub).font(.footnote).foregroundColor(theme.secondary) }
                }
                Spacer()
                if !trailing.isEmpty { Text(trailing).font(.subheadline.weight(.semibold)).foregroundColor(theme.secondary) }
            }.padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!enabled)
    }

    var body: some View {
        SheetFrame("Train") {
            section("Tactics puzzles (easiest first)")
            row("Mixed puzzles", "A bit of everything") { onStart { trainer.startPuzzles(PuzzleThemes.mixed) } }
            ForEach(trainer.themeRows(), id: \.key) { t in
                row(t.label, t.blurb, trailing: "\(t.solved) / \(t.total)", enabled: t.total > 0) { onStart { trainer.startPuzzles(t.key) } }
            }
            section("Endgame drills — play it out against Stockfish")
            ForEach(trainer.drillRows(Drills.endgames), id: \.drill.id) { r in
                row(r.drill.title, r.drill.goalText, trailing: r.done ? "✓" : "") { onStart { trainer.startDrill(r.drill) } }
            }
            section("Sparring — outplay or hold a tricky position")
            ForEach(trainer.drillRows(Drills.sparring), id: \.drill.id) { r in
                row(r.drill.title, r.drill.goalText, trailing: r.done ? "✓" : "") { onStart { trainer.startDrill(r.drill) } }
            }
            section("Your own positions")
            row("Find the best move", "Quiz yourself on the position on the board", enabled: canQuiz) { onStart { trainer.startQuiz() } }
            row("Review this game", "Find your biggest mistakes and try again", enabled: canReview) { onStart { trainer.startReview() } }
            section("Openings")
            row("Name the opening", "Ten questions") { onStart { trainer.startCards(.name) } }
            row("Opening ideas", "What is each opening trying to do?") { onStart { trainer.startCards(.idea) } }
            row("Lines due for review", dueCount == 0 ? "Nothing due — practise a line in Learn first" : "Practise them in Learn", trailing: dueCount > 0 ? "\(dueCount)" : "", enabled: dueCount > 0) { onOpenLearn() }
        }
    }
}
