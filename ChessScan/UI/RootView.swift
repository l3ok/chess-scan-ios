import SwiftUI
import ChessScanCore

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let state = model.state
        ThemedRoot(settings: state.settings) {
            Group {
                if let e = state.editor { EditorView(e: e, c: model.controller) }
                else if state.scan != nil { ScanView(c: model.controller, scan: model.scan) }
                else { MainView() }
            }
            .sheet(isPresented: Binding(get: { !state.whatsNew.isEmpty }, set: { if !$0 { model.controller.dismissWhatsNew() } })) {
                WhatsNewSheet(notes: state.whatsNew) { model.controller.dismissWhatsNew() }
            }
        }
    }
}
