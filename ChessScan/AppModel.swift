import SwiftUI
import ChessScanCore

/// Owns the controller (all the app logic lives in ChessScanCore) and republishes its state to SwiftUI.
final class AppModel: ObservableObject {
    @Published private(set) var state: UiState
    let controller: AppController
    let scan = ScanCoordinator()
    /// The build number shown in Settings and used for the "What's new" page.
    let build: Int = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0

    init() {
        let c = AppController(
            engineFactory: { StockfishTransport.makeEngine() },
            settingsStore: DefaultsSettings(),
            onlineApi: HttpOnlineApi(),
            sessionStore: DefaultsSession(),
            puzzleSource: { PuzzleThemes.bundled() },
            progressStore: DefaultsProgress())
        controller = c
        state = c.state
        c.onChange = { [weak self] s in
            if Thread.isMainThread { self?.state = s } else { DispatchQueue.main.async { self?.state = s } }
        }
        c.onPhotoBoardConfirmed = { [weak self] pos in
            guard let self = self, self.controller.state.settings.saveSamples else { return }
            self.scan.saveSample(confirmed: pos)
        }
        if build > 0 { c.checkWhatsNew(build) }
        c.restoreOnline()
    }

    /// chessscan://join/CODE (https://…/j/CODE links are handled the same way once the app is associated with the domain).
    func handle(url: URL) {
        let parts = url.pathComponents.filter { $0 != "/" }
        let code: String?
        if url.scheme == "chessscan" && url.host == "join" { code = parts.first }
        else if parts.count == 2 && parts[0] == "j" { code = parts[1] }
        else { code = nil }
        if let code = code { controller.onlineJoin(code) }
    }
}
