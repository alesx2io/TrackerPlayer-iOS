//
//  WidgetData.swift
//  Cosmos Music Player
//
//  Shared data models for widget communication
//

import Foundation
import ImageIO
import OSLog
import UIKit

// MARK: - App Group

/// Ye Player: il gruppo di app con cui app e widget si passano i dati.
///
/// Quando l'app viene ri-firmata per installarla (AltStore, SideStore, Sideloadly con un account
/// gratuito) il gruppo cambia nome, di solito con l'ID del team in fondo. Con il nome scritto nel
/// codice app e widget non trovavano più il contenitore comune e il widget restava vuoto. Qui il
/// nome si legge da quello che la firma ha davvero concesso.
enum YeAppGroup {
    static let defaultId = "group.app.yeplayer.ios"

    /// Il primo gruppo a cui si accede davvero. App e widget leggono la stessa lista nello stesso
    /// ordine (quella dell'app), quindi scelgono lo stesso.
    static let id: String = candidates.first { container($0) != nil } ?? defaultId

    static var containerURL: URL? { container(id) }

    private static func container(_ group: String) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    /// L'app che contiene questo processo: per il widget è due cartelle sopra (App.app/PlugIns/X.appex).
    /// Con i certificati aziendali il profilo spesso sta solo lì e non dentro il widget.
    private static let hostBundle: Bundle = {
        let url = Bundle.main.bundleURL
        guard url.pathExtension == "appex" else { return .main }
        return Bundle(url: url.deletingLastPathComponent().deletingLastPathComponent()) ?? .main
    }()

    private static let candidates: [String] = {
        var groups: [String] = []
        for bundle in [hostBundle, Bundle.main] {
            groups += bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
            groups += provisionedGroups(in: bundle)
        }
        groups.append(defaultId)
        var seen = Set<String>()
        return groups.filter { !$0.contains("*") && seen.insert($0).inserted }
    }()

    private static func provisionedGroups(in bundle: Bundle) -> [String] {
        let url = bundle.bundleURL.appendingPathComponent("embedded.mobileprovision")
        guard let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.upperBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any] else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }

    // MARK: Diagnosi (Impostazioni → Player → Widget)

    private static let heartbeatKey = "widget.heartbeat"
    private static let errorsKey = "widget.errors"
    private static let captureKey = "widget.capture"

    /// Il widget segna quando è partito e cosa ha trovato: se l'app non vede mai questo segno, il
    /// widget non parte oppure non raggiunge il gruppo.
    static func recordWidgetRun(_ kind: String, _ outcome: String) {
        guard let defaults = UserDefaults(suiteName: id) else { return }
        var runs = defaults.dictionary(forKey: heartbeatKey) as? [String: String] ?? [:]
        runs[kind] = "\(Date().formatted(date: .omitted, time: .standard)) \(outcome)"
        defaults.set(runs, forKey: heartbeatKey)
    }

    /// iOS disegna il widget dopo che ha ricevuto i dati, e se fallisce lo scrive solo nel log di questo
    /// processo, che sospende subito. Gli errori si rileggono quindi all'inizio dell'aggiornamento
    /// seguente ("Aggiorna i widget" ne fa due di fila) e si passano all'app.
    ///
    /// Solo se l'app l'ha chiesto negli ultimi 30 secondi: leggere il log costa secondi interi, e farlo
    /// a ogni aggiornamento ritardava tutti i widget in coda.
    static func captureWidgetErrors() {
        guard let defaults = UserDefaults(suiteName: id),
              abs(Date().timeIntervalSince1970 - defaults.double(forKey: captureKey)) < 30 else { return }
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            var seen = Set<String>(), lines: [String] = []
            for case let entry as OSLogEntryLog in try store.getEntries(at: store.position(date: Date().addingTimeInterval(-120)))
            where entry.level == .error || entry.level == .fault {
                let line = "[\(entry.subsystem):\(entry.category)] \(entry.composedMessage.prefix(300))"
                if seen.insert(line).inserted { lines.append(line) }
            }
            if !lines.isEmpty {
                defaults.set(Array(lines.suffix(12)), forKey: errorsKey)
            } else if defaults.object(forKey: errorsKey) == nil {
                defaults.set(["none"], forKey: errorsKey)
            }
        } catch {
            defaults.set(["log unreadable: \(error.localizedDescription)"], forKey: errorsKey)
        }
    }

    /// Azzera i resoconti e chiede ai widget di riferire gli errori per i prossimi 30 secondi.
    static func requestWidgetReports() {
        UserDefaults(suiteName: id)?.set(Date().timeIntervalSince1970, forKey: captureKey)
        UserDefaults(suiteName: id)?.removeObject(forKey: errorsKey)
        UserDefaults(suiteName: id)?.removeObject(forKey: heartbeatKey)
    }

    static var diagnostics: String {
        let defaults = UserDefaults(suiteName: id)
        let track = WidgetDataManager.shared.getCurrentTrack()?.title ?? "-"
        let cover = WidgetDataManager.shared.getArtwork().map { "\($0.count / 1024) KB" } ?? "none"
        let runs = (defaults?.dictionary(forKey: heartbeatKey) as? [String: String] ?? [:])
            .sorted { $0.key < $1.key }.map { "  \($0.key): \($0.value)" }
        let errors = defaults?.stringArray(forKey: errorsKey) ?? ["not reported yet"]
        return (["\(ProcessInfo.processInfo.operatingSystemVersionString) · \(Bundle.main.bundleIdentifier ?? "-")",
                 "group: \(id) (\(candidates.count))", "container: \(containerURL == nil ? "missing" : "ok")",
                 "saved song: \(track) · cover: \(cover)", "widget runs:"] + (runs.isEmpty ? ["  never"] : runs)
                + ["widget errors:"] + errors.map { "  \($0)" }).joined(separator: "\n")
    }
}

/// Immagini per i widget: iOS scarta l'intero widget (resta lo scheletro grigio) se un'immagine supera
/// circa un terzo dei pixel dello schermo, e le copertine del tracker sono spesso 1200×1200.
/// ImageIO le riduce senza decodificarle intere, perché il widget ha pochissima memoria.
enum YeWidgetImage {
    static let maxPixels = 560

    static func load(_ data: Data, maxPixels requested: Int = YeWidgetImage.maxPixels) -> UIImage? {
        var maxPixels = requested
        #if DEBUG
        // Prova della diagnosi: con questo file nel gruppo l'immagine resta troppo grande apposta.
        if let url = YeAppGroup.containerURL?.appendingPathComponent("ye_debug_big"), FileManager.default.fileExists(atPath: url.path) { maxPixels = 4000 }
        #endif
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixels,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

// MARK: - Widget Track Data
struct WidgetTrackData: Codable {
    let trackId: String
    let title: String
    let artist: String
    let isPlaying: Bool
    let lastUpdated: Date
    let backgroundColorHex: String
    
    init(trackId: String, title: String, artist: String, isPlaying: Bool, backgroundColorHex: String) {
        self.trackId = trackId
        self.title = title
        self.artist = artist
        self.isPlaying = isPlaying
        self.lastUpdated = Date()
        self.backgroundColorHex = backgroundColorHex
    }
}

// MARK: - Widget Data Manager
final class WidgetDataManager: @unchecked Sendable {
    static let shared = WidgetDataManager()
    
    private let userDefaults: UserDefaults?
    private let currentTrackKey = "widget.currentTrack"
    private let artworkFileName = "widget_artwork.jpg"

    /// Every write to the App Group container runs here, one at a time.
    ///
    /// Saves and clears are dispatched from independent detached tasks, so
    /// without this they could interleave inside `saveArtwork`/`clearArtwork`
    /// and leave the defaults describing one track while the shared image file
    /// held another's.
    private let writeQueue = DispatchQueue(label: "app.yeplayer.widget-write")
    /// The newest write that has been applied. Serialising alone is not enough:
    /// the two detached tasks can reach the queue in either order, so a stale
    /// save could still land after the clear that was meant to supersede it.
    /// Callers stamp their intent on the main actor, where the ordering is real.
    private var lastAppliedSequence: UInt64 = 0

    private init() {
        // Use App Group to share data between app and widget
        userDefaults = UserDefaults(suiteName: YeAppGroup.id)
    }

    /// Discards a write that a newer one has already superseded.
    /// `sequence == 0` means "unsequenced" and always applies - the widget
    /// extension and other one-off callers do not order their writes.
    private func shouldApply(_ sequence: UInt64) -> Bool {
        guard sequence != 0 else { return true }
        guard sequence > lastAppliedSequence else { return false }
        lastAppliedSequence = sequence
        return true
    }

    // MARK: - Track Data (without artwork to avoid 4MB limit)

    /// What to do with the shared artwork file on this save.
    ///
    /// `unchanged` exists because the overwhelmingly common widget update is a
    /// play/pause of the track that is already showing. Re-encoding and
    /// rewriting a multi-megabyte cover for those was pure cost - the image on
    /// disk is already the right one.
    enum ArtworkUpdate {
        case replace(Data)
        case clear
        case unchanged
    }

    /// - Parameter sequence: the caller's ordering stamp. Pass a value that
    ///   increases with the order the updates were *decided* in; a write older
    ///   than one already applied is dropped. Omit it when the write is not
    ///   racing anything.
    func saveCurrentTrack(
        _ data: WidgetTrackData,
        artwork: ArtworkUpdate = .clear,
        sequence: UInt64 = 0
    ) {
        writeQueue.sync {
            guard shouldApply(sequence) else {
                print("⏭️ Widget: Dropped a superseded track update - \(data.title)")
                return
            }

            guard let userDefaults = userDefaults else {
                print("⚠️ Widget: Failed to access shared UserDefaults")
                return
            }

            do {
                // Save track data to UserDefaults (small, < 1KB)
                let encoded = try JSONEncoder().encode(data)
                userDefaults.set(encoded, forKey: currentTrackKey)
                userDefaults.synchronize()
                print("✅ Widget: Saved track data - \(data.title) (\(encoded.count) bytes)")

                // Save artwork to shared file (can be > 4MB)
                switch artwork {
                case .replace(let artworkData):
                    saveArtwork(artworkData)
                case .clear:
                    clearArtwork()
                case .unchanged:
                    break
                }
            } catch {
                print("❌ Widget: Failed to encode track data - \(error)")
            }
        }
    }
    
    func getCurrentTrack() -> WidgetTrackData? {
        print("📱 Widget: Attempting to retrieve track data...")
        print("📱 Widget: Using suite: \(YeAppGroup.id)")
        
        guard let userDefaults = userDefaults else {
            print("⚠️ Widget: Failed to access shared UserDefaults - userDefaults is nil")
            return nil
        }
        
        guard let data = userDefaults.data(forKey: currentTrackKey) else {
            print("ℹ️ Widget: No track data found in UserDefaults for key: \(currentTrackKey)")
            print("ℹ️ Widget: Available keys: \(userDefaults.dictionaryRepresentation().keys)")
            return nil
        }
        
        print("📦 Widget: Found data, size: \(data.count) bytes")
        
        do {
            let decoded = try JSONDecoder().decode(WidgetTrackData.self, from: data)
            print("✅ Widget: Retrieved track data - \(decoded.title) by \(decoded.artist)")
            print("✅ Widget: Playing: \(decoded.isPlaying), Color: \(decoded.backgroundColorHex)")
            return decoded
        } catch {
            print("❌ Widget: Failed to decode track data - \(error)")
            print("❌ Widget: Data: \(String(data: data, encoding: .utf8) ?? "unable to decode")")
            return nil
        }
    }
    
    /// - Parameter sequence: see `saveCurrentTrack(_:artwork:sequence:)`. A
    ///   clear that an in-flight save would otherwise overwrite is exactly what
    ///   this ordering exists for.
    func clearCurrentTrack(sequence: UInt64 = 0) {
        writeQueue.sync {
            guard shouldApply(sequence) else {
                print("⏭️ Widget: Dropped a superseded clear")
                return
            }
            userDefaults?.removeObject(forKey: currentTrackKey)
            userDefaults?.synchronize()
            clearArtwork()
            print("🗑️ Widget: Cleared track data")
        }
    }
    
    // MARK: - Artwork File Storage (avoids 4MB UserDefaults limit)
    
    private func getSharedContainerURL() -> URL? {
        return YeAppGroup.containerURL
    }
    
    private func saveArtwork(_ data: Data) {
        guard let containerURL = getSharedContainerURL() else {
            print("⚠️ Widget: Failed to get shared container URL")
            return
        }
        
        let fileURL = containerURL.appendingPathComponent(artworkFileName)
        
        do {
            try data.write(to: fileURL, options: .atomic)
            print("✅ Widget: Saved artwork to file (\(data.count) bytes)")
        } catch {
            print("❌ Widget: Failed to save artwork - \(error)")
        }
    }
    
    public func getArtwork() -> Data? {
        guard let containerURL = getSharedContainerURL() else {
            print("⚠️ Widget: Failed to get shared container URL")
            return nil
        }
        
        let fileURL = containerURL.appendingPathComponent(artworkFileName)
        
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            print("ℹ️ Widget: No artwork file found")
            return nil
        }
        
        do {
            let data = try Data(contentsOf: fileURL)
            print("✅ Widget: Loaded artwork from file (\(data.count) bytes)")
            return data
        } catch {
            print("❌ Widget: Failed to load artwork - \(error)")
            return nil
        }
    }
    
    private func clearArtwork() {
        guard let containerURL = getSharedContainerURL() else { return }
        
        let fileURL = containerURL.appendingPathComponent(artworkFileName)
        
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try? FileManager.default.removeItem(at: fileURL)
            print("🗑️ Widget: Cleared artwork file")
        }
    }
}

// MARK: - Widget Playlist Data
public struct WidgetPlaylistData: Codable {
    public let id: String
    public let name: String
    public let trackCount: Int
    public let colorHex: String
    public let artworkPaths: [String] // Filenames of artwork files in shared container
    public let customCoverImagePath: String? // Custom user-selected cover image

    public init(id: String, name: String, trackCount: Int, colorHex: String, artworkPaths: [String], customCoverImagePath: String? = nil) {
        self.id = id
        self.name = name
        self.trackCount = trackCount
        self.colorHex = colorHex
        self.artworkPaths = artworkPaths
        self.customCoverImagePath = customCoverImagePath
    }
}

// MARK: - Playlist Data Manager
public final class PlaylistDataManager: @unchecked Sendable {
    public static let shared = PlaylistDataManager()

    private let userDefaults: UserDefaults?
    private let playlistsKey = "widget.playlists"

    private init() {
        userDefaults = UserDefaults(suiteName: YeAppGroup.id)
    }

    public func savePlaylists(_ playlists: [WidgetPlaylistData]) {
        guard let userDefaults = userDefaults else {
            print("⚠️ Widget: Failed to access shared UserDefaults for playlists")
            return
        }

        do {
            let encoded = try JSONEncoder().encode(playlists)
            userDefaults.set(encoded, forKey: playlistsKey)
            userDefaults.synchronize()
            print("✅ Widget: Saved \(playlists.count) playlists")
        } catch {
            print("❌ Widget: Failed to encode playlists - \(error)")
        }
    }

    public func getPlaylists() -> [WidgetPlaylistData] {
        guard let userDefaults = userDefaults else {
            print("⚠️ Widget: Failed to access shared UserDefaults for playlists")
            return []
        }

        guard let data = userDefaults.data(forKey: playlistsKey) else {
            print("ℹ️ Widget: No playlist data found")
            return []
        }

        do {
            let decoded = try JSONDecoder().decode([WidgetPlaylistData].self, from: data)
            print("✅ Widget: Retrieved \(decoded.count) playlists")
            return decoded
        } catch {
            print("❌ Widget: Failed to decode playlists - \(error)")
            return []
        }
    }

    public func clearPlaylists() {
        userDefaults?.removeObject(forKey: playlistsKey)
        userDefaults?.synchronize()
        print("🗑️ Widget: Cleared playlists")
    }
}

