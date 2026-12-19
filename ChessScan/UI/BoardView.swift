import SwiftUI
import ChessScanCore

struct BoardArrow: Equatable { let from: Int, to: Int; let color: Color; let label: String }

func pieceImageName(_ p: Int) -> String {
    let t = ["", "p", "n", "b", "r", "q", "k"][pieceType(p)]
    return "piece_\(isWhitePiece(p) ? "w" : "b")\(t)"
}

/// The chessboard: squares, last move, check, pieces, legal-move dots, numbered arrows. Tapping reports the chess square.
struct BoardView: View {
    @Environment(\.chessTheme) private var theme
    let board: [Int]
    let flipped: Bool
    var lastMove: Move? = nil
    var selected: Int? = nil
    var targets: Set<Int> = []
    var checkSquare = -1
    var suspect: Set<Int> = []
    var arrows: [BoardArrow] = []
    var onTap: (Int) -> Void = { _ in }

    private func col(_ sq: Int) -> Int { flipped ? 7 - file(sq) : file(sq) }
    private func row(_ sq: Int) -> Int { flipped ? rank(sq) : 7 - rank(sq) }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            Canvas { ctx, size in
                let cell = size.width / 8
                func rect(_ sq: Int) -> CGRect { CGRect(x: CGFloat(col(sq)) * cell, y: CGFloat(row(sq)) * cell, width: cell, height: cell) }
                func center(_ sq: Int) -> CGPoint { CGPoint(x: CGFloat(col(sq)) * cell + cell / 2, y: CGFloat(row(sq)) * cell + cell / 2) }

                for sq in 0..<64 {
                    let light = (file(sq) + rank(sq)) % 2 == 1
                    ctx.fill(Path(rect(sq)), with: .color(light ? theme.boardLight : theme.boardDark))
                }
                if let m = lastMove { ctx.fill(Path(rect(m.from)), with: .color(AppTheme.lastMoveTint)); ctx.fill(Path(rect(m.to)), with: .color(AppTheme.lastMoveTint)) }
                for sq in suspect { ctx.fill(Path(rect(sq)), with: .color(AppTheme.suspectTint)) }
                if checkSquare >= 0 {
                    let c = center(checkSquare), r = cell * 0.55
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(AppTheme.checkTint))
                }
                if let s = selected { ctx.fill(Path(rect(s)), with: .color(AppTheme.selectedTint)) }

                // coordinates
                for i in 0...7 {
                    let bottomSq = flipped ? square(7 - i, 7) : square(i, 0)
                    let bl = rect(bottomSq)
                    let c1 = (file(bottomSq) + rank(bottomSq)) % 2 == 1 ? theme.boardDark : theme.boardLight
                    ctx.draw(Text(String(UnicodeScalar(UInt8(97 + file(bottomSq))))).font(.system(size: cell * 0.2, weight: .bold)).foregroundColor(c1),
                             at: CGPoint(x: bl.minX + cell * 0.88, y: bl.minY + cell * 0.86))
                    let sideSq = flipped ? square(7, i) : square(0, 7 - i)
                    let sl = rect(sideSq)
                    let c2 = (file(sideSq) + rank(sideSq)) % 2 == 1 ? theme.boardDark : theme.boardLight
                    ctx.draw(Text(String(UnicodeScalar(UInt8(49 + rank(sideSq))))).font(.system(size: cell * 0.2, weight: .bold)).foregroundColor(c2),
                             at: CGPoint(x: sl.minX + cell * 0.1, y: sl.minY + cell * 0.14))
                }

                for sq in 0..<64 where board[sq] != EMPTY {
                    let img = ctx.resolve(Image(pieceImageName(board[sq])))
                    ctx.draw(img, in: rect(sq))
                }
                for sq in targets {
                    let c = center(sq)
                    if board[sq] == EMPTY {
                        let r = cell * 0.16
                        ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(Color.black.opacity(0.4)))
                    } else {
                        let r = cell * 0.46
                        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(Color.black.opacity(0.4)), lineWidth: cell * 0.08)
                    }
                }
                for a in arrows.reversed() { drawArrow(&ctx, a, center(a.from), center(a.to), cell) }
            }
            .frame(width: side, height: side)
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { v in
                let cell = side / 8
                let c = min(max(Int(v.location.x / cell), 0), 7), r = min(max(Int(v.location.y / cell), 0), 7)
                onTap(square(flipped ? 7 - c : c, flipped ? r : 7 - r))
            })
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private func drawArrow(_ ctx: inout GraphicsContext, _ a: BoardArrow, _ from: CGPoint, _ to: CGPoint, _ cell: CGFloat) {
        let dx = to.x - from.x, dy = to.y - from.y
        let len = (dx * dx + dy * dy).squareRoot()
        if len < 1 { return }
        let ux = dx / len, uy = dy / len, nx = -uy, ny = ux
        let shaft = cell * 0.075, head = cell * 0.2, headLen = cell * 0.36
        let start = CGPoint(x: from.x + ux * cell * 0.22, y: from.y + uy * cell * 0.22)
        let tip = CGPoint(x: to.x - ux * cell * 0.12, y: to.y - uy * cell * 0.12)
        let neck = CGPoint(x: tip.x - ux * headLen, y: tip.y - uy * headLen)
        var p = Path()
        p.move(to: CGPoint(x: start.x + nx * shaft, y: start.y + ny * shaft))
        p.addLine(to: CGPoint(x: neck.x + nx * shaft, y: neck.y + ny * shaft))
        p.addLine(to: CGPoint(x: neck.x + nx * head, y: neck.y + ny * head))
        p.addLine(to: tip)
        p.addLine(to: CGPoint(x: neck.x - nx * head, y: neck.y - ny * head))
        p.addLine(to: CGPoint(x: neck.x - nx * shaft, y: neck.y - ny * shaft))
        p.addLine(to: CGPoint(x: start.x - nx * shaft, y: start.y - ny * shaft))
        p.closeSubpath()
        ctx.fill(p, with: .color(a.color.opacity(0.85)))
        if a.label.isEmpty { return }
        let badge = CGPoint(x: neck.x - ux * cell * 0.02, y: neck.y - uy * cell * 0.02)
        let r1 = cell * 0.17, r2 = cell * 0.145
        ctx.fill(Path(ellipseIn: CGRect(x: badge.x - r1, y: badge.y - r1, width: 2 * r1, height: 2 * r1)), with: .color(.white))
        ctx.fill(Path(ellipseIn: CGRect(x: badge.x - r2, y: badge.y - r2, width: 2 * r2, height: 2 * r2)), with: .color(a.color))
        ctx.draw(Text(a.label).font(.system(size: cell * 0.2, weight: .bold)).foregroundColor(.white), at: badge)
    }
}
