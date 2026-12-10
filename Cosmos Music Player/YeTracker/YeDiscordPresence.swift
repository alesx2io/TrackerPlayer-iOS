import Foundation
import SwiftUI
import Combine
import CryptoKit
import Security
import Observation

/// Ye Player: "In ascolto su Ye Player" nello stato di Discord, con il metodo ufficiale del
/// Discord Social SDK (lo stesso di Metrolist e della versione Android).
///
/// 1. "Collega Discord" apre il dialogo "Autorizza" nell'app di Discord (OAuth2 con PKCE,
///    scope `openid sdk.social_layer_presence`): niente password né token dell'account.
/// 2. Discord torna a `yeplayer-auth://discord/callback` con un codice, che si scambia con una
///    chiave OAuth (access + refresh), salvata nel Portachiavi.
/// 3. Ci si collega al gateway di Discord con `Bearer <chiave>` e si pubblica l'attività.
@MainActor
@Observable
final class YeDiscordPresence {
    static let shared = YeDiscordPresence()

    /// ID dell'applicazione "Ye Player" nel Discord Developer Portal (Social SDK attivo).
    nonisolated static let appId = "1578392320989073469"
    nonisolated static let redirectURI = "yeplayer-auth://discord/callback"
    private static let scopes = "openid sdk.social_layer_presence"
    private static let gatewayURL = URL(string: "wss://gateway.discord.gg/?v=10&encoding=json")!
    private static let api = "https://discord.com/api/v10"

    enum State { case off, idle, authorizing, connecting, connected, expired, error }

    var isConfigured: Bool { !Self.appId.isEmpty }
    private(set) var state: State = .off
    private(set) var username: String?
    var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "ye.discord.enabled")
            if enabled { state = refreshToken == nil ? .off : .idle; refreshFromPlayer() }
            else { clearActivity(); disconnect(); state = .off }
        }
    }

    @ObservationIgnored private var task: URLSessionWebSocketTask?
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private var idle: Task<Void, Never>?
    @ObservationIgnored private var lastSeq: Int?
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var userStatus = "online"
    @ObservationIgnored private var coverCache: [String: String] = [:]
    @ObservationIgnored private var cancellables: Set<AnyCancellable> = []
    @ObservationIgnored private var lastSentKey = ""

    private init() {
        enabled = UserDefaults.standard.bool(forKey: "ye.discord.enabled")
        username = UserDefaults.standard.string(forKey: "ye.discord.username")
        if refreshToken == nil { username = nil }
        state = enabled && refreshToken != nil ? .idle : .off
    }

    /// Da chiamare all'avvio: segue il brano in riproduzione, play/pausa e i salti.
    func start() {
        guard cancellables.isEmpty else { return }
        let engine = PlayerEngine.shared
        engine.$currentTrack.removeDuplicates { $0?.stableId == $1?.stableId }
            .sink { [weak self] _ in Task { @MainActor in self?.refreshFromPlayer() } }
            .store(in: &cancellables)
        engine.$isPlaying.removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.refreshFromPlayer() } }
            .store(in: &cancellables)
        // I salti nel brano: ogni 10 s si riallinea la barra del tempo se si è spostata.
        Timer.publish(every: 10, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in Task { @MainActor in self?.refreshFromPlayer(onlyIfMoved: true) } }
            .store(in: &cancellables)
    }

    // MARK: Portachiavi

    private func keychain(_ key: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "ye.discord",
                                    kSecAttrAccount as String: key, kSecReturnData as String: true]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func setKeychain(_ key: String, _ value: String?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "ye.discord",
                                   kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard let value else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    private var accessToken: String? { keychain("access") }
    private var refreshToken: String? { keychain("refresh") }

    // MARK: Autorizzazione

    func startLogin() {
        guard isConfigured else { return }
        let verifier = Self.randomURLSafe(64)
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let stateValue = Self.randomURLSafe(16)
        UserDefaults.standard.set(verifier, forKey: "ye.discord.pkce")
        UserDefaults.standard.set(stateValue, forKey: "ye.discord.state")
        var comps = URLComponents(string: "https://discord.com/oauth2/authorize")!
        comps.queryItems = [
            .init(name: "client_id", value: Self.appId),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.redirectURI),
            .init(name: "scope", value: Self.scopes),
            .init(name: "state", value: stateValue),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: challenge),
        ]
        guard let web = comps.url,
              let inApp = URL(string: web.absoluteString.replacingOccurrences(of: "https://discord.com", with: "discord://action")) else { return }
        state = .authorizing
        UIApplication.shared.open(inApp) { opened in
            if !opened { UIApplication.shared.open(web) }
        }
    }

    /// Ritorno dal dialogo "Autorizza": true se l'URL era il nostro.
    @discardableResult
    func handleCallback(_ url: URL) -> Bool {
        guard url.scheme == "yeplayer-auth", url.host == "discord" else { return false }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let code = items.first { $0.name == "code" }?.value
        let returned = items.first { $0.name == "state" }?.value
        let expected = UserDefaults.standard.string(forKey: "ye.discord.state")
        let verifier = UserDefaults.standard.string(forKey: "ye.discord.pkce")
        UserDefaults.standard.removeObject(forKey: "ye.discord.state")
        UserDefaults.standard.removeObject(forKey: "ye.discord.pkce")
        guard let code, let verifier, returned == expected else {
            state = refreshToken == nil ? .off : .idle
            return true
        }
        Task {
            let ok = await exchange([
                "client_id": Self.appId, "grant_type": "authorization_code", "code": code,
                "redirect_uri": Self.redirectURI, "code_verifier": verifier,
            ])
            if ok {
                await fetchUsername()
                enabled = true
            } else {
                state = .error
            }
        }
        return true
    }

    private func exchange(_ form: [String: String]) async -> Bool {
        var request = URLRequest(url: URL(string: "\(Self.api)/oauth2/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var comps = URLComponents()
        comps.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = comps.percentEncodedQuery?.data(using: .utf8)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String, !access.isEmpty else { return false }
        setKeychain("access", access)
        if let refresh = json["refresh_token"] as? String, !refresh.isEmpty { setKeychain("refresh", refresh) }
        let expires = (json["expires_in"] as? Double) ?? 604_800
        UserDefaults.standard.set(Date().timeIntervalSince1970 + expires, forKey: "ye.discord.expires")
        return true
    }

    /// La chiave valida (rinnovata se scade entro 10 minuti).
    private func freshAccessToken() async -> String? {
        let expires = UserDefaults.standard.double(forKey: "ye.discord.expires")
        if let access = accessToken, Date().timeIntervalSince1970 < expires - 600 { return access }
        guard let refresh = refreshToken else { return nil }
        if await exchange(["client_id": Self.appId, "grant_type": "refresh_token", "refresh_token": refresh]) {
            return accessToken
        }
        state = .expired
        return nil
    }

    func logout() {
        setKeychain("access", nil)
        setKeychain("refresh", nil)
        UserDefaults.standard.removeObject(forKey: "ye.discord.username")
        username = nil
        enabled = false
    }

    private func fetchUsername() async {
        guard let token = accessToken else { return }
        var request = URLRequest(url: URL(string: "\(Self.api)/users/@me")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let user = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        saveUser(user)
    }

    private func saveUser(_ user: [String: Any]) {
        let name = (user["global_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (user["username"] as? String)
        guard let name else { return }
        username = name
        UserDefaults.standard.set(name, forKey: "ye.discord.username")
    }

    // MARK: Brano in riproduzione

    struct NowPlaying {
        var title: String, artist: String, album: String, section: String = "", cover: String?
        var duration: TimeInterval, position: TimeInterval, playing: Bool
    }

    /// Il brano in riproduzione per l'anteprima nelle impostazioni (o un esempio).
    func previewTrack() -> NowPlaying {
        nowPlaying() ?? NowPlaying(title: "Ayyyyyy [V1]", artist: "Kanye West", album: "808s & Heartbreak",
                                   section: "Unreleased", cover: nil, duration: 206, position: 62, playing: true)
    }

    @ObservationIgnored private var resendTask: Task<Void, Never>?

    /// Dopo un cambio di stile si rimanda lo stato, con un attimo di attesa (limiti di Discord).
    func resend() {
        resendTask?.cancel()
        resendTask = Task {
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, ready, let now = nowPlaying(), now.playing else { return }
            await send(now)
        }
    }

    private func nowPlaying() -> NowPlaying? {
        let engine = PlayerEngine.shared
        guard let track = engine.currentTrack else { return nil }
        let info = TrackerModel.shared.versionInfo(stableId: track.stableId)
        let artist = (try? DatabaseManager.shared.getArtist(byId: track.artistId ?? -1))?.name ?? "Kanye West"
        return NowPlaying(
            title: track.title,
            artist: artist,
            album: info?.1.name ?? "",
            section: track.genre ?? "",
            cover: info?.1.coverArt,
            duration: engine.duration,
            position: engine.playbackTime,
            playing: engine.isPlaying
        )
    }

    private func refreshFromPlayer(onlyIfMoved: Bool = false) {
        guard isConfigured, enabled, refreshToken != nil else { return }
        let now = nowPlaying()
        guard let now, now.playing else {
            if !onlyIfMoved { pausePresence() }
            return
        }
        // Chiave per non rimandare lo stesso stato: brano + inizio (arrotondato a 2 s).
        let start = Int((Date().timeIntervalSince1970 - now.position) / 2)
        let key = "\(now.title)|\(start)"
        if onlyIfMoved && key == lastSentKey { return }
        idle?.cancel()
        Task {
            await ensureConnected()
            if ready { await send(now) }
        }
    }

    private func pausePresence() {
        clearActivity()
        lastSentKey = ""
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            guard !Task.isCancelled else { return }
            self?.disconnect()
        }
    }

    // MARK: Gateway

    private func ensureConnected() async {
        guard task == nil, let token = await freshAccessToken() else { return }
        guard task == nil else { return }
        state = .connecting
        ready = false
        let socket = URLSession.shared.webSocketTask(with: Self.gatewayURL)
        task = socket
        socket.resume()
        receive(socket, token: token)
        // Aspetta READY (al massimo 10 s).
        for _ in 0..<50 where !ready && task === socket { try? await Task.sleep(for: .milliseconds(200)) }
    }

    private func receive(_ socket: URLSessionWebSocketTask, token: String) {
        socket.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.task === socket else { return }
                switch result {
                case .failure:
                    self.lost(socket)
                case .success(let message):
                    if case .string(let text) = message { self.handle(text, socket: socket, token: token) }
                    self.receive(socket, token: token)
                }
            }
        }
    }

    private func handle(_ text: String, socket: URLSessionWebSocketTask, token: String) {
        guard let msg = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return }
        if let s = msg["s"] as? Int { lastSeq = s }
        switch msg["op"] as? Int {
        case 10:
            let interval = ((msg["d"] as? [String: Any])?["heartbeat_interval"] as? Double) ?? 41_250
            heartbeat?.cancel()
            heartbeat = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(interval * Double.random(in: 0...1))))
                while !Task.isCancelled {
                    guard let self else { return }
                    self.sendJSON(["op": 1, "d": self.lastSeq as Any? ?? NSNull()], on: socket)
                    try? await Task.sleep(for: .milliseconds(Int(interval)))
                }
            }
            sendJSON(["op": 2, "d": [
                "token": "Bearer \(token)", "intents": 0, "compress": false,
                "properties": ["os": "iOS", "browser": "Discord iOS", "device": Self.appId],
            ]], on: socket)
        case 0 where msg["t"] as? String == "READY":
            let d = msg["d"] as? [String: Any]
            if let user = d?["user"] as? [String: Any] { saveUser(user) }
            let statuses = (d?["sessions"] as? [[String: Any]])?.compactMap { $0["status"] as? String } ?? []
            userStatus = statuses.first { ["online", "idle", "dnd"].contains($0) } ?? "online"
            ready = true
            state = .connected
        case 7, 9:
            socket.cancel(with: .goingAway, reason: nil)
            lost(socket)
        default:
            break
        }
    }

    private func lost(_ socket: URLSessionWebSocketTask) {
        guard task === socket else { return }
        task = nil
        heartbeat?.cancel()
        ready = false
        lastSentKey = ""
        if enabled, state != .expired { state = .idle }
        if enabled, PlayerEngine.shared.isPlaying {
            Task { try? await Task.sleep(for: .seconds(5)); refreshFromPlayer() }
        }
    }

    private func disconnect() {
        heartbeat?.cancel()
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        ready = false
        lastSentKey = ""
        if state == .connected || state == .connecting { state = .idle }
    }

    private func sendJSON(_ object: [String: Any], on socket: URLSessionWebSocketTask? = nil) {
        guard let target = socket ?? task,
              let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        target.send(.string(text)) { _ in }
    }

    private func presence(_ activities: [[String: Any]]) -> [String: Any] {
        ["op": 3, "d": ["since": 0, "activities": activities, "status": userStatus, "afk": false]]
    }

    private func clearActivity() {
        guard ready else { return }
        sendJSON(presence([]))
    }

    private func send(_ now: NowPlaying) async {
        let style = YeDiscordStyle.current
        // Sezioni private: niente stato mentre si ascoltano.
        if !now.section.isEmpty, style.hiddenSections.contains(where: { $0.caseInsensitiveCompare(now.section) == .orderedSame }) {
            clearActivity()
            lastSentKey = "\(now.title)|private"
            return
        }
        let start = Int64((Date().timeIntervalSince1970 - now.position) * 1000)
        var activity: [String: Any] = [
            "name": "Ye Player", "type": 2, "application_id": Self.appId,
            "created_at": Int64(Date().timeIntervalSince1970 * 1000),
        ]
        let line1 = style.render(style.line1, now), line2 = style.render(style.line2, now)
        if line1.count >= 2 { activity["details"] = String(line1.prefix(128)) }
        if line2.count >= 2 { activity["state"] = String(line2.prefix(128)) }
        var assets: [String: Any] = [:]
        if style.showCover, let image = await coverAsset(now.cover) { assets["large_image"] = image }
        let coverText = style.render(style.coverText, now)
        if coverText.count >= 2 { assets["large_text"] = String(coverText.prefix(128)) }
        if !assets.isEmpty { activity["assets"] = assets }
        if style.showTime, now.duration > 0 {
            activity["timestamps"] = ["start": start, "end": start + Int64(now.duration * 1000)]
        }
        let buttons = style.buttons()
        if !buttons.isEmpty {
            activity["buttons"] = buttons.map(\.label)
            activity["metadata"] = ["button_urls": buttons.map(\.url)]
        }
        sendJSON(presence([activity]))
        lastSentKey = "\(now.title)|\(Int((Date().timeIntervalSince1970 - now.position) / 2))"
    }

    /// La copertina passa dal proxy di Discord ("mp:external/...").
    private func coverAsset(_ url: String?) async -> String? {
        guard let url, url.hasPrefix("http"), let token = accessToken else { return nil }
        if let cached = coverCache[url] { return cached }
        var request = URLRequest(url: URL(string: "https://discord.com/api/v9/applications/\(Self.appId)/external-assets")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["urls": [url]])
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let path = arr.first?["external_asset_path"] as? String else { return nil }
        coverCache[url] = "mp:\(path)"
        return "mp:\(path)"
    }

    // MARK: Utilità

    private static func randomURLSafe(_ count: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// La pagina "Discord" nelle impostazioni di Ye Player.
struct YeDiscordSettingsPage: View {
    @State private var presence = YeDiscordPresence.shared

    var body: some View {
        Form {
            Section {
                if !presence.isConfigured {
                    Text("Non ancora disponibile in questa versione").foregroundStyle(.secondary)
                } else if let name = presence.username {
                    Toggle("Mostra cosa sto ascoltando", isOn: $presence.enabled)
                    LabeledContent("Account", value: name)
                    LabeledContent("Stato") { Text(statusText) }
                    if presence.state == .expired {
                        Button("Collega di nuovo Discord") { presence.startLogin() }
                    }
                    Button("Esci da Discord", role: .destructive) { presence.logout() }
                } else {
                    Button("Collega Discord") { presence.startLogin() }
                    if presence.state == .authorizing {
                        Text("Conferma nell'app di Discord…").foregroundStyle(.secondary)
                    }
                }
                if presence.isConfigured {
                    NavigationLink {
                        YeDiscordStylePage()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Personalizza lo stato")
                            Text("Testi, copertina, tempo, pulsanti e sezioni private").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text("Mostra «In ascolto su Ye Player» nel tuo stato di Discord, con titolo, artista e tempo. Il collegamento si fa nell'app di Discord, con il metodo ufficiale: Ye Player non vede la tua password.")
            }
        }
        .navigationTitle("Discord")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var statusText: LocalizedStringKey {
        switch presence.state {
        case .connected: "attivo"
        case .connecting: "connessione…"
        case .expired: "autorizzazione scaduta"
        case .error: "collegamento non riuscito"
        case .off: "spento"
        default: "in attesa della riproduzione"
        }
    }
}
