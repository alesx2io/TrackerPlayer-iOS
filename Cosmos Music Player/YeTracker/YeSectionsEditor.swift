import SwiftUI

/// Ordine e visibilità delle sezioni del tracker, scelti dall'utente.
enum YeSectionPrefs {
    static let orderKey = "ye.sections.order"
    static let hiddenKey = "ye.sections.hidden"

    /// Tutte le sezioni nell'ordine scelto (quelle nuove in fondo).
    static func ordered(_ orderRaw: String) -> [YeSection] {
        let order = orderRaw.split(separator: ",").map(String.init)
        let byKey = Dictionary(uniqueKeysWithValues: yeAllSections.map { ($0.key, $0) })
        var result = order.compactMap { byKey[$0] }
        result += yeAllSections.filter { !order.contains($0.key) }
        return result
    }

    static func hidden(_ hiddenRaw: String) -> Set<String> { Set(hiddenRaw.split(separator: ",").map(String.init)) }

    /// Le sezioni da mostrare nelle schede e nel menu, nell'ordine scelto.
    static func visible(order orderRaw: String, hidden hiddenRaw: String) -> [YeSection] {
        let hidden = hidden(hiddenRaw)
        let list = ordered(orderRaw).filter { !hidden.contains($0.key) }
        return list.isEmpty ? [yeSections[0]] : list
    }
}

/// Elenco modificabile delle sezioni: il cerchio mostra o nasconde, la maniglia riordina
/// (come la modifica della Libreria di Apple Music).
struct YeSectionsEditor: View {
    @AppStorage(YeSectionPrefs.orderKey) private var orderRaw = ""
    @AppStorage(YeSectionPrefs.hiddenKey) private var hiddenRaw = ""
    var counts: [String: Int] = [:]

    private var ordered: [YeSection] { YeSectionPrefs.ordered(orderRaw) }
    private var hidden: Set<String> { YeSectionPrefs.hidden(hiddenRaw) }

    var body: some View {
        List {
            Section {
                ForEach(ordered) { section in
                    let isHidden = hidden.contains(section.key)
                    Button {
                        toggle(section.key)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isHidden ? "circle" : "checkmark.circle.fill")
                                .font(.title3)
                                .foregroundStyle(isHidden ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                                .contentTransition(.symbolEffect(.replace))
                            Text(section.emoji)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(section.label).foregroundStyle(isHidden ? .secondary : .primary)
                                if let n = counts[section.key] {
                                    Text(section.kind == .tracks ? "\(n) brani" : "\(n) voci")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(isHidden ? Text("Nascosta") : Text("Visibile"))
                }
                .onMove(perform: move)
            } footer: {
                Text("Tocca il cerchio per mostrare o nascondere una sezione, trascina la maniglia per cambiarne l'ordine. Vale per le schede scorrevoli e per il menu delle sezioni.")
            }
            Section {
                Button("Ripristina l'ordine e mostra tutte") {
                    withAnimation(.smooth) { orderRaw = ""; hiddenRaw = "" }
                }
            }
        }
        .environment(\.editMode, .constant(.active))
    }

    private func toggle(_ key: String) {
        var set = hidden
        if set.contains(key) {
            set.remove(key)
        } else {
            // Almeno una sezione resta visibile.
            guard set.count < yeAllSections.count - 1 else { return }
            set.insert(key)
        }
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.smooth) { hiddenRaw = set.sorted().joined(separator: ",") }
    }

    private func move(from source: IndexSet, to destination: Int) {
        var keys = ordered.map(\.key)
        keys.move(fromOffsets: source, toOffset: destination)
        orderRaw = keys.joined(separator: ",")
    }
}

/// Pagina delle impostazioni con l'editor.
struct YeSectionsSettingsPage: View {
    @State private var model = TrackerModel.shared
    var body: some View {
        YeSectionsEditor(counts: model.counts)
            .navigationTitle("Sezioni del tracker")
            .navigationBarTitleDisplayMode(.inline)
    }
}
