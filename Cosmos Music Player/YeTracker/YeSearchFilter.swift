import SwiftUI

/// Ye Player: filtri delle ricerche per i brani del tracker, come su Android: scaricati, sezioni,
/// tipo (OG File, Full, Tagged…) e qualità. Dentro un gruppo basta una delle voci scelte (Best Of
/// *o* Special), fra gruppi diversi servono tutte (Best Of *e* Full). Si usano nella ricerca
/// generale e in quella dentro album, era, playlist, brani piaciuti e download.
struct YeSearchFilter: Equatable {
    var downloaded = false
    var sections: Set<String> = []
    var types: Set<String> = []
    var qualities: Set<String> = []

    var isActive: Bool { downloaded || !sections.isEmpty || !types.isEmpty || !qualities.isEmpty }
    /// Sezioni, tipo e qualità si ricavano dalle sezioni del tracker caricate.
    var needsTrackerData: Bool { !sections.isEmpty || !types.isEmpty || !qualities.isEmpty }

    static let typeOrder = ["OG File", "Full", "Tagged", "Partial", "Snippet", "Stem Bounce", "Beat Only"]
    static let qualityOrder = ["Lossless", "CD Quality", "High Quality", "Low Quality", "Recording"]

    /// Un brano della libreria.
    @MainActor func matches(_ track: Track) -> Bool {
        let fileId = track.stableId.hasPrefix("yetracker:") ? String(track.stableId.dropFirst("yetracker:".count)) : nil
        return matches(fileId: fileId, extraSections: track.genre.map { [$0] } ?? [])
    }

    /// Un brano del tracker (nella pagina di un'era o di un album).
    @MainActor func matches(_ track: YeTrack, files: [String: YeFile], section: String) -> Bool {
        let fileIds = track.audioFiles(files).map(\.id)
        guard !fileIds.isEmpty else { return !isActive }
        if !types.isEmpty, !types.contains(track.availableLength ?? track.releaseType ?? "") { return false }
        if !qualities.isEmpty, !qualities.contains(track.quality ?? "") { return false }
        var lite = self
        lite.types = []; lite.qualities = []
        return fileIds.contains { lite.matches(fileId: $0, extraSections: [section]) }
    }

    /// Un file del tracker per id (es. un download).
    @MainActor func matches(fileId: String?, extraSections: Set<String> = []) -> Bool {
        if downloaded {
            guard let fileId, YeDownloadCenter.shared.state(fileId) == .downloaded else { return false }
        }
        guard needsTrackerData else { return true }
        guard let fileId else { return false }
        let tag = YeTrackTagIndex.tags()[fileId]
        if !sections.isEmpty {
            let trackSections = (tag?.sections ?? []).union(extraSections)
            guard !trackSections.isDisjoint(with: sections) else { return false }
        }
        if !types.isEmpty {
            guard let type = tag?.type, types.contains(type) else { return false }
        }
        if !qualities.isEmpty {
            guard let quality = tag?.quality, qualities.contains(quality) else { return false }
        }
        return true
    }
}

/// Tipo, qualità e sezioni di ogni file del tracker, letti dalle sezioni caricate. I brani in
/// libreria non hanno questi dati: si ricostruiscono qui e si aggiornano quando si carica una sezione.
@MainActor
enum YeTrackTagIndex {
    struct Tag {
        var type: String?
        var quality: String?
        var sections: Set<String>
    }

    private static var cache: [String: Tag] = [:]
    private static var builtFor: Set<String> = []

    /// Legge `TrackerModel.loads`, quindi una vista che la usa si aggiorna quando arrivano le sezioni.
    static func tags() -> [String: Tag] {
        var ready: [(String, [YeEra], YeTab)] = []
        for (key, load) in TrackerModel.shared.loads {
            if case .ready(let eras, let tab) = load { ready.append((key, eras, tab)) }
        }
        let keys = Set(ready.map(\.0))
        guard keys != builtFor else { return cache }
        var index: [String: Tag] = [:]
        for (key, eras, tab) in ready {
            let label = yeSection(for: key).label
            for era in eras {
                for track in era.allTracks {
                    for file in track.audioFiles(tab.fileMap) {
                        var tag = index[file.id] ?? Tag(type: track.availableLength ?? track.releaseType, quality: track.quality, sections: [])
                        tag.sections.insert(label)
                        index[file.id] = tag
                    }
                }
            }
        }
        cache = index
        builtFor = keys
        return index
    }

    /// Carica (dalla copia salvata, se c'è) tutte le sezioni con brani, per avere tutti i dati.
    static func loadAllSections() {
        for section in yeSections where section.kind == .tracks {
            TrackerModel.shared.load(section.key)
        }
    }

    /// true finché qualche sezione con brani si sta ancora caricando.
    static var isLoading: Bool {
        yeSections.contains { section in
            guard section.kind == .tracks, let load = TrackerModel.shared.loads[section.key] else { return false }
            if case .loading = load { return true }
            return false
        }
    }
}

/// Le due file di filtri, come su Android: Scaricati e sezioni, poi tipo e qualità.
/// `showSections: false` dove la sezione è già quella della pagina (dentro un'era del tracker).
struct YeSearchFilterChips: View {
    @Binding var filter: YeSearchFilter
    var showSections = true
    @ObservedObject private var theme = ThemeStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.s) {
            ShelfScrollView {
                HStack(spacing: Design.Spacing.s) {
                    chip(title: String(localized: "Scaricati"), systemImage: "arrow.down.circle", isOn: filter.downloaded) {
                        filter.downloaded.toggle()
                    }
                    if showSections {
                        ForEach(yeSections.filter { $0.kind == .tracks }, id: \.key) { section in
                            chip(title: "\(section.emoji) \(section.label)", systemImage: nil, isOn: filter.sections.contains(section.label)) {
                                filter.sections.formSymmetricDifference([section.label])
                            }
                        }
                    }
                    if !showSections {
                        typeAndQualityChips
                    }
                }
                .pagePadding()
            }
            .clipsShelfSides()
            if showSections {
                ShelfScrollView {
                    HStack(spacing: Design.Spacing.s) { typeAndQualityChips }
                        .pagePadding()
                }
                .clipsShelfSides()
            }
            if showSections && filter.needsTrackerData && YeTrackTagIndex.isLoading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Carico le sezioni del tracker…").font(.caption).foregroundStyle(.secondary)
                }
                .pagePadding()
            }
        }
        .onChange(of: filter.needsTrackerData) { _, needs in
            // Dentro un'era tipo e qualità sono già nei brani mostrati: niente da caricare.
            if needs, showSections { YeTrackTagIndex.loadAllSections() }
        }
    }

    @ViewBuilder
    private var typeAndQualityChips: some View {
        ForEach(YeSearchFilter.typeOrder, id: \.self) { type in
            chip(title: type, systemImage: nil, isOn: filter.types.contains(type)) {
                filter.types.formSymmetricDifference([type])
            }
        }
        ForEach(YeSearchFilter.qualityOrder, id: \.self) { quality in
            chip(title: quality, systemImage: nil, isOn: filter.qualities.contains(quality)) {
                filter.qualities.formSymmetricDifference([quality])
            }
        }
    }

    private func chip(title: String, systemImage: String?, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.25)) { action() }
        } label: {
            HStack(spacing: 5) {
                if isOn { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                else if let systemImage { Image(systemName: systemImage).font(.caption.weight(.semibold)) }
                Text(title)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .padding(.horizontal, Design.Spacing.m)
            .frame(minHeight: 30)
            .background(isOn ? theme.accent : SurfaceColor.control, in: Capsule())
            .overlay(Capsule().strokeBorder(Color(.separator).opacity(isOn ? 0 : 0.5), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}
