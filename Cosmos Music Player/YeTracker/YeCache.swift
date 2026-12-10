import SwiftUI

/// Le cache di Ye Player, con la loro dimensione e un pulsante per svuotarle
/// (su iOS non si possono svuotare dalle Impostazioni di sistema).
enum YeCacheKind: String, CaseIterable, Identifiable {
    case thumbnails, images, trackerData, streaming, covers
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .thumbnails: return "Miniature"
        case .images: return "Immagini originali"
        case .trackerData: return "Dati del tracker"
        case .streaming: return "Brani ascoltati in streaming"
        case .covers: return "Copertine delle ere"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .thumbnails: return "Copertine già ridotte, per un avvio veloce"
        case .images: return "Immagini scaricate da Art e dal tracker"
        case .trackerData: return "Sezioni del tracker salvate per aprirle subito"
        case .streaming: return "Brani scaricati per ascoltarli (non i download offline)"
        case .covers: return "Copertine usate da libreria e player"
        }
    }

    var symbol: String {
        switch self {
        case .thumbnails: return "square.grid.3x3"
        case .images: return "photo.on.rectangle"
        case .trackerData: return "opticaldisc"
        case .streaming: return "waveform"
        case .covers: return "square.stack"
        }
    }

    var directory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("YeTracker", isDirectory: true)
        switch self {
        case .thumbnails: return base.appendingPathComponent("thumbs", isDirectory: true)
        case .images: return base.appendingPathComponent("images", isDirectory: true)
        case .trackerData: return base.appendingPathComponent("http", isDirectory: true)
        case .streaming: return base.appendingPathComponent("audio", isDirectory: true)
        case .covers: return base.appendingPathComponent("covers", isDirectory: true)
        }
    }

    nonisolated static func size(of dir: URL) -> Int64 {
        guard let items = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in items {
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        return total
    }

    /// Svuota la cartella (ricreandola vuota). Il brano in riproduzione non viene toccato.
    @MainActor func clear() {
        let fm = FileManager.default
        let keep = PlayerEngine.shared.currentTrack.map { DatabaseManager.localFileURL(forStoredPath: $0.path).lastPathComponent }
        if let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for file in files where !(self == .streaming && file.lastPathComponent == keep) {
                try? fm.removeItem(at: file)
            }
        }
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        if self == .thumbnails || self == .images { Task { await YeImageLoader.shared.clearMemory() } }
        if self == .trackerData {
            URLCache.shared.removeAllCachedResponses()
            // Anche le copie permanenti delle sezioni (si riscaricano alla prossima apertura).
            try? fm.removeItem(at: YeTrackerRepository.savedDirectory)
            try? fm.createDirectory(at: YeTrackerRepository.savedDirectory, withIntermediateDirectories: true)
        }
    }
}

struct YeCacheSettingsPage: View {
    @State private var sizes: [YeCacheKind: Int64] = [:]
    @State private var confirmAll = false

    private var total: Int64 { sizes.values.reduce(0, +) }

    var body: some View {
        Form {
            Section {
                LabeledContent("Totale", value: ByteCountFormatter.string(fromByteCount: total, countStyle: .file))
                Button("Svuota tutta la cache", role: .destructive) { confirmAll = true }
                    .disabled(total == 0)
                    .confirmationDialog("Svuotare tutta la cache?", isPresented: $confirmAll, titleVisibility: .visible) {
                        Button("Svuota", role: .destructive) {
                            for kind in YeCacheKind.allCases { kind.clear() }
                            refresh()
                        }
                    }
            } footer: {
                Text("La cache rende l'app più veloce: si ricrea da sola quando serve. I brani scaricati per l'ascolto offline non vengono toccati.")
            }
            Section {
                ForEach(YeCacheKind.allCases) { kind in
                    HStack(spacing: 12) {
                        Image(systemName: kind.symbol).frame(width: 26).foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.title)
                            Text(kind.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: sizes[kind] ?? 0, countStyle: .file))
                            .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        Button("Svuota", role: .destructive) { kind.clear(); refresh() }
                    }
                    .contextMenu {
                        Button("Svuota", systemImage: "trash", role: .destructive) { kind.clear(); refresh() }
                    }
                }
            } header: {
                Text("Dettaglio")
            } footer: {
                Text("Scorri una voce verso sinistra per svuotarla.")
            }
        }
        .navigationTitle("Spazio e cache")
        .navigationBarTitleDisplayMode(.inline)
        .task { refresh() }
    }

    private func refresh() {
        Task.detached(priority: .userInitiated) {
            var result: [YeCacheKind: Int64] = [:]
            for kind in YeCacheKind.allCases { result[kind] = YeCacheKind.size(of: kind.directory) }
            // I dati del tracker comprendono anche le copie permanenti delle sezioni.
            result[.trackerData, default: 0] += YeCacheKind.size(of: YeTrackerRepository.savedDirectory)
            await MainActor.run { withAnimation(.smooth) { sizes = result } }
        }
    }
}
