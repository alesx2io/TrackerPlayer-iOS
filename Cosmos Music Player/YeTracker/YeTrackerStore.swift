import Foundation

/// File audio e copertine del tracker sul dispositivo. I brani vengono scaricati in una cache
/// prima di essere riprodotti: così il motore audio di Cosmos (equalizzatore, CarPlay, passaggio
/// senza pause) li tratta come file locali.
actor YeTrackerStore {
    static let shared = YeTrackerStore()

    nonisolated static let audioDirectory: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YeTracker/audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    nonisolated static let coverDirectory: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YeTracker/covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// File id -> URL remoto; salvato su disco così un brano in libreria si può riscaricare.
    nonisolated private static let registryURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YeTracker", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("remote-files.json")
    }()

    private var registry: [String: String]
    private var downloads: [String: Task<Void, Error>] = [:]
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 2
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()
    /// Prescaricamenti in corso (id dei file), per non ripeterli.
    private var prefetching: Set<String> = []

    private init() {
        if let data = try? Data(contentsOf: Self.registryURL),
           let saved = try? JSONDecoder().decode([String: String].self, from: data) {
            registry = saved
        } else {
            registry = [:]
        }
    }

    /// Dove sta (o starà) il file audio in cache.
    nonisolated static func localURL(for file: YeMediaFile) -> URL {
        audioDirectory.appendingPathComponent("\(file.id).\(file.fileExtension)")
    }

    /// true se il percorso è una copertina del tracker: dopo un aggiornamento la cartella cambia.
    nonisolated static func isTrackerCover(_ path: String) -> Bool { path.contains("/YeTracker/covers/") }
    nonisolated static func relocatedCover(_ path: String) -> URL {
        coverDirectory.appendingPathComponent((path as NSString).lastPathComponent)
    }

    /// true se il percorso è un brano del tracker (anche di una vecchia installazione).
    nonisolated static func isTrackerPath(_ path: String) -> Bool { path.contains("/YeTracker/audio/") }

    /// Il percorso nella cache attuale: dopo una reinstallazione la cartella dell'app cambia.
    /// Se il brano è stato scaricato per l'ascolto offline si usa quella copia.
    nonisolated static func relocated(_ path: String) -> URL {
        let file = (path as NSString).lastPathComponent
        if let offline = YeOffline.url(for: (file as NSString).deletingPathExtension) { return offline }
        return audioDirectory.appendingPathComponent(file)
    }

    func remoteURL(for id: String) -> URL? { registry[id].flatMap(URL.init(string:)) }

    func register(_ files: [YeMediaFile]) {
        var changed = false
        for file in files where registry[file.id] != file.url.absoluteString {
            registry[file.id] = file.url.absoluteString
            changed = true
        }
        if changed, let data = try? JSONEncoder().encode(registry) {
            try? data.write(to: Self.registryURL, options: .atomic)
        }
    }

    /// Scarica il brano se non è ancora in cache. Chiamato dal player prima di aprire il file.
    /// [onlyOnWiFi]: non parte su rete cellulare né in Risparmio dati.
    func ensureDownloaded(_ url: URL, onlyOnWiFi: Bool = false) async throws {
        guard Self.isTrackerPath(url.path), !FileManager.default.fileExists(atPath: url.path) else { return }
        let id = (url.lastPathComponent as NSString).deletingPathExtension
        if let running = downloads[id] { return try await running.value }
        guard let remote = registry[id].flatMap(URL.init(string:)) else { throw URLError(.fileDoesNotExist) }
        let task = Task { () throws -> Void in
            try await self.fetch(remote, to: url, onlyOnWiFi: onlyOnWiFi)
        }
        downloads[id] = task
        defer { downloads[id] = nil }
        try await task.value
    }

    /// Scarica in background il prossimo brano della coda, così passare al successivo è
    /// immediato e lo suona il motore completo (EQ, passaggio senza pause). Non in Risparmio
    /// dati né in Risparmio energetico; [onReady] arriva quando un file è pronto.
    func prefetch(_ urls: [URL], onReady: @escaping @Sendable (URL) -> Void) {
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        for url in urls where Self.isTrackerPath(url.path) && !FileManager.default.fileExists(atPath: url.path) {
            let id = (url.lastPathComponent as NSString).deletingPathExtension
            guard downloads[id] == nil, !prefetching.contains(id) else { continue }
            prefetching.insert(id)
            Task(priority: .utility) {
                defer { self.finishPrefetch(id) }
                do {
                    try await self.ensureDownloaded(url)
                    onReady(url)
                } catch {
                    print("⚠️ Prescaricamento non riuscito: \(url.lastPathComponent) \(error)")
                }
            }
        }
    }

    /// Salva il brano che si sta ascoltando in streaming, così il prossimo ascolto parte dal file
    /// locale (con equalizzatore e passaggio senza pause). È un secondo download, quindi solo in
    /// Wi-Fi e non in Risparmio energetico.
    func keepStreamed(_ url: URL) async {
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled, Self.isTrackerPath(url.path) else { return }
        do {
            try await ensureDownloaded(url, onlyOnWiFi: true)
            print("💾 Brano in streaming salvato: \(url.lastPathComponent)")
        } catch {
            print("⚠️ Brano in streaming non salvato: \(url.lastPathComponent) \(error.localizedDescription)")
        }
    }

    private func finishPrefetch(_ id: String) { prefetching.remove(id) }

    /// Scarica [remote] in [destination] con una sola connessione, come fa Android: il server
    /// del tracker è della comunità, niente download a pezzi in parallelo.
    private func fetch(_ remote: URL, to destination: URL, onlyOnWiFi: Bool) async throws {
        var request = URLRequest(url: remote)
        request.allowsExpensiveNetworkAccess = !onlyOnWiFi
        request.allowsConstrainedNetworkAccess = !onlyOnWiFi
        let (temp, response) = try await downloadResuming(request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            // 404 e simili: manca il file, il server risponde. Non è un problema di rete.
            throw URLError((400..<500).contains(http.statusCode) ? .fileDoesNotExist : .badServerResponse)
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temp, to: destination)
    }

    /// Scarica e, se la connessione cade a metà, riprende da dove era arrivata (al massimo due volte).
    private func downloadResuming(_ request: URLRequest) async throws -> (URL, URLResponse) {
        var resumeData: Data?
        var attempt = 0
        while true {
            do {
                if let resumeData { return try await session.download(resumeFrom: resumeData) }
                return try await session.download(for: request)
            } catch let error as URLError {
                guard attempt < 2, error.code == .timedOut || error.code == .networkConnectionLost,
                      let data = error.downloadTaskResumeData else { throw error }
                resumeData = data
                attempt += 1
                print("📥 Download interrotto, riprendo (\(attempt)): \(request.url?.lastPathComponent ?? "")")
            }
        }
    }

    /// La copertina se è già in cache, senza scaricarla.
    nonisolated static func cachedCover(for remote: String?) -> URL? {
        guard let remote, let url = URL(string: remote) else { return nil }
        let name = url.lastPathComponent.filter { $0.isLetter || $0.isNumber }
        guard !name.isEmpty else { return nil }
        let local = coverDirectory.appendingPathComponent(name + ".img")
        return FileManager.default.fileExists(atPath: local.path) ? local : nil
    }

    /// La copertina dell'era in cache (le immagini di yetracker.cc pesano ~2,5 MB).
    func cover(for remote: String?) async -> URL? {
        guard let remote, let url = URL(string: remote) else { return nil }
        // Gli URL sono del tipo https://yetracker.cc/img/<hash>: il nome finale è già stabile.
        let name = url.lastPathComponent.filter { $0.isLetter || $0.isNumber }
        guard !name.isEmpty else { return nil }
        let local = Self.coverDirectory.appendingPathComponent(name + ".img")
        if FileManager.default.fileExists(atPath: local.path) { return local }
        guard let (temp, _) = try? await session.download(from: url) else { return nil }
        try? FileManager.default.moveItem(at: temp, to: local)
        return FileManager.default.fileExists(atPath: local.path) ? local : nil
    }
}

/// Ye Player: true se l'errore viene dalla rete (nessuna connessione, server che non risponde,
/// TLS, tempo scaduto), anche quando AVFoundation lo incapsula in un suo errore.
nonisolated func yeIsNetworkError(_ error: Error) -> Bool {
    var current: NSError? = error as NSError
    var depth = 0
    while let e = current, depth < 6 {
        if e.domain == NSURLErrorDomain {
            switch e.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorTimedOut, NSURLErrorCannotFindHost,
                 NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost, NSURLErrorDNSLookupFailed,
                 NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot,
                 NSURLErrorServerCertificateNotYetValid, NSURLErrorBadServerResponse,
                 NSURLErrorCannotLoadFromNetwork, NSURLErrorInternationalRoamingOff,
                 NSURLErrorDataNotAllowed:
                return true
            default:
                break
            }
        }
        if e.domain == (kCFErrorDomainCFNetwork as String) { return true }
        current = e.userInfo[NSUnderlyingErrorKey] as? NSError
        depth += 1
    }
    return false
}
