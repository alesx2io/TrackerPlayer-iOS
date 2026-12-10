import Foundation

extension YeOffline {
    /// Un brano scaricato: titolo, era e sezione ricavati dal percorso
    /// (Ye Player/<Sezione>/<Era>/<Titolo>.<ext>).
    struct Entry: Identifiable, Hashable {
        let id: String
        let title: String
        let era: String
        let section: String
    }

    nonisolated static var entries: [Entry] {
        state.withLock { $0 }.map { id, relative in
            let parts = relative.split(separator: "/").map(String.init)
            let file = parts.last ?? relative
            let title = (file as NSString).deletingPathExtension
            return Entry(
                id: id,
                title: title,
                era: parts.count >= 3 ? parts[parts.count - 2] : "",
                section: parts.count >= 4 ? parts[parts.count - 3] : ""
            )
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
}
