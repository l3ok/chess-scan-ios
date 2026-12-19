import Foundation

/// Shared geometry with training/common.py (in the Android repo) — keep them in sync.
///
/// Board plane: X in [0,8] left->right, Y in [0,8] top->bottom, as the photo shows the board. Cell (c, r) = column c, row r
/// (0 = top). A cell's crop covers plane region X in [c-0.1, c+1.1], Y in [r-0.6, r+1.0] (extended upward so tall pieces that
/// lean into the square above are included), resampled to CROP_W x CROP_H with 2x2 supersampling and bilinear interpolation.
public enum Geometry {
    public static let cropW = 36
    public static let cropH = 48
    public static let x0 = -0.1
    public static let x1 = 1.1
    public static let y0 = -0.6
    public static let y1 = 1.0
    public static let ss = 2
}

public struct Pt: Equatable { public var x: Double; public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y } }

/// 3x3 projective transform, row-major.
public struct Homography {
    let m: [Double]
    init(_ m: [Double]) { self.m = m }

    public func map(_ x: Double, _ y: Double) -> Pt {
        let d = m[6] * x + m[7] * y + m[8]
        return Pt((m[0] * x + m[1] * y + m[2]) / d, (m[3] * x + m[4] * y + m[5]) / d)
    }

    /// Transform taking src[i] to dst[i] (4 point pairs).
    public static func from(_ src: [Pt], _ dst: [Pt]) -> Homography? {
        precondition(src.count == 4 && dst.count == 4)
        var a = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 8)
        for i in 0..<4 {
            let x = src[i].x, y = src[i].y, u = dst[i].x, v = dst[i].y
            a[2 * i] = [x, y, 1, 0, 0, 0, -u * x, -u * y, u]
            a[2 * i + 1] = [0, 0, 0, x, y, 1, -v * x, -v * y, v]
        }
        for c in 0..<8 {
            var piv = c
            for r in (c + 1)..<8 where abs(a[r][c]) > abs(a[piv][c]) { piv = r }
            if abs(a[piv][c]) < 1e-12 { return nil }
            a.swapAt(c, piv)
            for r in 0..<8 where r != c {
                let f = a[r][c] / a[c][c]
                for k in c..<9 { a[r][k] -= f * a[c][k] }
            }
        }
        var h = [Double](repeating: 0, count: 9)
        for i in 0..<8 { h[i] = a[i][8] / a[i][i] }
        h[8] = 1
        return Homography(h)
    }

    /// Plane (8x8 board units) -> image, from the board's four corners in photo order TL, TR, BR, BL.
    public static func board(_ corners: [Pt]) -> Homography? {
        from([Pt(0, 0), Pt(8, 0), Pt(8, 8), Pt(0, 8)], corners)
    }
}

/// Read access to image pixels as 0xAARRGGBB (kept abstract so the maths is testable off-device).
public protocol PixelSource {
    var width: Int { get }
    var height: Int { get }
    func argb(_ x: Int, _ y: Int) -> UInt32
}

public struct ArrayPixels: PixelSource {
    public let width: Int, height: Int
    let px: [UInt32]
    public init(width: Int, height: Int, pixels: [UInt32]) { self.width = width; self.height = height; px = pixels }
    public func argb(_ x: Int, _ y: Int) -> UInt32 { px[y * width + x] }
}

public enum Cropper {
    public static var cropSize: Int { 3 * Geometry.cropH * Geometry.cropW }

    /// Normalised CHW crop (values v/255 - 0.5) for cell (col, row).
    public static func crop(_ img: PixelSource, _ hm: Homography, _ col: Int, _ row: Int, into out: inout [Float]) {
        let w = Geometry.cropW, h = Geometry.cropH, ss = Geometry.ss
        let plane = h * w
        if out.count != cropSize { out = [Float](repeating: 0, count: cropSize) }
        let maxX = Double(img.width) - 1.001, maxY = Double(img.height) - 1.001
        for j in 0..<h { for i in 0..<w {
            var r = 0.0, g = 0.0, b = 0.0
            for sj in 0..<ss { for si in 0..<ss {
                let u = (Double(i * ss + si) + 0.5) / Double(w * ss)
                let v = (Double(j * ss + sj) + 0.5) / Double(h * ss)
                let p = hm.map(Double(col) + Geometry.x0 + u * (Geometry.x1 - Geometry.x0), Double(row) + Geometry.y0 + v * (Geometry.y1 - Geometry.y0))
                let x = min(max(p.x - 0.5, 0.0), maxX)
                let y = min(max(p.y - 0.5, 0.0), maxY)
                let x0 = Int(x), y0 = Int(y)
                let fx = x - Double(x0), fy = y - Double(y0)
                let c00 = img.argb(x0, y0), c10 = img.argb(x0 + 1, y0)
                let c01 = img.argb(x0, y0 + 1), c11 = img.argb(x0 + 1, y0 + 1)
                @inline(__always) func ch(_ shift: UInt32) -> Double {
                    let a = Double((c00 >> shift) & 255), bb = Double((c10 >> shift) & 255)
                    let c = Double((c01 >> shift) & 255), d = Double((c11 >> shift) & 255)
                    return (a * (1 - fx) + bb * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy
                }
                r += ch(16); g += ch(8); b += ch(0)
            } }
            let n = Double(ss * ss) * 255.0
            out[i + j * w] = Float(r / n - 0.5)
            out[plane + i + j * w] = Float(g / n - 0.5)
            out[2 * plane + i + j * w] = Float(b / n - 0.5)
        } }
    }
}
