import Foundation
import Observation
import os

/// Elenco dei brani scaricati per l'ascolto offline: file id -> percorso relativo a Documenti.
///
/// I file stanno in Documenti/Ye Player/<Sezione>/<Era>/<Titolo>.<ext>, con i nomi del tracker,
/// così si vedono anche nell'app File. Letto in modo sincrono dal database (percorso dei brani),
/// quindi è protetto da un lock invece che da un actor.
enum YeOffline {
    nonisolated static let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    nonisolated static let root = documents.appendingPathComponent("Ye Player", isDirectory: true)

    nonisolated private static let registryURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YeTracker", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("offline.json")
    }()

    nonisolated static let state = OSAllocatedUnfairLock<[String: String]>(initialState: {
        guard let data = try? Data(contentsOf: registryURL),
              let saved = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        // Solo i file che esistono ancora (l'utente può cancellarli dall'app File).
        return saved.filter { FileManager.default.fileExists(atPath: documents.appendingPathComponent($0.value).path) }
    }())

    nonisolated static func url(for id: String) -> URL? {
        state.withLock { $0[id] }.map { documents.appendingPathComponent($0) }
    }

    nonisolated static func isDownloaded(_ id: String) -> Bool { url(for: id) != nil }

    nonisolated static var ids: Set<String> { state.withLock { Set($0.keys) } }

    nonisolated static func set(_ id: String, relativePath: String?) {
        let snapshot = state.withLock { dict -> [String: String] in
            dict[id] = relativePath
            return dict
        }
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: registryURL, options: .atomic)
        }
    }

    /// Nome valido per file e cartelle, mantenendo emoji e lettere accentate.
    nonisolated static func safeName(_ value: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let cleaned = value.unicodeScalars.map { bad.contains($0) ? "_" : String($0) }.joined()
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return String(cleaned.prefix(120))
    }
}

/// Scaricamenti in corso e completati, osservabili dalle viste (badge, progresso, pulsanti).
@MainActor
@Observable
final class YeDownloadCenter {
    static let shared = YeDownloadCenter()

    enum State: Equatable {
        case none
        case downloading(Double)
        case downloaded
        case failed
    }

    private(set) var downloaded: Set<String> = YeOffline.ids
    private(set) var progress: [String: Double] = [:]
    private(set) var failed: Set<String> = []
    private var tasks: [String: Task<Void, Never>] = [:]

    /// Lo stato di un solo brano. Ogni riga osserva il suo: con un dizionario unico l'avanzamento
    /// di un download ridisegnava tutte le righe visibili, più volte al secondo.
    @MainActor
    @Observable
    final class Item {
        fileprivate(set) var state: State
        init(_ state: State) { self.state = state }
    }
    @ObservationIgnored private var items: [String: Item] = [:]

    private init() {}

    func state(_ id: String) -> State {
        if let item = items[id] { return item.state }
        let item = Item(currentState(id))
        items[id] = item
        return item.state
    }

    private func currentState(_ id: String) -> State {
        if downloaded.contains(id) { return .downloaded }
        if let p = progress[id] { return .downloading(p) }
        if failed.contains(id) { return .failed }
        return .none
    }

    /// Da chiamare dopo ogni modifica a `downloaded`, `progress` o `failed`.
    private func publish(_ id: String) {
        guard let item = items[id] else { return }
        let state = currentState(id)
        if item.state != state { item.state = state }
    }

    /// true per i brani della libreria che vengono dal tracker e sono scaricati.
    func isDownloaded(stableId: String) -> Bool {
        guard stableId.hasPrefix("yetracker:") else { return false }
        return downloaded.contains(String(stableId.dropFirst("yetracker:".count)))
    }

    var totalBytes: Int64 {
        downloaded.compactMap(YeOffline.url(for:)).reduce(0) { sum, url in
            sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    func download(file: YeMediaFile, track: YeTrack, era: YeEra, section: String) {
        guard state(file.id) != .downloaded, tasks[file.id] == nil else { return }
        failed.remove(file.id)
        progress[file.id] = 0
        publish(file.id)
        Task { await YeTrackerStore.shared.register([file]) }
        let folder = [section, era.name].map(YeOffline.safeName).filter { !$0.isEmpty }.joined(separator: "/")
        let title = YeOffline.safeName(track.name.raw ?? track.title)
        let name = "\(title.isEmpty ? file.id : title).\(file.fileExtension)"
        let cached = YeTrackerStore.localURL(for: file)
        let id = file.id
        tasks[id] = Task { [weak self] in
            do {
                let relative = try await Self.fetch(file: file, cached: cached, folder: folder, name: name) { value in
                    Task { @MainActor in
                        // Mezzo punto percentuale alla volta: l'anello non mostra di più.
                        guard let self, let old = self.progress[id], value - old >= 0.005 || value >= 1 else { return }
                        self.progress[id] = value
                        self.publish(id)
                    }
                }
                YeOffline.set(id, relativePath: relative)
                self?.downloaded.insert(id)
            } catch is CancellationError {
            } catch {
                self?.failed.insert(id)
            }
            self?.progress[id] = nil
            self?.tasks[id] = nil
            self?.publish(id)
        }
    }

    /// Scarica il brano del tracker in riproduzione (pulsante del player).
    func downloadCurrentTrack() {
        guard let track = PlayerEngine.shared.currentTrack, track.stableId.hasPrefix("yetracker:") else { return }
        let id = String(track.stableId.dropFirst("yetracker:".count))
        let ext = (track.path as NSString).pathExtension.isEmpty ? "mp3" : (track.path as NSString).pathExtension
        let albumName = track.albumId.flatMap { id in try? DatabaseManager.shared.read { db in try Album.fetchOne(db, key: id) } }?.title
        Task {
            guard let remote = await YeTrackerStore.shared.remoteURL(for: id) else { return }
            let file = YeMediaFile(id: id, url: remote, fileName: "\(id).\(ext)", mime: "", size: 0, kind: .audio)
            let yeTrack = YeTrack(name: YeTrackName(raw: track.title, title: track.title))
            download(file: file, track: yeTrack, era: YeEra(name: albumName ?? "Ye Player"), section: track.genre ?? "Tracker")
        }
    }

    func cancel(_ id: String) {
        tasks[id]?.cancel()
        tasks[id] = nil
        progress[id] = nil
        publish(id)
    }

    func remove(_ id: String) {
        cancel(id)
        if let url = YeOffline.url(for: id) {
            try? FileManager.default.removeItem(at: url)
            // Cartelle rimaste vuote.
            var dir = url.deletingLastPathComponent()
            while dir.path.hasPrefix(YeOffline.root.path), dir != YeOffline.root,
                  (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.isEmpty == true {
                try? FileManager.default.removeItem(at: dir)
                dir = dir.deletingLastPathComponent()
            }
        }
        YeOffline.set(id, relativePath: nil)
        downloaded.remove(id)
        publish(id)
    }

    func removeAll() {
        for id in downloaded { remove(id) }
    }

    /// Scarica (o copia dalla cache di riproduzione) e restituisce il percorso relativo a Documenti.
    nonisolated private static func fetch(
        file: YeMediaFile, cached: URL, folder: String, name: String,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> String {
        let fm = FileManager.default
        let dir = YeOffline.root.appendingPathComponent(folder, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var target = dir.appendingPathComponent(name)
        var n = 2
        while fm.fileExists(atPath: target.path) {
            let base = (name as NSString).deletingPathExtension
            target = dir.appendingPathComponent("\(base) (\(n)).\(file.fileExtension)")
            n += 1
        }
        if fm.fileExists(atPath: cached.path) {
            try fm.copyItem(at: cached, to: target)
            onProgress(1)
        } else {
            let delegate = ProgressDelegate(onProgress)
            // "Solo con il Wi-Fi": senza Wi-Fi il download aspetta invece di fallire.
            let wifiOnly = UserDefaults.standard.bool(forKey: YePrefs.downloadsWifiOnly)
            var request = URLRequest(url: file.url)
            request.allowsCellularAccess = !wifiOnly
            let (temp, response) = try await (wifiOnly ? waitingSession : .shared).download(for: request, delegate: delegate)
            try Task.checkCancellation()
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            try fm.moveItem(at: temp, to: target)
        }
        return String(target.path.dropFirst(YeOffline.documents.path.count + 1))
    }

    nonisolated private static let waitingSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = true
        return URLSession(configuration: configuration)
    }()

    private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let onProgress: @Sendable (Double) -> Void
        init(_ onProgress: @escaping @Sendable (Double) -> Void) { self.onProgress = onProgress }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            guard totalBytesExpectedToWrite > 0 else { return }
            onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }
}

import SwiftUI

extension View {
    /// Il badge ⬇︎ accanto al titolo dei brani del tracker scaricati (libreria, ricerca, playlist).
    func yeDownloadBadge(stableId: String) -> some View { modifier(YeDownloadBadge(stableId: stableId)) }
}

struct YeDownloadBadge: ViewModifier {
    var stableId: String
    @State private var center = YeDownloadCenter.shared

    func body(content: Content) -> some View {
        if center.isDownloaded(stableId: stableId) {
            HStack(spacing: 5) {
                content
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Scaricato")
            }
        } else {
            content
        }
    }
}
