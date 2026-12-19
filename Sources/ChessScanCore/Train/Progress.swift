import Foundation

/// Spaced-repetition state of one opening line (one side): `box` 0..5 and when it is due again.
public struct OpeningCard: Equatable { public let box: Int; public let dueMs: Int
    public init(box: Int, dueMs: Int) { self.box = box; self.dueMs = dueMs } }

public struct TrainProgress: Equatable {
    public var puzzles: Set<String> = []
    public var drills: Set<String> = []
    /// Key is "<opening name>|W" or "|B" for the side being learned.
    public var cards: [String: OpeningCard] = [:]
    public init(puzzles: Set<String> = [], drills: Set<String> = [], cards: [String: OpeningCard] = [:]) {
        self.puzzles = puzzles; self.drills = drills; self.cards = cards
    }

    public func encode() -> String {
        var s = ""
        for id in puzzles.sorted() { s += "p\t\(id)\n" }
        for id in drills.sorted() { s += "d\t\(id)\n" }
        for k in cards.keys.sorted() { let c = cards[k]!; s += "o\t\(k)\t\(c.box)\t\(c.dueMs)\n" }
        return s
    }

    public static func decode(_ text: String?) -> TrainProgress {
        var p = TrainProgress()
        for line in (text ?? "").split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if f.count >= 2 && f[0] == "p" { p.puzzles.insert(f[1]) }
            else if f.count >= 2 && f[0] == "d" { p.drills.insert(f[1]) }
            else if f.count >= 4 && f[0] == "o", let box = Int(f[2]), let due = Int(f[3]) {
                p.cards[f[1]] = OpeningCard(box: min(max(box, 0), Spaced.maxBox), dueMs: due)
            }
        }
        return p
    }

    public static func cardKey(_ openingName: String, _ userWhite: Bool) -> String { "\(openingName)|\(userWhite ? "W" : "B")" }
}

public protocol ProgressStore: AnyObject {
    func load() -> TrainProgress
    func save(_ p: TrainProgress)
}

public final class MemoryProgress: ProgressStore {
    private var p: TrainProgress
    public init(_ p: TrainProgress = TrainProgress()) { self.p = p }
    public func load() -> TrainProgress { p }
    public func save(_ p: TrainProgress) { self.p = p }
}

/// Stores progress in UserDefaults (the app's "train" key).
public final class DefaultsProgress: ProgressStore {
    private let defaults: UserDefaults, key: String
    public init(defaults: UserDefaults = .standard, key: String = "train") { self.defaults = defaults; self.key = key }
    public func load() -> TrainProgress { TrainProgress.decode(defaults.string(forKey: key)) }
    public func save(_ p: TrainProgress) { defaults.set(p.encode(), forKey: key) }
}

/// Leitner-style schedule: a perfect run moves the line up a box (longer wait), a shaky one drops it back.
public enum Spaced {
    public static let maxBox = 5
    private static let days = [1, 3, 7, 14, 30, 60]
    public static let dayMs = 24 * 3600_000

    /// `old` is nil for a line that was never practised.
    public static func after(_ old: OpeningCard?, mistakes: Int, hints: Int, now: Int) -> OpeningCard {
        let box = old?.box ?? 0
        let next: Int
        if mistakes == 0 && hints == 0 { next = min(box + 1, maxBox) }
        else if mistakes >= 4 { next = 0 }
        else { next = max(box - 1, 0) }
        return OpeningCard(box: next, dueMs: now + days[next] * dayMs)
    }

    /// A line that was only studied (no recall yet) is due immediately for a first practice.
    public static func studied(_ old: OpeningCard?, now: Int) -> OpeningCard { old ?? OpeningCard(box: 0, dueMs: now) }
}
