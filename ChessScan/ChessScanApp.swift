import SwiftUI
import ChessScanCore

@main
struct ChessScanApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .onOpenURL { model.handle(url: $0) }
                .onChange(of: phase) { p in
                    switch p {
                    case .active: model.controller.resume()
                    case .background: model.controller.pause()
                    default: break
                    }
                }
        }
    }
}
