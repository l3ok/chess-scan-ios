import Foundation

/// Small CNN: 3 x (conv3x3 + ReLU + 2x2 maxpool) then two fully connected layers, 13 classes
/// (0 empty, 1..6 white P N B R Q K, 7..12 black p n b r q k). Weights come from training/export.py in the Android repo
/// (BatchNorm already folded in); the same `piece_net.bin` file is used on both platforms.
public final class PieceNet {
    public static let c1 = 16, c2 = 32, c3 = 64, fc = 128, classes = 13
    public static let flat = c3 * (Geometry.cropH / 8) * (Geometry.cropW / 2 / 2 / 2)   // 64 * 6 * 4

    private static let shapes = [c1 * 3 * 9, c1, c2 * c1 * 9, c2, c3 * c2 * 9, c3, fc * flat, fc, classes * fc, classes]
    private let layers: [[Float]]

    public struct LoadError: Error, CustomStringConvertible { public let description: String }

    public init(data: Data) throws {
        guard data.count >= 4, String(decoding: data.prefix(4), as: UTF8.self) == "CSN1" else { throw LoadError(description: "Not a piece-net file") }
        let total = PieceNet.shapes.reduce(0, +)
        guard data.count == 4 + total * 4 else { throw LoadError(description: "Unexpected piece-net size \(data.count)") }
        var out: [[Float]] = []
        var offset = 4
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for n in PieceNet.shapes {
                var arr = [Float](repeating: 0, count: n)
                for i in 0..<n {
                    // little-endian float32, read byte-wise so alignment never matters
                    let b = offset + i * 4
                    let bits = UInt32(raw[b]) | UInt32(raw[b + 1]) << 8 | UInt32(raw[b + 2]) << 16 | UInt32(raw[b + 3]) << 24
                    arr[i] = Float(bitPattern: bits)
                }
                offset += n * 4
                out.append(arr)
            }
        }
        layers = out
    }

    /// Raw class scores for one crop (CHW, cropH x cropW).
    public func logits(_ input: [Float]) -> [Float] {
        var h = Geometry.cropH, w = Geometry.cropW
        let a1 = convReluPool(input, 3, PieceNet.c1, h, w, layers[0], layers[1]); h /= 2; w /= 2
        let a2 = convReluPool(a1, PieceNet.c1, PieceNet.c2, h, w, layers[2], layers[3]); h /= 2; w /= 2
        let a3 = convReluPool(a2, PieceNet.c2, PieceNet.c3, h, w, layers[4], layers[5]); h /= 2; w /= 2
        precondition(a3.count == PieceNet.flat, "feature size \(a3.count) != \(PieceNet.flat)")
        let f1w = layers[6], f1b = layers[7], f2w = layers[8], f2b = layers[9]
        var hid = [Float](repeating: 0, count: PieceNet.fc)
        for o in 0..<PieceNet.fc {
            var s = f1b[o]
            let base = o * PieceNet.flat
            for i in 0..<PieceNet.flat { s += f1w[base + i] * a3[i] }
            hid[o] = s > 0 ? s : 0
        }
        var out = [Float](repeating: 0, count: PieceNet.classes)
        for o in 0..<PieceNet.classes {
            var s = f2b[o]
            for i in 0..<PieceNet.fc { s += f2w[o * PieceNet.fc + i] * hid[i] }
            out[o] = s
        }
        return out
    }

    private func convReluPool(_ x: [Float], _ cin: Int, _ cout: Int, _ h: Int, _ w: Int, _ wt: [Float], _ bias: [Float]) -> [Float] {
        let oh = h / 2, ow = w / 2
        var out = [Float](repeating: 0, count: cout * oh * ow)
        var conv = [Float](repeating: 0, count: h * w)
        x.withUnsafeBufferPointer { xp in
        conv.withUnsafeMutableBufferPointer { cp in
            for co in 0..<cout {
                for k in 0..<(h * w) { cp[k] = bias[co] }
                for ci in 0..<cin {
                    let wb = (co * cin + ci) * 9
                    let xb = ci * h * w
                    for ky in 0..<3 { for kx in 0..<3 {
                        let k = wt[wb + ky * 3 + kx]
                        if k == 0 { continue }
                        let dy = ky - 1, dx = kx - 1
                        for y in max(0, -dy)..<min(h, h - dy) {
                            let row = xb + (y + dy) * w + dx
                            let crow = y * w
                            for xx in max(0, -dx)..<min(w, w - dx) { cp[crow + xx] += k * xp[row + xx] }
                        }
                    } }
                }
                let ob = co * oh * ow
                for y in 0..<oh { for xx in 0..<ow {
                    let i = (2 * y) * w + 2 * xx
                    var m = cp[i]
                    if cp[i + 1] > m { m = cp[i + 1] }
                    if cp[i + w] > m { m = cp[i + w] }
                    if cp[i + w + 1] > m { m = cp[i + w + 1] }
                    out[ob + y * ow + xx] = m > 0 ? m : 0      // ReLU commutes with max-pool
                } }
            }
        } }
        return out
    }
}
