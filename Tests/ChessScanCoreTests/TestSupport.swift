import Foundation
import XCTest
@testable import ChessScanCore

final class FakeTransport: UciTransport {
    private var sent: [String] = []
    private var listener: (String?) -> Void = { _ in }
    private let lock = NSLock()
    var started = false
    func send(_ line: String) { lock.lock(); sent.append(line); lock.unlock() }
    func setListener(_ l: @escaping (String?) -> Void) { listener = l }
    func start() { started = true }
    func close() {}
    func emit(_ line: String?) { listener(line) }
    func sentLines() -> [String] { lock.lock(); defer { lock.unlock() }; return sent }
    func clear() { lock.lock(); sent.removeAll(); lock.unlock() }
}

let sq = squareFromName
