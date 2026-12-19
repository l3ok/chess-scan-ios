import SwiftUI
import UIKit
import ChessScanCore

/// A loaded photo and the user's corner/orientation choices for it.
final class ScanSession: ObservableObject {
    let image: UIImage
    let pixels: ArrayPixels
    @Published var corners: [Pt]
    @Published var rotation = 0
    var recognition: Recognition?

    init(image: UIImage, pixels: ArrayPixels) {
        self.image = image; self.pixels = pixels
        let w = Double(pixels.width), h = Double(pixels.height)
        let s = min(w, h) * 0.8, cx = w / 2, cy = h / 2
        corners = [Pt(cx - s / 2, cy - s / 2), Pt(cx + s / 2, cy - s / 2), Pt(cx + s / 2, cy + s / 2), Pt(cx - s / 2, cy + s / 2)]
    }
}

/// Loads photos, runs the recogniser off the main thread and keeps the confirmed scans for later retraining.
final class ScanCoordinator: ObservableObject {
    @Published private(set) var session: ScanSession?
    @Published private(set) var error: String?
    @Published private(set) var busy = false
    static let maxSide = 1600
    static let maxSamples = 300

    private var net: PieceNet?

    func clear() { session = nil; error = nil; busy = false }
    func fail(_ message: String) { error = message }
    func rotate() { if let s = session { s.rotation = (s.rotation + 1) % 4; objectWillChange.send() } }

    /// Decodes the picture (honouring its orientation), shrinks it to at most 1600 px and reads its pixels.
    func load(data: Data) async {
        await MainActor.run { busy = true; error = nil }
        let result: (UIImage, ArrayPixels)? = await Task.detached(priority: .userInitiated) {
            guard let img = UIImage(data: data) else { return nil }
            return ScanCoordinator.normalise(img)
        }.value
        await MainActor.run {
            if let (img, px) = result { session = ScanSession(image: img, pixels: px) } else { error = "Couldn't open that photo" }
            busy = false
        }
    }

    static func normalise(_ img: UIImage) -> (UIImage, ArrayPixels)? {
        let w0 = img.size.width * img.scale, h0 = img.size.height * img.scale
        let k = min(1.0, CGFloat(maxSide) / max(w0, h0))
        let w = max(1, Int((w0 * k).rounded())), h = max(1, Int((h0 * k).rounded()))
        // The renderer applies the photo's orientation and scales it; the result is upright with a top-left origin.
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1; fmt.opaque = true
        let scaled = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { _ in
            img.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        guard let cg = scaled.cgImage else { return nil }
        var px = [UInt32](repeating: 0, count: w * h)
        // premultiplied-first, little-endian = bytes B G R A in memory = 0xAARRGGBB as a UInt32
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let ok: Bool = px.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))   // row 0 of the buffer is the top of the picture
            return true
        }
        guard ok else { return nil }
        return (scaled, ArrayPixels(width: w, height: h, pixels: px))
    }

    static func makeCGImage(_ px: [UInt32], _ w: Int, _ h: Int) -> CGImage? {
        let data = px.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Runs the recogniser on the current corners and orientation.
    func recognise() async -> Recognition? {
        guard let s = session else { return nil }
        await MainActor.run { busy = true; error = nil }
        let corners = s.corners, rotation = s.rotation, pixels = s.pixels
        let result: Result<Recognition?, Error> = await Task.detached(priority: .userInitiated) { [self] in
            do {
                if net == nil { net = try PieceNet.bundled() }
                return .success(BoardRecognizer.recognize(pixels, corners: corners, rotation: rotation, net: net!))
            } catch { return .failure(error) }
        }.value
        return await MainActor.run {
            busy = false
            switch result {
            case .success(let r):
                if r == nil { error = "The corners don't form a board — drag them onto the four corners of the squares." }
                s.recognition = r
                return r
            case .failure(let e): error = "Recognition failed: \(e)"; return nil
            }
        }
    }

    // MARK: saved scans

    private static var samplesDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("samples", isDirectory: true)
    }

    func sampleCount() -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: Self.samplesDir.path)) ?? []).filter { $0.hasSuffix(".json") }.count
    }

    /// Zips every saved scan (photo + corners + corrected FEN) so it can be shared. nil if there are none.
    static func zipSamples() -> URL? {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: samplesDir.path), !files.isEmpty else { return nil }
        var result: URL?
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: samplesDir, options: [.forUploading], error: &err) { zipped in
            let dest = fm.temporaryDirectory.appendingPathComponent("chess-scan-samples.zip")
            try? fm.removeItem(at: dest)
            if (try? fm.copyItem(at: zipped, to: dest)) != nil { result = dest }
        }
        return result
    }

    /// Stores the photo with the user-confirmed position so recognition can later be retrained on it.
    func saveSample(confirmed: Position) {
        guard let s = session else { return }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: Self.samplesDir, withIntermediateDirectories: true)
            let existing = ((try? fm.contentsOfDirectory(atPath: Self.samplesDir.path)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
            for old in existing.dropLast(Self.maxSamples - 1) {
                let base = (old as NSString).deletingPathExtension
                try? fm.removeItem(at: Self.samplesDir.appendingPathComponent(old)); try? fm.removeItem(at: Self.samplesDir.appendingPathComponent(base + ".jpg"))
            }
            let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
            let stamp = f.string(from: Date())
            try s.image.jpegData(compressionQuality: 0.9)?.write(to: Self.samplesDir.appendingPathComponent("\(stamp).jpg"))
            var meta: [String: Any] = ["corners": s.corners.map { [$0.x, $0.y] }, "rotation": s.rotation, "fen": confirmed.toFen()]
            if let r = s.recognition { meta["recognised"] = String(Position(board: r.board, whiteToMove: true, castling: 0, ep: -1).toFen().split(separator: " ")[0]) }
            try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys]).write(to: Self.samplesDir.appendingPathComponent("\(stamp).json"))
        } catch {}
    }
}
