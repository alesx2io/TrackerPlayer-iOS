import SwiftUI

/// Stato della scheda Tracker: sezione scelta, ere caricate, brano in preparazione.
@MainActor
@Observable
final class TrackerModel {
    static let shared = TrackerModel()

    enum Load { case loading, ready([YeEra], YeTab), failed(String) }

    var selected = "main"
    var loads: [String: Load] = [:]
    var counts: [String: Int] = [:]
    var lastUpdated: String?
    /// Cambia quando una sezione senza brani è stata riscaricata: la sua vista si rilegge.
    private(set) var extraVersion = 0
    /// File audio in preparazione (download in corso prima della riproduzione).
    var preparing: String?
    var errorMessage: String?
    /// Brano del tracker già trovato per un brano della libreria (la ricerca scorre migliaia di brani).
    @ObservationIgnored var infoCache: [String: (YeTrack, YeEra, YeTab, String)] = [:]
    /// Brani di ogni sezione già pronti per la vista Elenco e la ricerca (vedi YeSectionIndex).
    private(set) var indexes: [String: YeSectionIndex] = [:]
    @ObservationIgnored private var indexTasks: [String: Task<Void, Never>] = [:]
    /// L'ultimo tocco vince: una coda preparata prima non sostituisce quella chiesta dopo.
    @ObservationIgnored private var playRequest = 0

    private init() {}

    func start() {
        load(selected)
        Task {
            if let m = try? await YeTrackerRepository.shared.manifest() {
                counts = (m.tabs ?? [:]).compactMapValues(\.count)
                lastUpdated = m.lastUpdated
            }
        }
    }

    func select(_ key: String) {
        selected = key
        if yeSection(for: key).kind == .tracks { load(key) }
    }

    func load(_ key: String, force: Bool = false) {
        if yeSection(for: key).kind != .tracks {
            if force { Task { await refresh(key) } }
            return
        }
        if !force, let current = loads[key], case .ready = current { return }
        if loads[key] == nil { loads[key] = .loading }
        Task {
            do {
                let repo = YeTrackerRepository.shared
                let tab = force ? try await repo.refresh(key) : try await repo.tab(key) { fresh in
                    Task { @MainActor in
                        let eras = await repo.eras(for: key, tab: fresh)
                        TrackerModel.shared.publish(key, eras: eras, tab: fresh)
                    }
                }
                let eras = await repo.eras(for: key, tab: tab)
                publish(key, eras: eras, tab: tab)
            } catch {
                if case .ready = loads[key] { return }
                loads[key] = .failed(error.localizedDescription)
            }
        }
    }

    private func publish(_ key: String, eras: [YeEra], tab: YeTab) {
        YeMediaCache.shared.clear()
        loads[key] = .ready(eras, tab)
        // L'indice vecchio resta valido finché arriva quello nuovo. Si rifà anche se era ancora in
        // preparazione: chi lo aspetta non lo chiede una seconda volta.
        let wanted = indexes[key] != nil || indexTasks[key] != nil
        indexTasks[key]?.cancel()
        indexTasks[key] = nil
        if wanted { prepareIndex(key) }
    }

    /// Prepara l'indice della sezione fuori dal main, la prima volta che serve.
    func prepareIndex(_ key: String) {
        guard indexTasks[key] == nil, case .ready(let eras, let tab) = loads[key] else { return }
        indexTasks[key] = Task {
            let index = await Task.detached(priority: .userInitiated) { YeSectionIndex(eras: eras, tab: tab) }.value
            guard !Task.isCancelled else { return }
            indexes[key] = index
        }
    }

    /// Come `load(_:force: true)`, ma finisce quando la sezione è ricaricata: serve al
    /// "trascina per aggiornare", che tiene la rotella finché il lavoro non è finito.
    func refresh(_ key: String) async {
        let kind = yeSection(for: key).kind
        if kind != .tracks { return await refreshExtra(key, kind: kind) }
        do {
            let repo = YeTrackerRepository.shared
            let tab = try await repo.refresh(key)
            let eras = await repo.eras(for: key, tab: tab)
            publish(key, eras: eras, tab: tab)
        } catch {
            if case .ready = loads[key] { return }
            loads[key] = .failed(error.localizedDescription)
        }
    }

    /// Riscarica una sezione senza brani. Senza rete resta quello che si vede già.
    private func refreshExtra(_ key: String, kind: YeSectionKind) async {
        let repo = YeTrackerRepository.shared
        do {
            switch kind {
            case .art: _ = try await repo.extra(key, as: YeArtEntry.self, refresh: true)
            case .tracklists: _ = try await repo.extra(key, as: YeTracklistEntry.self, refresh: true)
            case .groupbuys: _ = try await repo.extra(key, as: YeGroupBuyEntry.self, refresh: true)
            case .samples: _ = try await repo.extra(key, as: YeSampleEntry.self, refresh: true)
            case .tracks: return
            }
            extraVersion += 1
        } catch {}
    }

    /// Riproduce `start` mettendo in coda tutti i brani riproducibili di `tracks` (di un'era).
    func play(_ tracks: [YeTrack], era: YeEra, tab: YeTab, start: YeTrack? = nil, shuffle: Bool = false) {
        play(tracks.map { ($0, era) }, tab: tab, start: start, shuffle: shuffle)
    }

    /// Come sopra, ma con brani di ere diverse (vista Elenco: tutta la sezione in coda).
    func play(_ pairs: [(YeTrack, YeEra)], tab: YeTab, start: YeTrack? = nil, shuffle: Bool = false) {
        let section = yeSection(for: selected).label
        playRequest += 1
        let request = playRequest
        preparing = start.flatMap { YeMediaCache.shared.files(of: $0, tab: tab).first { $0.kind == .audio }?.id }
        Task {
            defer { if request == playRequest { preparing = nil } }
            // I file di migliaia di brani (tutta la sezione) si ricavano fuori dal main.
            let (queueItems, startIndex) = await Task.detached(priority: .userInitiated) {
                var items: [YeTrackerLibrary.Item] = pairs.compactMap { track, era in
                    guard let file = track.audioFiles(tab.fileMap).first else { return nil }
                    return .init(track: track, era: era, file: file, section: section)
                }
                if shuffle { items.shuffle() }
                return (items, start.flatMap { s in items.firstIndex { $0.track == s } } ?? 0)
            }.value
            guard request == playRequest, !queueItems.isEmpty else { return }
            preparing = queueItems[startIndex].file.id
            do {
                let library = try await Task.detached(priority: .userInitiated) {
                    try await YeTrackerLibrary.tracks(for: queueItems, startIndex: startIndex)
                }.value
                guard request == playRequest, library.indices.contains(startIndex) else { return }
                await AppCoordinator.shared.playTrack(library[startIndex], queue: library)
            } catch {
                errorMessage = "Riproduzione non riuscita: \(error.localizedDescription)"
            }
        }
    }
}

extension Color {
    /// "#d7d2cf" -> Color
    init?(yeHex: String?) {
        guard var hex = yeHex?.trimmingCharacters(in: .whitespaces), hex.hasPrefix("#") else { return nil }
        hex.removeFirst()
        guard hex.count == 6, let v = UInt64(hex, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
