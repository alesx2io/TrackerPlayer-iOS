import SwiftUI

// MARK: - Barra di avanzamento

/// Barra di avanzamento del player negli stili di Ye Player. Si trascina per spostarsi nel brano.
struct YeProgressBar: View {
    var style: YeProgressStyle
    var progress: Double
    var accent: Color
    var onSeek: (Double) async -> Void

    @State private var dragFraction: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shown: Double { dragFraction ?? progress }

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            ZStack(alignment: .leading) {
                switch style {
                case .wave: wave(width: width, height: geo.size.height)
                case .glass: glassDrop(width: width, height: geo.size.height)
                case .thick: bar(width: width, height: dragFraction == nil ? 9 : 13, fill: accent)
                case .cosmos: bar(width: width, height: dragFraction == nil ? 8 : 12, fill: accent, idleOpacity: 1)
                // Apple Music: sottile e semitrasparente, al tocco si allarga e diventa bianca piena.
                case .apple: bar(width: width, height: dragFraction == nil ? 4 : 12, fill: .white, idleOpacity: 0.55)
                }
            }
            .frame(width: width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let f = max(0, min(1, value.location.x / width))
                        if dragFraction == nil { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { dragFraction = f }
                    }
                    .onEnded { _ in
                        let target = dragFraction ?? progress
                        Task {
                            await onSeek(target)
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { dragFraction = nil }
                        }
                    }
            )
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Avanzamento"))
        .accessibilityValue(Text("\(Int(progress * 100))%"))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 0.05 : -0.05
            Task { await onSeek(max(0, min(1, progress + step))) }
        }
    }

    private func bar(width: CGFloat, height: CGFloat, fill: Color, idleOpacity: Double = 0.9) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.22))
            Capsule().fill(fill.opacity(dragFraction == nil ? idleOpacity : 1))
                .frame(width: max(height, width * shown))
        }
        .frame(height: height)
        // Niente animazione implicita: il valore arriva già a ogni fotogramma dal player.
    }

    /// Liquid Glass "Goccia": binario di vetro senza bordi, riempimento bianco e una goccia di vetro
    /// sulla posizione che si gonfia quando trascini. Il vetro è lo stesso del resto dell'app, quindi
    /// segue intensità, tinta e lo stile classico scelti nelle impostazioni.
    private func glassDrop(width: CGFloat, height: CGFloat) -> some View {
        let dragging = dragFraction != nil
        let trackHeight: CGFloat = dragging ? 14 : 10
        let knob = dragging ? CGSize(width: 36, height: 28) : CGSize(width: 26, height: 20)
        let played = width * shown
        return ZStack(alignment: .leading) {
            Color.clear
                .frame(width: width, height: trackHeight)
                .modifier(YeGlassSurface(shape: Capsule()))
            Capsule().fill(.white.opacity(dragging ? 0.95 : 0.85))
                .frame(width: max(trackHeight, played), height: trackHeight)
            Color.clear
                .frame(width: knob.width, height: knob.height)
                .modifier(YeGlassSurface(shape: Capsule()))
                .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
                .offset(x: min(max(0, played - knob.width / 2), width - knob.width))
        }
        .frame(height: height)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: dragging)
    }

    private func wave(width: CGFloat, height: CGFloat) -> some View {
        let played = width * shown
        return ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.22))
                .frame(width: max(0, width - played), height: 4)
                .offset(x: played)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || dragFraction != nil)) { context in
                let phase = context.date.timeIntervalSinceReferenceDate * 4
                let amplitude: CGFloat = dragFraction == nil ? 3.5 : 0
                Path { path in
                    let mid = height / 2
                    path.move(to: CGPoint(x: 0, y: mid))
                    stride(from: 0, through: Double(played), by: 2).forEach { x in
                        path.addLine(to: CGPoint(x: x, y: mid + amplitude * sin(x / 9 - phase)))
                    }
                }
                .stroke(accent, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            Circle().fill(.white)
                .frame(width: dragFraction == nil ? 12 : 18, height: dragFraction == nil ? 12 : 18)
                .offset(x: max(0, played - 6))
        }
    }
}

// MARK: - Informazioni sul brano in riproduzione

extension TrackerModel {
    /// Il brano del tracker corrispondente a un brano della libreria (dalle sezioni già caricate).
    func versionInfo(stableId: String) -> (YeTrack, YeEra, YeTab, String)? {
        guard stableId.hasPrefix("yetracker:") else { return nil }
        if let cached = infoCache[stableId] { return cached }
        let fileId = String(stableId.dropFirst("yetracker:".count))
        let keys = [selected] + loads.keys.filter { $0 != selected }
        for key in keys {
            guard case .ready(let eras, let tab)? = loads[key] else { continue }
            for era in eras {
                for track in era.allTracks where (track.links ?? []).contains(where: { $0.contains(fileId) }) {
                    infoCache[stableId] = (track, era, tab, key)
                    return (track, era, tab, key)
                }
            }
        }
        return nil
    }
}

/// Le informazioni della versione in riproduzione (dal player: pulsante, menu o swipe verso l'alto).
struct YeNowPlayingInfoSheet: View {
    var track: Track?
    @State private var model = TrackerModel.shared

    var body: some View {
        if let track, let info = model.versionInfo(stableId: track.stableId) {
            YeTrackInfoSheet(track: info.0, era: info.1, tab: info.2, sectionKey: info.3)
        } else {
            NavigationStack {
                ContentUnavailableView {
                    Label("Nessuna informazione", systemImage: "info.circle")
                } description: {
                    Text("Apri la sezione del tracker da cui viene il brano per vederne le informazioni.")
                }
                .navigationTitle("Versione")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}

// MARK: - Informazioni sotto il player

/// Le informazioni della versione in riproduzione, come continuazione del player: si raggiungono
/// scorrendo verso l'alto, senza aprire un'altra finestra (come i crediti in Apple Music).
struct YeInlineVersionInfo: View {
    var track: Track
    @State private var model = TrackerModel.shared
    @State private var downloads = YeDownloadCenter.shared
    @State private var viewer: YeViewerRequest?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let (yeTrack, era, tab, sectionKey) = model.versionInfo(stableId: track.stableId) {
                card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(yeTrack.title).font(.title3.weight(.semibold))
                        if let credits = yeTrack.name.credits, !credits.isEmpty {
                            Text(credits.joined(separator: " · ")).font(.subheadline).foregroundStyle(.white.opacity(0.7))
                        }
                        Text(yeTrack.era ?? era.name).font(.caption).foregroundStyle(.white.opacity(0.6))
                        YeChips(values: [yeTrack.quality, yeTrack.availableLength, yeTrack.releaseType, yeTrack.trackLength,
                                         yeTrack.bpm.map { "\($0) BPM" }])
                            .padding(.top, 4)
                    }
                }

                if let alts = yeTrack.name.altTitles, !alts.isEmpty {
                    section("Altri titoli") {
                        ForEach(alts, id: \.self) { Text($0).font(.callout) }
                    }
                }

                if let notes = yeTrack.notes, !notes.isEmpty {
                    section("Descrizione") {
                        Text(notes).font(.callout).textSelection(.enabled)
                    }
                }

                let dates: [(String, String)] = [("Data del file", yeTrack.fileDate), ("Leak", yeTrack.leakDate), ("Uscita", yeTrack.releaseDate)]
                    .compactMap { label, value in value.flatMap { $0.isEmpty ? nil : (label, $0) } }
                if !dates.isEmpty || !(yeTrack.ogFilename ?? "").isEmpty {
                    section("Dettagli") {
                        ForEach(dates, id: \.0) { row(LocalizedStringKey($0.0), $0.1) }
                        if let og = yeTrack.ogFilename, !og.isEmpty { row("File originale", og) }
                    }
                }

                let visual = yeTrack.mediaFiles(tab.fileMap).filter { $0.kind == .video || $0.kind == .image }
                if !visual.isEmpty {
                    section("Video e immagini") {
                        ForEach(visual) { file in
                            Button {
                                if file.kind == .video {
                                    YeVideoPresenter.play(file.url, title: yeTrack.title)
                                } else {
                                    let images = visual.filter { $0.kind == .image }
                                    viewer = YeViewerRequest(items: images.map { YeViewerItem(file: $0, title: yeTrack.title) },
                                                             start: images.firstIndex(of: file) ?? 0)
                                }
                            } label: {
                                Label(file.fileName, systemImage: file.kind == .video ? "play.rectangle.fill" : "photo.fill")
                                    .font(.callout)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                let audio = yeTrack.audioFiles(tab.fileMap)
                if !audio.isEmpty {
                    section("File audio") {
                        ForEach(audio) { file in
                            HStack {
                                // Il nome del file apre la pagina originale in Safari.
                                Link(destination: file.originalLink) {
                                    HStack(spacing: 10) {
                                        Image(systemName: "arrow.up.right.square").foregroundStyle(.white.opacity(0.8))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(file.fileName).font(.callout).lineLimit(2).foregroundStyle(.white)
                                            Text([file.mime, file.size > 0 ? ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file) : ""]
                                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                                .font(.caption).foregroundStyle(.white.opacity(0.6))
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                Spacer()
                                downloadButton(file, track: yeTrack, era: era, sectionKey: sectionKey)
                            }
                        }
                    }
                }

                if !yeTrack.externalLinks.isEmpty {
                    section("Link") {
                        ForEach(yeTrack.externalLinks, id: \.self) { url in
                            Link(destination: url) {
                                Label(url.host() ?? url.absoluteString, systemImage: "arrow.up.right.square").font(.callout)
                            }
                        }
                    }
                }
            } else if track.stableId.hasPrefix("yetracker:") {
                // La sezione da cui viene il brano si sta caricando.
                ProgressView().tint(.white).frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .padding(.top, 4)
        .foregroundStyle(.white)
        // Carica da sola la sezione del tracker da cui viene il brano (dopo un riavvio non è in memoria).
        .task(id: track.stableId) { model.loadSection(forStableId: track.stableId, genre: track.genre) }
        .fullScreenCover(item: $viewer) { YeMediaViewer(items: $0.items, start: $0.start) }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.65))
                .padding(.leading, 4)
            card { VStack(alignment: .leading, spacing: 10) { content() } }
        }
    }

    private func row(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.callout)
            Spacer(minLength: 12)
            Text(value).font(.callout).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.trailing)
        }
    }

    @ViewBuilder
    private func downloadButton(_ file: YeMediaFile, track: YeTrack, era: YeEra, sectionKey: String) -> some View {
        switch downloads.state(file.id) {
        case .downloaded:
            Button(role: .destructive) { downloads.remove(file.id) } label: {
                Image(systemName: "checkmark.circle.fill").font(.title3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Scaricato, tocca per rimuovere"))
        case .downloading(let p):
            YeProgressRing(value: p).frame(width: 24, height: 24)
                .onTapGesture { downloads.cancel(file.id) }
        case .none, .failed:
            Button {
                downloads.download(file: file, track: track, era: era, section: yeSection(for: sectionKey).label)
            } label: { Image(systemName: "arrow.down.circle").font(.title3) }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Scarica"))
        }
    }
}


extension TrackerModel {
    /// Carica la sezione da cui viene il brano, se non c'è già, così le sue informazioni sono pronte.
    func loadSection(forStableId stableId: String, genre: String?) {
        guard stableId.hasPrefix("yetracker:"), versionInfo(stableId: stableId) == nil else { return }
        let key = yeSections.first { $0.label == genre }?.key ?? "main"
        load(key)
        // Le sezioni trasversali (Best Of, Recent...) contengono brani anche di Unreleased.
        if key != "main" { load("main") }
    }
}
