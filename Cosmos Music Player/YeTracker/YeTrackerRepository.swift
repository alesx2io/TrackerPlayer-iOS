import Foundation

/// Legge l'API di yetracker.cc con una cache HTTP su disco: una sezione già vista si apre subito
/// dalla cache e la versione aggiornata arriva in background (Unreleased, ~1,4 MB compressi,
/// il server la genera in decine di secondi).
actor YeTrackerRepository {
    static let shared = YeTrackerRepository()
    static let baseURL = URL(string: "https://yetracker.cc")!

    private let session: URLSession
    private var tabs: [String: YeTab] = [:]
    private var inflight: [String: Task<YeTab, Error>] = [:]
    private var manifestCache: YeManifest?

    private init() {
        let config = URLSessionConfiguration.default
        let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YeTracker/http", isDirectory: true)
        config.urlCache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 256 << 20, directory: cacheDir)
        // Il server genera Unreleased in 20-40 secondi: si aspetta fino a due minuti.
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 150
        config.httpAdditionalHeaders = ["User-Agent": "YePlayer-iOS/0.1"]
        session = URLSession(configuration: config)
    }

    private func tabURL(_ key: String) -> URL { Self.baseURL.appendingPathComponent("api/tab/\(key)") }

    /// Copie permanenti delle sezioni (in Application Support, che iOS non svuota da solo come la
    /// cache): si usano quando il server non risponde. Unreleased a volte va in 504 perché il
    /// server la genera in decine di secondi.
    nonisolated static let savedDirectory: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YeTracker/saved", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private nonisolated func savedFile(for url: URL) -> URL {
        let name = url.path.replacingOccurrences(of: "/api/", with: "").replacingOccurrences(of: "/", with: "_")
        return Self.savedDirectory.appendingPathComponent((name.isEmpty ? "root" : name) + ".json")
    }

    func manifest() async throws -> YeManifest {
        if let manifestCache { return manifestCache }
        let m: YeManifest = try await fetch(Self.baseURL.appendingPathComponent("api/manifest"), policy: .reloadRevalidatingCacheData)
        manifestCache = m
        return m
    }

    /// La sezione, prima dalla cache. `onUpdate` riceve la versione aggiornata dalla rete, se diversa.
    func tab(_ key: String, onUpdate: (@Sendable (YeTab) -> Void)? = nil) async throws -> YeTab {
        if let cached = tabs[key] { return cached }
        if let cached: YeTab = try? await fetch(tabURL(key), policy: .returnCacheDataDontLoad) {
            tabs[key] = cached
            Task { if let fresh = try? await self.refresh(key) { onUpdate?(fresh) } }
            return cached
        }
        return try await refresh(key)
    }

    /// Scarica la sezione dalla rete; richieste contemporanee per la stessa sezione si uniscono.
    func refresh(_ key: String) async throws -> YeTab {
        if let task = inflight[key] { return try await task.value }
        let url = tabURL(key)
        let task = Task { () throws -> YeTab in
            try await self.fetch(url, policy: .reloadRevalidatingCacheData)
        }
        inflight[key] = task
        defer { inflight[key] = nil }
        let fresh = try await task.value
        tabs[key] = fresh
        return fresh
    }

    private var extras: [String: any Sendable] = [:]

    /// Sezioni senza brani (Art, Tracklists, Groupbuys, Samples): prima dalla cache, poi dalla rete.
    func extra<T: Decodable & Sendable>(_ key: String, as type: T.Type, refresh: Bool = false) async throws -> YeSectionTab<T> {
        if !refresh, let cached = extras[key] as? YeSectionTab<T> { return cached }
        if !refresh, let cached: YeSectionTab<T> = try? await fetch(tabURL(key), policy: .returnCacheDataDontLoad) {
            extras[key] = cached
            Task {
                if let fresh: YeSectionTab<T> = try? await self.fetch(self.tabURL(key), policy: .reloadRevalidatingCacheData) {
                    self.storeExtra(key, fresh)
                }
            }
            return cached
        }
        let fresh: YeSectionTab<T> = try await fetch(tabURL(key), policy: .reloadRevalidatingCacheData)
        extras[key] = fresh
        return fresh
    }

    private func storeExtra(_ key: String, _ value: any Sendable) { extras[key] = value }

    private func fetch<T: Decodable & Sendable>(_ url: URL, policy: URLRequest.CachePolicy) async throws -> T {
        // Solo cache: prima quella HTTP, poi la copia permanente.
        if policy == .returnCacheDataDontLoad {
            if let data = try? await load(url, policy: policy) { return try await decode(data) }
            guard let data = try? Data(contentsOf: savedFile(for: url)) else { throw URLError(.resourceUnavailable) }
            return try await decode(data)
        }
        do {
            return try await decode(try await loadAndSave(url, policy: policy))
        } catch {
            // 504 o timeout: il server spesso finisce di generare la sezione poco dopo. Si riprova
            // una volta, poi si usa la copia salvata.
            try? await Task.sleep(for: .seconds(4))
            if let data = try? await loadAndSave(url, policy: policy) { return try await decode(data) }
            if let data = try? await load(url, policy: .returnCacheDataDontLoad) { return try await decode(data) }
            if let data = try? Data(contentsOf: savedFile(for: url)) { return try await decode(data) }
            throw error
        }
    }

    private func load(_ url: URL, policy: URLRequest.CachePolicy) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: policy)
        request.timeoutInterval = 120
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }

    /// Scarica e aggiorna la copia permanente (scrittura atomica: una copia interrotta non rovina quella vecchia).
    private func loadAndSave(_ url: URL, policy: URLRequest.CachePolicy) async throws -> Data {
        let data = try await load(url, policy: policy)
        // Si salva solo se è JSON valido (una risposta troncata non sostituisce la copia buona).
        if (try? JSONSerialization.jsonObject(with: data)) != nil {
            try? data.write(to: savedFile(for: url), options: .atomic)
        }
        return data
    }

    private func decode<T: Decodable & Sendable>(_ data: Data) async throws -> T {
        // La decodifica di Unreleased (~7 MB di JSON) avviene fuori dal thread principale.
        try await Task.detached(priority: .userInitiated) {
            try JSONDecoder().decode(T.self, from: data)
        }.value
    }

    /// L'era "vera" con questo nome (da Unreleased/Released/Recent), per copertina e descrizione.
    /// Le sezioni trasversali scrivono i nomi in modo diverso ("DAYTONA" invece di
    /// "Pusha T - DAYTONA", "NASIR" invece di "Nas - NASIR"): prima si cerca il nome esatto, poi
    /// si confrontano senza maiuscole, punteggiatura e artista davanti.
    func era(named name: String) -> YeEra? {
        let sources = ["main", "released", "recent"]
        let key = name.trimmingCharacters(in: .whitespaces).lowercased()
        for source in sources {
            if let era = tabs[source]?.allEras.first(where: { $0.name.trimmingCharacters(in: .whitespaces).lowercased() == key }) {
                return era
            }
        }
        let wanted: Set<String> = [Self.eraKey(name), Self.eraKey(Self.withoutArtist(name))]
        for source in sources {
            if let era = tabs[source]?.allEras.first(where: {
                wanted.contains(Self.eraKey($0.name)) || wanted.contains(Self.eraKey(Self.withoutArtist($0.name)))
            }) {
                return era
            }
        }
        return nil
    }

    private static func withoutArtist(_ name: String) -> String {
        guard let range = name.range(of: " - ") else { return name }
        return String(name[range.upperBound...])
    }

    private static func eraKey(_ name: String) -> String {
        String(name.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "¥" || $0 == "$" })
    }

    /// Le ere da mostrare: le sezioni trasversali (Best Of, Grails...) arrivano come un'unica
    /// "era" e vengono raggruppate per era d'origine, con copertina e descrizione dell'era vera.
    func eras(for key: String, tab: YeTab) async -> [YeEra] {
        let eras = tab.allEras
        guard eras.count == 1, let single = eras.first, single.allTracks.contains(where: { $0.era != nil }) else {
            return eras
        }
        if tabs["main"] == nil { _ = try? await self.tab("main") }
        var order: [String] = []
        var groups: [String: [YeTrack]] = [:]
        for track in single.allTracks {
            let name = (track.era?.isEmpty == false ? track.era : nil) ?? single.name
            if groups[name] == nil { order.append(name) }
            groups[name, default: []].append(track)
        }
        return order.map { name in
            if var real = era(named: name) {
                real.tracks = groups[name]
                real.statsRaw = nil
                return real
            }
            return YeEra(name: name, coverArt: nil, tracks: groups[name])
        }
    }
}
