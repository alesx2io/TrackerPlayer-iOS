import SwiftUI

/// Ye Player: ricerca dentro una "cartella" (album del tracker, playlist, brani piaciuti, download)
/// con la barra di ricerca di sistema. Ogni tipo si può nascondere in Impostazioni → Ricerca.
enum YeSearchPlace: String, CaseIterable, Identifiable {
    case era, playlist, favorites, downloads
    var id: String { rawValue }

    var prefKey: String { "ye.search.\(rawValue)" }

    var title: LocalizedStringKey {
        switch self {
        case .era: "Ricerca negli album (Tracker)"
        case .playlist: "Ricerca nelle playlist"
        case .favorites: "Ricerca nei brani piaciuti"
        case .downloads: "Ricerca nei download"
        }
    }
}

extension View {
    /// Il campo di ricerca di sistema (come nel resto dell'app), se per questa cartella è attivo.
    func yeFolderSearchField(_ place: YeSearchPlace?, _ state: LibrarySearchState, prompt: String) -> some View {
        modifier(YeFolderSearchModifier(place: place, state: state, prompt: prompt))
    }
}

private struct YeFolderSearchModifier: ViewModifier {
    let place: YeSearchPlace?
    @ObservedObject var state: LibrarySearchState
    let prompt: String
    @AppStorage private var enabled: Bool

    /// place nil = elenco senza opzione (la ricerca c'è sempre).
    init(place: YeSearchPlace?, state: LibrarySearchState, prompt: String) {
        self.place = place
        self.state = state
        self.prompt = prompt
        self._enabled = AppStorage(wrappedValue: true, place?.prefKey ?? "ye.search.always")
    }

    func body(content: Content) -> some View {
        if enabled {
            content
                .librarySearchField(state, prompt: prompt)
                // Ye Player: i filtri (come su Android) sotto la barra di ricerca mentre si cerca.
                .safeAreaInset(edge: .top, spacing: 0) {
                    if state.isPresented || state.yeFilter.isActive {
                        YeSearchFilterChips(filter: $state.yeFilter, showSections: place != .era)
                            .padding(.vertical, 6)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .animation(.snappy(duration: 0.25), value: state.isPresented)
        } else {
            content.onAppear { state.text = ""; state.isPresented = false }
        }
    }
}

/// La lente nella barra in alto, nascosta se la ricerca in questa cartella è disattivata.
struct YeFolderSearchButton: View {
    let place: YeSearchPlace?
    @ObservedObject var state: LibrarySearchState
    @AppStorage private var enabled: Bool

    init(place: YeSearchPlace?, state: LibrarySearchState) {
        self.place = place
        self.state = state
        self._enabled = AppStorage(wrappedValue: true, place?.prefKey ?? "ye.search.always")
    }

    var body: some View {
        if enabled { LibrarySearchButton(state: state) }
    }
}

/// Confronto senza maiuscole e accenti: "beyonce" trova "Beyoncé".
func yeMatches(_ query: String, _ fields: String?...) -> Bool {
    let q = query.trimmingCharacters(in: .whitespaces)
    guard !q.isEmpty else { return true }
    return fields.contains { field in
        guard let field else { return false }
        return field.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}

/// Gli interruttori per mostrare o nascondere la ricerca in ogni tipo di cartella.
struct YeFolderSearchSettings: View {
    var body: some View {
        ForEach(YeSearchPlace.allCases) { place in
            YeFolderSearchToggle(place: place)
        }
    }
}

private struct YeFolderSearchToggle: View {
    let place: YeSearchPlace
    @AppStorage private var enabled: Bool

    init(place: YeSearchPlace) {
        self.place = place
        self._enabled = AppStorage(wrappedValue: true, place.prefKey)
    }

    var body: some View {
        Toggle(place.title, isOn: $enabled)
    }
}
