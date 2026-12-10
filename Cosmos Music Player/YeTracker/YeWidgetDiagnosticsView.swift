import SwiftUI
import WidgetKit

/// Impostazioni → Player → Widget: cosa vede l'app e cosa ha segnalato il widget, da copiare e mandare.
struct YeWidgetDiagnosticsView: View {
    @State private var text = YeAppGroup.diagnostics
    @State private var copied = false

    var body: some View {
        Text(verbatim: text)
            .font(.caption.monospaced())
            .textSelection(.enabled)
        Button {
            Task { await refresh() }
        } label: {
            Label("Aggiorna i widget", systemImage: "arrow.clockwise")
        }
        Button {
            UIPasteboard.general.string = text
            copied = true
        } label: {
            Label(copied ? "Copiato" : "Copia", systemImage: copied ? "checkmark" : "doc.on.doc")
        }
    }

    private func refresh() async {
        copied = false
        YeAppGroup.requestWidgetReports()
        PlayerEngine.shared.updateWidgetData()
        // Due giri: nel secondo il widget riferisce gli errori del primo.
        for _ in 0..<2 {
            WidgetCenter.shared.reloadAllTimelines()
            try? await Task.sleep(for: .seconds(5))
        }
        let placed = (try? await WidgetCenter.shared.currentConfigurations()) ?? []
        text = YeAppGroup.diagnostics + "\nplaced: " + placed.map { "\($0.kind)/\($0.family)" }.joined(separator: ", ")
    }
}
