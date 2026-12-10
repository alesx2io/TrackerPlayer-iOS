import SwiftUI

/// Come appare "In ascolto su Ye Player" su Discord: testi delle due righe e della copertina (con i
/// segnaposto {title} {artist} {era} {section}), copertina e tempo, due pulsanti, sezioni private.
struct YeDiscordStyle: Codable, Equatable {
    enum ButtonKind: String, Codable, CaseIterable { case none, tracker, custom }

    var line1 = "{title}"
    var line2 = "{artist}"
    var coverText = "{era}"
    var showCover = true
    var showTime = true
    var button1: ButtonKind = .none
    var button1Label = ""
    var button1URL = ""
    var button2: ButtonKind = .none
    var button2Label = ""
    var button2URL = ""
    var hiddenSections: [String] = []

    private static let key = "ye.discord.style"

    static var current: YeDiscordStyle {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let style = try? JSONDecoder().decode(YeDiscordStyle.self, from: data) else { return YeDiscordStyle() }
            return style
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key)
            Task { @MainActor in YeDiscordPresence.shared.resend() }
        }
    }

    /// Sostituisce i segnaposto; le parti vuote spariscono insieme ai separatori.
    func render(_ template: String, _ now: YeDiscordPresence.NowPlaying) -> String {
        let text = template
            .replacingOccurrences(of: "{title}", with: now.title)
            .replacingOccurrences(of: "{artist}", with: now.artist.isEmpty ? "Kanye West" : now.artist)
            .replacingOccurrences(of: "{era}", with: now.album)
            .replacingOccurrences(of: "{section}", with: now.section)
        return text.components(separatedBy: " · ")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: " · ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// I pulsanti validi (Discord ne accetta al massimo due).
    func buttons() -> [(label: String, url: String)] {
        [(button1, button1Label, button1URL), (button2, button2Label, button2URL)].compactMap { kind, label, url in
            switch kind {
            case .none: return nil
            case .tracker: return ("Ye Tracker", "https://yetracker.cc")
            case .custom:
                var link = url.trimmingCharacters(in: .whitespaces)
                if !link.isEmpty, !link.hasPrefix("http") { link = "https://" + link }
                let text = label.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty, link.hasPrefix("https://") else { return nil }
                return (String(text.prefix(32)), String(link.prefix(512)))
            }
        }
    }
}

/// La pagina "Personalizza lo stato": anteprima com'è su Discord e tutte le opzioni.
struct YeDiscordStylePage: View {
    @State private var style = YeDiscordStyle.current
    private let preview = YeDiscordPresence.shared.previewTrack()

    var body: some View {
        Form {
            Section { YeDiscordPreview(style: style, now: preview) }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

            Section("Testi") {
                YeTemplateField(title: "Prima riga", text: $style.line1)
                YeTemplateField(title: "Seconda riga", text: $style.line2)
                YeTemplateField(title: "Testo della copertina", text: $style.coverText)
            }

            Section("Mostra") {
                Toggle("Copertina", isOn: $style.showCover)
                Toggle("Barra del tempo", isOn: $style.showTime)
            }

            Section {
                YeDiscordButtonEditor(title: "Pulsante 1", kind: $style.button1, label: $style.button1Label, url: $style.button1URL)
                YeDiscordButtonEditor(title: "Pulsante 2", kind: $style.button2, label: $style.button2Label, url: $style.button2URL)
            } header: {
                Text("Pulsanti")
            } footer: {
                Text("I pulsanti li vedono gli altri, non tu (è una regola di Discord).")
            }

            Section {
                ForEach(yeSections.filter { $0.kind == .tracks }, id: \.key) { section in
                    let hidden = style.hiddenSections.contains(section.label)
                    Button {
                        if hidden { style.hiddenSections.removeAll { $0 == section.label } }
                        else { style.hiddenSections.append(section.label) }
                    } label: {
                        HStack {
                            Text("\(section.emoji)  \(section.label)").foregroundStyle(.primary)
                            Spacer()
                            if hidden { Image(systemName: "eye.slash.fill").foregroundStyle(.tint) }
                        }
                    }
                }
            } header: {
                Text("Sezioni private")
            } footer: {
                Text("Mentre ascolti queste sezioni il tuo stato non mostra niente.")
            }

            Section {
                Button("Ripristina", role: .destructive) { style = YeDiscordStyle() }
            }
        }
        .navigationTitle("Personalizza lo stato")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: style) { _, newValue in YeDiscordStyle.current = newValue }
    }
}

/// Campo di testo con i segnaposto da toccare.
private struct YeTemplateField: View {
    let title: LocalizedStringKey
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote).foregroundStyle(.secondary)
            TextField(title, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach([("{title}", "Titolo"), ("{artist}", "Artista"), ("{era}", "Era"), ("{section}", "Sezione")], id: \.0) { token, name in
                        Button("+ \(String(localized: String.LocalizationValue(name)))") {
                            text = text.isEmpty ? token : text + " · " + token
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    if !text.isEmpty {
                        Button("Svuota") { text = "" }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct YeDiscordButtonEditor: View {
    let title: LocalizedStringKey
    @Binding var kind: YeDiscordStyle.ButtonKind
    @Binding var label: String
    @Binding var url: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
            Picker(title, selection: $kind) {
                Text("Nessuno").tag(YeDiscordStyle.ButtonKind.none)
                Text("Ye Tracker").tag(YeDiscordStyle.ButtonKind.tracker)
                Text("Personalizzato").tag(YeDiscordStyle.ButtonKind.custom)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if kind == .custom {
                TextField("Testo del pulsante", text: $label)
                TextField("Link (https://…)", text: $url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        }
        .padding(.vertical, 4)
    }
}

/// Com'è la scheda dello stato su Discord (tema scuro di Discord).
private struct YeDiscordPreview: View {
    let style: YeDiscordStyle
    let now: YeDiscordPresence.NowPlaying

    var body: some View {
        let line1 = style.render(style.line1, now)
        let line2 = style.render(style.line2, now)
        let coverText = style.render(style.coverText, now)
        VStack(alignment: .leading, spacing: 10) {
            Text("IN ASCOLTO SU YE PLAYER").font(.caption.bold()).foregroundStyle(Color(white: 0.72))
            HStack(spacing: 12) {
                if style.showCover {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.27))
                        if let cover = now.cover, let url = URL(string: cover) {
                            YeRemoteImage(url: url, maxPoints: 64)
                        } else {
                            Image(systemName: "opticaldisc.fill").foregroundStyle(Color(white: 0.72))
                        }
                    }
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ye Player").font(.subheadline.bold()).foregroundStyle(.white)
                    if !line1.isEmpty { Text(line1).font(.footnote).foregroundStyle(Color(white: 0.86)).lineLimit(1) }
                    if !line2.isEmpty { Text(line2).font(.footnote).foregroundStyle(Color(white: 0.72)).lineLimit(1) }
                    if style.showCover, !coverText.isEmpty {
                        Text("Copertina: \(coverText)").font(.caption2).foregroundStyle(Color(white: 0.6)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            if style.showTime, now.duration > 0 {
                HStack(spacing: 8) {
                    Text(time(now.position)).font(.caption2).foregroundStyle(Color(white: 0.72))
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color(white: 0.32))
                            Capsule().fill(.white).frame(width: geo.size.width * min(1, now.position / now.duration))
                        }
                    }
                    .frame(height: 4)
                    Text(time(now.duration)).font(.caption2).foregroundStyle(Color(white: 0.72))
                }
            }
            ForEach(style.buttons(), id: \.label) { button in
                Text(button.label).font(.footnote.weight(.medium)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.32)))
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(red: 0.137, green: 0.141, blue: 0.157)))
    }

    private func time(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
