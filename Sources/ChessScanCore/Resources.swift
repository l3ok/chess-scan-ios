import Foundation

/// Access to the files bundled with the package (the recognition network and the puzzle list).
public enum BundledResources {
    public static func url(_ name: String, _ ext: String) -> URL? { Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Resources") }
    public static func data(_ name: String, _ ext: String) -> Data? { url(name, ext).flatMap { try? Data(contentsOf: $0) } }
}

extension PieceNet {
    /// The network shipped with the app (assets/piece_net.bin of the Android project, unchanged).
    public static func bundled() throws -> PieceNet {
        guard let d = BundledResources.data("piece_net", "bin") else { throw LoadError(description: "piece_net.bin is missing from the app") }
        return try PieceNet(data: d)
    }
}
