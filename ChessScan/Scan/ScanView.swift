import SwiftUI
import PhotosUI
import ChessScanCore

/// UIKit camera picker (SwiftUI has no camera view of its own).
struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage, let d = img.jpegData(compressionQuality: 0.95) { parent.onImage(d) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

struct ScanView: View {
    @Environment(\.chessTheme) private var theme
    let c: AppController
    @ObservedObject var scan: ScanCoordinator
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button("Cancel") { scan.clear(); c.closeScan() }
                    Spacer()
                    Text("Scan a board").font(.title3.bold())
                    Spacer()
                    Color.clear.frame(width: 50, height: 1)
                }
                if let e = scan.error {
                    Text(e).font(.subheadline).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.errorContainer).clipShape(RoundedRectangle(cornerRadius: 8))
                }
                if let session = scan.session {
                    AdjustPhoto(session: session)
                    HStack(spacing: 8) {
                        ActionButton("Different photo", prominent: false) { scan.clear() }.frame(maxWidth: .infinity)
                        ActionButton(scan.busy ? "Reading…" : "Recognise") {
                            Task {
                                if let r = await scan.recognise() { c.openEditorWith(board: r.board, whiteToMove: true, suspect: r.suspect) }
                            }
                        }.disabled(scan.busy).frame(maxWidth: .infinity)
                    }
                    ActionButton("Rotate board view (White should be at the bottom)", prominent: false) { scan.rotate() }.frame(maxWidth: .infinity)
                } else {
                    Text("For the best result:").font(.subheadline.weight(.semibold))
                    Text("• Get the whole board in the frame, as close to overhead as you can.\n• Even light, no strong shadows or glare.\n• Keep the board's four corners inside the photo.\n• You'll mark the corners next, then check and fix the result before analysing.").font(.subheadline)
                    ActionButton("Take a photo") {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) { showCamera = true } else { scan.fail("The camera isn't available — use your photo library instead.") }
                    }.disabled(scan.busy).frame(maxWidth: .infinity)
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Text("Choose from photo library").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(theme.surfaceVariant).clipShape(RoundedRectangle(cornerRadius: 10))
                    }.disabled(scan.busy)
                    if scan.busy { ProgressView().frame(maxWidth: .infinity) }
                }
            }.padding(12)
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { data in Task { await scan.load(data: data) } }.ignoresSafeArea()
        }
        .onChange(of: pickerItem) { item in
            guard let item = item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { await scan.load(data: data) }
                else { scan.fail("Couldn't open that photo") }
                pickerItem = nil
            }
        }
    }
}

private struct AdjustPhoto: View {
    @Environment(\.chessTheme) private var theme
    @ObservedObject var session: ScanSession
    @State private var active = -1

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Drag the four handles onto the outer corners of the 8×8 squares.").font(.subheadline)
            GeometryReader { geo in
                let scale = geo.size.width / CGFloat(session.pixels.width)
                ZStack(alignment: .topLeading) {
                    Image(uiImage: session.image).resizable().frame(width: geo.size.width, height: CGFloat(session.pixels.height) * scale)
                    Canvas { ctx, _ in
                        func pt(_ p: Pt) -> CGPoint { CGPoint(x: p.x * Double(scale), y: p.y * Double(scale)) }
                        if let hm = Homography.board(session.corners) {
                            func at(_ x: Double, _ y: Double) -> CGPoint { pt(hm.map(x, y)) }
                            for i in 0...8 {
                                let a = (i == 0 || i == 8) ? 0.95 : 0.55
                                var l1 = Path(); l1.move(to: at(Double(i), 0)); l1.addLine(to: at(Double(i), 8))
                                var l2 = Path(); l2.move(to: at(0, Double(i))); l2.addLine(to: at(8, Double(i)))
                                ctx.stroke(l1, with: .color(.white.opacity(a)), lineWidth: 2); ctx.stroke(l2, with: .color(.white.opacity(a)), lineWidth: 2)
                            }
                        }
                        for (i, c) in session.corners.enumerated() {
                            let p = pt(c)
                            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 22, y: p.y - 22, width: 44, height: 44)), with: .color(.black.opacity(0.5)))
                            let r = CGRect(x: p.x - 16, y: p.y - 16, width: 32, height: 32)
                            ctx.fill(Path(ellipseIn: r), with: .color(i == active ? Color(argb: 0xFFFFC107) : AppTheme.lineColors[i % 4]))
                            ctx.stroke(Path(ellipseIn: r), with: .color(.white), lineWidth: 3)
                        }
                    }
                    .frame(width: geo.size.width, height: CGFloat(session.pixels.height) * scale)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            if active < 0 {
                                let cur = session.corners
                                let d = cur.map { hypot(Double($0.x) * Double(scale) - Double(v.startLocation.x), Double($0.y) * Double(scale) - Double(v.startLocation.y)) }
                                if let best = d.indices.min(by: { d[$0] < d[$1] }), d[best] <= 56 { active = best }
                            }
                            if active >= 0 {
                                var cur = session.corners
                                let w = Double(session.pixels.width), h = Double(session.pixels.height)
                                cur[active] = Pt(min(max(Double(v.location.x) / Double(scale), 0), w - 1), min(max(Double(v.location.y) / Double(scale), 0), h - 1))
                                session.corners = cur
                            }
                        }
                        .onEnded { _ in active = -1 })
                }
            }
            .aspectRatio(CGFloat(session.pixels.width) / CGFloat(session.pixels.height), contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            if let px = BoardRecognizer.rectify(session.pixels, corners: session.corners, rotation: session.rotation, size: 240),
               let cg = ScanCoordinator.makeCGImage(px, 240, 240) {
                HStack(spacing: 12) {
                    Image(uiImage: UIImage(cgImage: cg)).resizable().frame(width: 140, height: 140).clipShape(RoundedRectangle(cornerRadius: 4))
                    Text("This is how the board will be read. White's pieces should be at the bottom and the bottom-left square should be a1. If not, rotate the view.").font(.footnote)
                }
            }
        }
    }
}
