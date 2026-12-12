import SwiftUI
import UIKit

/// Ye Player: controllo aggiornamenti dalle release di alesx2io/TrackerPlayer.
/// Su iOS un'app installata fuori dall'App Store non può reinstallarsi da sola: l'app trova
/// la nuova IPA e la apre (download), oppure si aggiorna dal source di SideStore/AltStore.
enum YeUpdates {
    static let repo = "alesx2io/TrackerPlayer"
    static let releasesPage = URL(string: "https://github.com/\(repo)/releases/latest")!
    static let sourceURL = "https://raw.githubusercontent.com/\(repo)/main/altstore/source.json"
    static let checkOnLaunchKey = "ye.updates.checkOnLaunch"

    static var installedVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static func sideStoreURL() -> URL? {
        URL(string: "sidestore://source?url=\(sourceURL)")
    }

    static func altStoreURL() -> URL? {
        URL(string: "altstore://source?url=\(sourceURL)")
    }

    /// Confronta "1.3.10" e "1.3.9" numero per numero.
    static func isNewer(_ candidate: String, than installed: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = installed.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

struct YeAvailableUpdate: Equatable {
    let version: String
    let ipaURL: URL
    let pageURL: URL
}

@MainActor
final class YeUpdateChecker: ObservableObject {
    static let shared = YeUpdateChecker()

    enum State: Equatable {
        case idle, checking, upToDate, failed
        case available(YeAvailableUpdate)
    }

    @Published private(set) var state: State = .idle
    /// Versione già proposta all'apertura: non la richiediamo a ogni avvio della sessione.
    @Published var launchAlert: YeAvailableUpdate?
    private var launchChecked = false

    func check() async {
        state = .checking
        do {
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(YeUpdates.repo)/releases?per_page=20")!)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("YePlayer-iOS/\(YeUpdates.installedVersion)", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { state = .failed; return }
            let latest = Self.parse(data)
            if let latest, YeUpdates.isNewer(latest.version, than: YeUpdates.installedVersion) {
                state = .available(latest)
            } else {
                state = .upToDate
            }
        } catch {
            state = .failed
        }
    }

    /// All'apertura, se l'utente lo vuole: mostra l'avviso solo se c'è davvero una nuova versione.
    func checkOnLaunchIfEnabled() async {
        guard !launchChecked else { return }
        launchChecked = true
        let enabled = UserDefaults.standard.object(forKey: YeUpdates.checkOnLaunchKey) as? Bool ?? true
        guard enabled else { return }
        await check()
        if case .available(let update) = state { launchAlert = update }
    }

    /// Release più recente che contiene la IPA completa `TrackerPlayer-ios-<versione>.ipa`.
    static func parse(_ data: Data) -> YeAvailableUpdate? {
        guard let releases = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        let pattern = try! NSRegularExpression(pattern: #"^TrackerPlayer-ios-(\d+(?:\.\d+)*)\.ipa$"#)
        var best: YeAvailableUpdate?
        for release in releases {
            if release["draft"] as? Bool == true || release["prerelease"] as? Bool == true { continue }
            let page = (release["html_url"] as? String).flatMap(URL.init(string:)) ?? YeUpdates.releasesPage
            for asset in release["assets"] as? [[String: Any]] ?? [] {
                guard let name = asset["name"] as? String,
                      let match = pattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
                      let range = Range(match.range(at: 1), in: name),
                      let url = (asset["browser_download_url"] as? String).flatMap(URL.init(string:)) else { continue }
                let version = String(name[range])
                if best == nil || YeUpdates.isNewer(version, than: best!.version) {
                    best = YeAvailableUpdate(version: version, ipaURL: url, pageURL: page)
                }
            }
        }
        return best
    }
}

/// Avviso all'apertura dell'app quando c'è una nuova versione.
struct YeUpdateLaunchAlert: ViewModifier {
    @ObservedObject private var checker = YeUpdateChecker.shared
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .task { await checker.checkOnLaunchIfEnabled() }
            .alert(
                "Aggiornamento disponibile",
                isPresented: Binding(get: { checker.launchAlert != nil }, set: { if !$0 { checker.launchAlert = nil } }),
                presenting: checker.launchAlert
            ) { update in
                Button("Scarica IPA") { openURL(update.ipaURL) }
                if let side = YeUpdates.sideStoreURL() {
                    Button("Apri in SideStore") { openURL(side) }
                }
                Button("Più tardi", role: .cancel) {}
            } message: { update in
                Text("È uscito Ye Player \(update.version) (hai la \(YeUpdates.installedVersion)). Scarica la IPA e installala con la tua app di firma, oppure aggiorna da SideStore o AltStore.")
            }
    }
}

/// Impostazioni › Aggiornamenti.
struct YeUpdatesSettingsPage: View {
    @ObservedObject private var checker = YeUpdateChecker.shared
    @AppStorage(YeUpdates.checkOnLaunchKey) private var checkOnLaunch = true
    @Environment(\.openURL) private var openURL
    @State private var copied = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Versione installata", value: YeUpdates.installedVersion)
                statusRow
                Button {
                    Task { await checker.check() }
                } label: {
                    Label("Controlla aggiornamenti", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(checker.state == .checking)
            }

            Section {
                Toggle("Controlla all'apertura", isOn: $checkOnLaunch)
            } footer: {
                Text("Quando apri l'app e c'è una nuova versione, Ye Player te lo dice. Se lo disattivi, controlli tu con il pulsante qui sopra.")
            }

            Section {
                if let side = YeUpdates.sideStoreURL() {
                    Button { openURL(side) } label: { Label("Aggiungi a SideStore", systemImage: "plus.app") }
                }
                if let alt = YeUpdates.altStoreURL() {
                    Button { openURL(alt) } label: { Label("Aggiungi ad AltStore", systemImage: "plus.app") }
                }
                Button {
                    UIPasteboard.general.string = YeUpdates.sourceURL
                    copied = true
                } label: {
                    Label(copied ? LocalizedStringKey("Link copiato") : LocalizedStringKey("Copia link del source"), systemImage: copied ? "checkmark" : "doc.on.doc")
                }
            } header: {
                Text("SideStore e AltStore")
            } footer: {
                Text("Aggiungi il source di Ye Player: gli aggiornamenti arrivano lì e si installano con un tocco.")
            }
        }
        .navigationTitle("Aggiornamenti")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var statusRow: some View {
        switch checker.state {
        case .idle:
            EmptyView()
        case .checking:
            HStack { ProgressView(); Text("Controllo in corso…").foregroundStyle(.secondary) }
        case .upToDate:
            Label("Hai già l'ultima versione", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Label("Impossibile controllare. Riprova più tardi.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .available(let update):
            VStack(alignment: .leading, spacing: 10) {
                Label("È disponibile la versione \(update.version)", systemImage: "arrow.down.circle.fill")
                    .foregroundStyle(Color.accentColor)
                Button { openURL(update.ipaURL) } label: { Label("Scarica IPA", systemImage: "arrow.down.to.line") }
                    .buttonStyle(.borderedProminent)
                Button { openURL(update.pageURL) } label: { Text("Novità") }
            }
            .padding(.vertical, 4)
        }
    }
}
