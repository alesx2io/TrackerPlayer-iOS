import Foundation

// MARK: - API di yetracker.cc
//
// I dati vengono da https://yetracker.cc/api (generata dal foglio Google di yetracker.net).
// Stessa struttura usata dalla versione Android di Ye Player. Tutti i campi sono opzionali:
// il foglio cambia spesso e un campo mancante non deve rompere la decodifica.

struct YeManifest: Decodable, Sendable {
    var lastUpdated: String?
    var tabs: [String: YeTabSummary]?
}

struct YeTabSummary: Decodable, Sendable {
    var count: Int?
}

struct YeTab: Decodable, Sendable {
    var eras: [YeEra]?
    var files: [String: YeFile]?

    var allEras: [YeEra] { eras ?? [] }
    var fileMap: [String: YeFile] { files ?? [:] }
}

struct YeEra: Decodable, Sendable, Hashable, Identifiable {
    var name: String
    var aka: [String]?
    var timeline: String?
    var description: String?
    var statsRaw: String?
    var coverArt: String?
    var color: String?
    var textColor: String?
    var tracks: [YeTrack]?

    var id: String { name }
    var allTracks: [YeTrack] { tracks ?? [] }

    enum CodingKeys: String, CodingKey {
        case name, aka, timeline, description, color, tracks
        case statsRaw = "stats_raw", coverArt = "cover_art", textColor = "text_color"
    }

    /// "40 Full\n0 Tagged\n4 Partial" -> "40 Full · 4 Partial"
    func statsSummary(max: Int = 3) -> String {
        (statsRaw ?? "").split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("0 ") && !$0.contains("Unavailable") }
            .prefix(max)
            .joined(separator: " · ")
    }
}

struct YeTrackName: Decodable, Sendable, Hashable {
    var raw: String?
    var title: String?
    var credits: [String]?
    var altTitles: [String]?

    enum CodingKeys: String, CodingKey {
        case raw, title, credits
        case altTitles = "alt_titles"
    }
}

struct YeNoteSegment: Decodable, Sendable, Hashable {
    var text: String?
    var href: String?
    var color: String?
}

struct YeTrack: Decodable, Sendable, Hashable {
    var name: YeTrackName
    var notes: String?
    var notesSegments: [YeNoteSegment]?
    var trackLength: String?
    var fileDate: String?
    var leakDate: String?
    var releaseDate: String?
    var availableLength: String?
    var quality: String?
    var releaseType: String?
    var bpm: String?
    var subsection: String?
    var ogFilename: String?
    /// Era d'origine nelle sezioni trasversali (Best Of, Released...).
    var era: String?
    var links: [String]?

    enum CodingKeys: String, CodingKey {
        case name, notes, quality, bpm, subsection, era, links
        case notesSegments = "notes_segments", trackLength = "track_length", fileDate = "file_date"
        case leakDate = "leak_date", releaseDate = "release_date", availableLength = "available_length"
        case releaseType = "release_type", ogFilename = "og_filename"
    }

    var title: String { name.title ?? name.raw ?? "Senza titolo" }
    var credits: String? { name.credits?.first }
    var allLinks: [String] { links ?? [] }
}

/// Voce della mappa `files`: id del file su imgur.gg -> metadati.
struct YeFile: Decodable, Sendable, Hashable {
    var s: Int64?
    var t: String?
    var n: String?
    var h: String?

    var size: Int64 { s ?? 0 }
    var mime: String { t ?? "" }
    var name: String { n ?? "" }
}

// MARK: - File multimediali dei brani

enum YeMediaKind: Sendable { case audio, video, image, other }

struct YeMediaFile: Sendable, Hashable, Identifiable {
    var id: String
    var url: URL
    var fileName: String
    var mime: String
    var size: Int64
    var kind: YeMediaKind

    /// Estensione per il file in cache (gli AIFF arrivano convertiti in WAV).
    var fileExtension: String {
        if mime.contains("aiff") { return "wav" }
        let ext = (fileName as NSString).pathExtension.lowercased()
        return ext.isEmpty ? "mp3" : ext
    }
}

extension YeFile {
    var isAudio: Bool {
        mime.hasPrefix("audio/") ||
            (mime == "video/mp4" && ["m4a", "aac"].contains((name as NSString).pathExtension.lowercased()))
    }

    /// Stessa logica di yetracker.cc: `https://{b|i}.imgur.gg/<id>-<nome>`, gli AIFF passano
    /// dal convertitore `https://a.yetracker.cc/wav/<id>`.
    func streamURL(id: String) -> URL? {
        if mime.localizedCaseInsensitiveContains("aiff") {
            return URL(string: "https://a.yetracker.cc/wav/\(id)")
        }
        let sub = h == "b" ? "b" : "i"
        let cleaned = name.replacingOccurrences(of: #"\s+"#, with: "_", options: .regularExpression)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.!~*'()"))
        let encoded = cleaned.addingPercentEncoding(withAllowedCharacters: allowed) ?? cleaned
        return URL(string: "https://\(sub).imgur.gg/\(id)-\(encoded)")
    }
}

extension YeTrack {
    /// Tutti i file imgur.gg del brano, classificati per tipo.
    func mediaFiles(_ files: [String: YeFile]) -> [YeMediaFile] {
        allLinks.compactMap { link in
            guard let range = link.range(of: "imgur.gg/f/") else { return nil }
            let id = String(link[range.upperBound...].prefix { $0 != "/" && $0 != "?" })
            guard let info = files[id], let url = info.streamURL(id: id) else { return nil }
            let kind: YeMediaKind
            if info.isAudio { kind = .audio }
            else if info.mime.hasPrefix("video/") { kind = .video }
            else if info.mime.hasPrefix("image/") { kind = .image }
            else { kind = .other }
            return YeMediaFile(id: id, url: url, fileName: info.name, mime: info.mime, size: info.size, kind: kind)
        }
    }

    func audioFiles(_ files: [String: YeFile]) -> [YeMediaFile] { mediaFiles(files).filter { $0.kind == .audio } }

    /// Link esterni (YouTube, articoli...) da aprire nel browser.
    var externalLinks: [URL] {
        allLinks.filter { !$0.contains("imgur.gg/f/") && $0.hasPrefix("http") }.compactMap(URL.init(string:))
    }

    /// "3:43" o "1:02:10" -> millisecondi.
    var durationMs: Int? {
        guard let raw = trackLength?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        var seconds = 0
        for part in raw.split(separator: ":") {
            guard let v = Int(part.trimmingCharacters(in: .whitespaces)) else { return nil }
            seconds = seconds * 60 + v
        }
        return seconds * 1000
    }

    var year: Int? {
        for s in [releaseDate, fileDate, leakDate].compactMap({ $0 }) {
            if let m = s.range(of: #"\b(19|20)\d{2}\b"#, options: .regularExpression) { return Int(s[m]) }
        }
        return nil
    }
}

// MARK: - Sezioni

enum YeSectionKind: Sendable { case tracks, art, tracklists, groupbuys, samples }

struct YeSection: Sendable, Hashable, Identifiable {
    var key: String
    var label: String
    var emoji: String
    var kind: YeSectionKind = .tracks
    var id: String { key }
}

let yeSections: [YeSection] = [
    YeSection(key: "main", label: "Unreleased", emoji: "🔒"),
    YeSection(key: "best", label: "Best Of", emoji: "⭐"),
    YeSection(key: "recent", label: "Recent", emoji: "⏱"),
    YeSection(key: "released", label: "Released", emoji: "📀"),
    YeSection(key: "special", label: "Special", emoji: "✨"),
    YeSection(key: "grails", label: "Grails", emoji: "🏆"),
    YeSection(key: "worst", label: "Worst Of", emoji: "🗑"),
    YeSection(key: "shared", label: "Shared", emoji: "🤝"),
    YeSection(key: "ssc", label: "SSC", emoji: "⛪"),
    YeSection(key: "fakes", label: "Fakes", emoji: "🎭"),
    YeSection(key: "stems", label: "Stems", emoji: "🎚"),
    YeSection(key: "copies", label: "Album Copies", emoji: "💿"),
    YeSection(key: "misc", label: "Misc", emoji: "🗃"),
]

/// Sezioni senza brani da riprodurre: immagini, scalette, raccolte fondi, campionamenti.
let yeExtraSections: [YeSection] = [
    YeSection(key: "art", label: "Art", emoji: "🖼", kind: .art),
    YeSection(key: "tracklists", label: "Tracklists", emoji: "📋", kind: .tracklists),
    YeSection(key: "groupbuys", label: "Groupbuys", emoji: "💰", kind: .groupbuys),
    YeSection(key: "samples", label: "Samples", emoji: "🎙", kind: .samples),
]

let yeAllSections = yeSections + yeExtraSections

func yeSection(for key: String) -> YeSection { yeAllSections.first { $0.key == key } ?? yeSections[0] }
