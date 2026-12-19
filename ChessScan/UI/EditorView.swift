import SwiftUI
import ChessScanCore

struct EditorView: View {
    @Environment(\.chessTheme) private var theme
    let e: EditorState
    let c: AppController

    var body: some View {
        let probe = Position(board: e.board, whiteToMove: e.whiteToMove, castling: 0, ep: -1)
        let possible = PositionValidator.possibleCastling(probe)
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button("Cancel") { c.editorCancel() }
                    Spacer()
                    Text("Edit position").font(.title3.bold())
                    Spacer()
                    ActionButton("Analyse") { c.editorApply() }.disabled(!e.errors.isEmpty)
                }
                if e.fromPhoto {
                    Text("Check this against your board before analysing. Recognition from a photo is best-effort" +
                         (e.suspect.isEmpty ? "" : " — yellow squares are the ones it was least sure about") +
                         ". Tap a piece, then another square, to move it; or pick a piece below and tap a square to place it (tap it again to remove).")
                        .font(.footnote).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.secondaryContainer).clipShape(RoundedRectangle(cornerRadius: 8))
                }
                BoardView(board: e.board, flipped: e.flipped, selected: e.moveFrom >= 0 ? e.moveFrom : nil, suspect: e.suspect, onTap: { c.editorTap($0) })
                ForEach([true, false], id: \.self) { white in
                    HStack {
                        ForEach([KING, QUEEN, ROOK, BISHOP, KNIGHT, PAWN], id: \.self) { t in
                            let p = makePiece(t, white)
                            Button { c.editorSelectTool(p) } label: {
                                Image(pieceImageName(p)).resizable().scaledToFit().padding(3)
                                    .frame(width: 46, height: 46)
                                    .background(e.tool == p ? theme.primary.opacity(0.35) : theme.surfaceVariant)
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.primary, lineWidth: e.tool == p ? 2 : 0))
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }.buttonStyle(.plain)
                            if t != PAWN { Spacer(minLength: 0) }
                        }
                    }
                }
                HStack(spacing: 8) {
                    Chip(label: "Eraser", selected: e.tool == 0) { c.editorSelectTool(0) }
                    Spacer()
                    Button("Flip") { c.editorFlip() }
                    Button("Clear") { c.editorClear() }
                    Button("Start position") { c.editorStartPosition() }
                }.font(.subheadline)
                Text("Next to move").font(.subheadline.weight(.semibold))
                HStack { Chip(label: "White", selected: e.whiteToMove) { c.editorSetTurn(true) }; Chip(label: "Black", selected: !e.whiteToMove) { c.editorSetTurn(false) } }
                Text("Castling still allowed").font(.subheadline.weight(.semibold))
                ForEach([true, false], id: \.self) { white in
                    HStack(spacing: 8) {
                        let side = white ? "White" : "Black"
                        let items: [(Int, String)] = [(white ? CASTLE_WK : CASTLE_BK, "\(side) O-O"), (white ? CASTLE_WQ : CASTLE_BQ, "\(side) O-O-O")]
                        ForEach(items, id: \.0) { bit, label in
                            let ok = possible & bit != 0
                            MiniToggle(text: label, selected: ok && e.castling & bit != 0, enabled: ok) { c.editorToggleCastle(bit) }
                        }
                    }
                }
                Text("En passant: file of the pawn that just moved two squares (optional)").font(.subheadline.weight(.semibold))
                HStack(spacing: 4) {
                    ForEach(0..<8, id: \.self) { f in
                        MiniToggle(text: String(UnicodeScalar(UInt8(97 + f))), selected: e.epFile == f, enabled: true) { c.editorSetEp(f) }
                    }
                }
                ForEach(e.errors, id: \.self) { Text("• \($0)").font(.subheadline).foregroundColor(theme.error) }
            }.padding(12)
        }
    }
}

private struct MiniToggle: View {
    @Environment(\.chessTheme) private var theme
    let text: String, selected: Bool, enabled: Bool, action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(text).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity).frame(height: 38)
                .background(selected ? theme.primary : theme.surfaceVariant)
                .foregroundColor(selected ? theme.onPrimary : theme.onSurface.opacity(enabled ? 1 : 0.38))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).disabled(!enabled)
    }
}
