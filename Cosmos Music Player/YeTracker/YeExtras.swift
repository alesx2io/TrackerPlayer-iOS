import SwiftUI
import AVKit

// MARK: - Modelli delle sezioni senza brani

/// Stessa struttura a gruppi di `/api/tab/<key>`, ma con voci di tipo diverso.
struct YeSectionTab<T: Decodable & Sendable>: Decodable, Sendable {
    var eras: [YeGroup<T>]?
    var files: [String: YeFile]?
    var fileMap: [String: YeFile] { files ?? [:] }
    var entries: [T] { (eras ?? []).flatMap { $0.tracks ?? [] } }
}

struct YeGroup<T: Decodable & Sendable>: Decodable, Sendable {
    var name: String?
    var timeline: String?
    var description: String?
    var tracks: [T]?
}

struct YeArtEntry: Decodable, Sendable, Hashable {
    var era: String?
    var name: String?
    var notes: String?
    var designer: String?
    var artType: String?
    var image: String?
    var projectType: String?
    var use: String?
    var links: [String]?

    enum CodingKeys: String, CodingKey {
        case era, name, notes, designer, image, use, links
        case artType = "art_type", projectType = "project_type"
    }
}

struct YeTracklistEntry: Decodable, Sendable, Hashable {
    var era: String?
    var name: String?
    var tracklist: String?
    var image: String?
    var dateMade: String?
    var quality: String?
    var source: String?
    var links: [String]?

    enum CodingKeys: String, CodingKey {
        case era, name, tracklist, image, quality, source, links
        case dateMade = "date_made"
    }

    var title: String { (name ?? "").split(separator: "\n").first.map(String.init) ?? "???" }
    var subtitle: String? {
        let lines = (name ?? "").split(separator: "\n").dropFirst()
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }
}

struct YeGroupBuyEntry: Decodable, Sendable, Hashable {
    var era: String?
    var name: YeTrackName?
    var notes: String?
    var price: String?
    var startDate: String?
    var endDate: String?
    var gbType: String?
    var finished: String?
    var year: String?
    var links: [String]?

    enum CodingKeys: String, CodingKey {
        case era, name, notes, price, finished, year, links
        case startDate = "start_date", endDate = "end_date", gbType = "gb_type"
    }

    var title: String { name?.title ?? name?.raw ?? "???" }

    /// Colore dello stato: in corso, completata, rielaborata, fallita.
    var statusColor: Color {
        switch (finished ?? "").lowercased() {
        case let s where s.contains("ongoing"): return .orange
        case "yes": return .green
        case let s where s.hasPrefix("no"): return .red
        case let s where s.contains("finish") || s.contains("success") || s.contains("complete"): return .green
        case let s where s.contains("rework"): return .blue
        case let s where s.contains("fail") || s.contains("cancel"): return .red
        default: return .secondary
        }
    }
}

/// Un brano e i campionamenti che usa.
struct YeSampleEntry: Decodable, Sendable, Hashable {
    var era: String?
    var name: YeTrackName?
    var sources: [YeSampleSource]?
    var links: [String]?
    var status: String?

    var title: String { name?.title?.nilIfEmpty ?? name?.raw ?? "???" }
    var subtitle: String? { name?.altTitles?.joined(separator: " ").nilIfEmpty }

    /// I campionamenti con il link giusto. Il sito a volte ripete lo stesso link su più voci e ne
    /// lascia uno fuori; `links` invece li ha tutti nell'ordine giusto: in quel caso si usa l'ordine.
    var linkedSources: [(source: YeSampleSource, url: URL?)] {
        let sources = sources ?? [], links = links ?? []
        let used = Set(sources.compactMap(\.link))
        let byOrder = sources.count == links.count && links.contains { !used.contains($0) }
        return sources.enumerated().map { index, source in
            (source, (byOrder ? links[index] : source.link).flatMap(URL.init(string:)))
        }
    }
}

struct YeSampleSource: Decodable, Sendable, Hashable {
    var source: String?
    var type: String?
    var link: String?
}

/// File imgur.gg collegati a una voce qualsiasi (stessa logica dei brani).
func yeMediaFiles(links: [String]?, files: [String: YeFile]) -> [YeMediaFile] {
    YeTrack(name: YeTrackName(), links: links).mediaFiles(files)
}

func yeExternalLinks(_ links: [String]?) -> [URL] {
    YeTrack(name: YeTrackName(), links: links).externalLinks
}

/// Raggruppa le voci per era, mantenendo l'ordine del tracker.
func yeGroupedByEra<T>(_ items: [T], era: (T) -> String?) -> [(String, [T])] {
    var order: [String] = []
    var groups: [String: [T]] = [:]
    for item in items {
        let key = era(item)?.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? String(localized: "Altre")
        if groups[key] == nil { order.append(key) }
        groups[key, default: []].append(item)
    }
    return order.map { ($0, groups[$0] ?? []) }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Caricamento

@MainActor
@Observable
final class YeExtraLoader<T: Decodable & Sendable> {
    enum State { case loading, ready(YeSectionTab<T>), failed(String) }
    var state: State = .loading
    let key: String

    init(key: String) { self.key = key }

    func load(refresh: Bool = false) async {
        if refresh { state = .loading }
        do {
            let tab = try await YeTrackerRepository.shared.extra(key, as: T.self, refresh: refresh)
            state = .ready(tab)
        } catch {
            if case .ready = state { return }
            state = .failed(error.localizedDescription)
        }
    }
}

/// Contenuto della scheda Tracker per una sezione senza brani.
struct YeExtraSectionView: View {
    var section: YeSection
    var query: String

    var body: some View {
        switch section.kind {
        case .art: YeArtSectionView(query: query)
        case .tracklists: YeTracklistsSectionView(query: query)
        case .groupbuys: YeGroupBuysSectionView(query: query)
        case .samples: YeSamplesSectionView(query: query)
        case .tracks: EmptyView()
        }
    }
}

private struct YeExtraStateView<T: Decodable & Sendable, Content: View>: View {
    var loader: YeExtraLoader<T>
    @ViewBuilder var content: (YeSectionTab<T>) -> Content

    var body: some View {
        switch loader.state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 300)
        case .failed(let message):
            ContentUnavailableView {
                Label("Impossibile caricare il tracker", systemImage: "wifi.exclamationmark")
            } description: { Text(message) } actions: {
                Button("Riprova") { Task { await loader.load(refresh: true) } }.yeGlassButton(prominent: true)
            }
        case .ready(let tab):
            content(tab)
        }
    }
}

private struct YeEraHeader: View {
    var title: String
    var count: Int
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.bold())
            Spacer()
            Text("\(count)").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 6)
    }
}

// MARK: - Art

struct YeArtSectionView: View {
    var query: String
    @State private var loader = YeExtraLoader<YeArtEntry>(key: "art")
    @State private var viewer: YeViewerRequest?

    var body: some View {
        YeExtraStateView(loader: loader) { tab in
            let q = query.lowercased()
            let entries = tab.entries.filter { e in
                q.isEmpty || [e.name, e.era, e.projectType, e.designer].compactMap { $0?.lowercased() }.contains { $0.contains(q) }
            }
            let items = entries.map { YeViewerItem(art: $0, files: tab.fileMap) }
            let indexOf = Dictionary(entries.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("\(entries.count) immagini").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 20)
                ForEach(yeGroupedByEra(entries) { $0.era }, id: \.0) { era, group in
                    YeEraHeader(title: era, count: group.count)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6)], spacing: 6) {
                        ForEach(group, id: \.self) { entry in
                            Button {
                                viewer = YeViewerRequest(items: items, start: indexOf[entry] ?? 0)
                            } label: {
                                YeArtThumb(item: items[indexOf[entry] ?? 0])
                            }
                            .buttonStyle(YePressStyle())
                            .yeEntrance()
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
        .task(id: TrackerModel.shared.extraVersion) { await loader.load() }
        .fullScreenCover(item: $viewer) { request in
            YeMediaViewer(items: request.items, start: request.start)
        }
    }
}

private struct YeArtThumb: View {
    var item: YeViewerItem
    var body: some View {
        Color.secondary.opacity(0.12)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                // Le voci che hanno solo un video mostrano un fotogramma del video.
                YeRemoteImage(url: item.thumbnail ?? (item.isVideo ? item.url : nil), maxPoints: 130,
                              video: item.thumbnail == nil && item.isVideo) {
                    Image(systemName: item.isVideo ? "film" : "photo").foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if item.isVideo {
                    Image(systemName: "play.circle.fill").font(.title3).foregroundStyle(.white).shadow(radius: 3).padding(6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityLabel(item.title)
    }
}

// MARK: - Tracklists

struct YeTracklistsSectionView: View {
    var query: String
    @State private var loader = YeExtraLoader<YeTracklistEntry>(key: "tracklists")
    @State private var selected: YeTracklistEntry?

    var body: some View {
        YeExtraStateView(loader: loader) { tab in
            let q = query.lowercased()
            let entries = tab.entries.filter { e in
                q.isEmpty || [e.name, e.era, e.tracklist].compactMap { $0?.lowercased() }.contains { $0.contains(q) }
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("\(entries.count) scalette").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 20)
                ForEach(yeGroupedByEra(entries) { $0.era }, id: \.0) { era, group in
                    YeEraHeader(title: era, count: group.count)
                    ForEach(group, id: \.self) { entry in
                        Button { selected = entry } label: { row(entry) }
                            .buttonStyle(.plain)
                            .yeEntrance()
                    }
                }
            }
            .sheet(item: $selected) { entry in
                YeTracklistSheet(entry: entry, files: tab.fileMap)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
        .task(id: TrackerModel.shared.extraVersion) { await loader.load() }
    }

    private func row(_ entry: YeTracklistEntry) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary)
                if let image = entry.image.flatMap(URL.init(string:)) {
                    YeRemoteImage(url: image, maxPoints: 48) { Color.clear }
                } else {
                    Image(systemName: "list.number").foregroundStyle(.secondary)
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title).font(.body.weight(.medium)).lineLimit(1)
                if let sub = entry.subtitle { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                YeChips(values: [entry.dateMade, entry.quality])
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 20).padding(.vertical, 7)
        .contentShape(Rectangle())
    }
}

extension YeTracklistEntry: Identifiable { var id: Int { hashValue } }
extension YeGroupBuyEntry: Identifiable { var id: Int { hashValue } }

struct YeTracklistSheet: View {
    var entry: YeTracklistEntry
    var files: [String: YeFile]
    @State private var viewer: YeViewerRequest?

    var body: some View {
        NavigationStack {
            List {
                if let image = entry.image.flatMap(URL.init(string:)) {
                    Section {
                        Button {
                            viewer = YeViewerRequest(items: [YeViewerItem(imageURL: image, title: entry.title, subtitle: entry.era, notes: entry.tracklist)], start: 0)
                        } label: {
                            AsyncImage(url: image) { $0.resizable().scaledToFit() } placeholder: { ProgressView().frame(height: 160) }
                                .frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    }
                }
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.title).font(.headline)
                        if let sub = entry.subtitle { Text(sub).font(.subheadline).foregroundStyle(.secondary) }
                        if let era = entry.era { Text(era).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                if let text = entry.tracklist, !text.isEmpty {
                    Section("Scaletta") {
                        YeTracklistText(text: text)
                    }
                }
                let details: [(String, String)] = [("Data", entry.dateMade), ("Qualità", entry.quality), ("Fonte", entry.source)]
                    .compactMap { label, value in value.flatMap { $0.isEmpty ? nil : (label, $0) } }
                if !details.isEmpty {
                    Section("Dettagli") {
                        ForEach(details, id: \.0) { LabeledContent(LocalizedStringKey($0.0), value: $0.1) }
                    }
                }
                YeMediaSections(links: entry.links, files: files, title: entry.title, viewer: $viewer)
            }
            .navigationTitle("Scaletta")
            .navigationBarTitleDisplayMode(.inline)
        }
        .fullScreenCover(item: $viewer) { YeMediaViewer(items: $0.items, start: $0.start) }
    }
}

/// La scaletta: le righe numerate ("#1.", "#?.") in colonna, il resto come testo.
private struct YeTracklistText: View {
    var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    Color.clear.frame(height: 2)
                } else if let match = trimmed.firstMatch(of: /^#?(\d+|\?)\.\s*(.*)$/) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(String(match.1)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: 26, alignment: .trailing)
                        Text(String(match.2)).font(.body)
                    }
                } else {
                    Text(trimmed).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .textSelection(.enabled)
        .padding(.vertical, 4)
    }
}

// MARK: - Groupbuys

struct YeGroupBuysSectionView: View {
    var query: String
    @State private var loader = YeExtraLoader<YeGroupBuyEntry>(key: "groupbuys")
    @State private var selected: YeGroupBuyEntry?

    var body: some View {
        YeExtraStateView(loader: loader) { tab in
            let q = query.lowercased()
            let groups = (tab.eras ?? []).map { group in
                (group.name ?? "", (group.tracks ?? []).filter { e in
                    q.isEmpty || [e.title, e.era, e.notes].compactMap { $0?.lowercased() }.contains { $0.contains(q) }
                })
            }.filter { !$0.1.isEmpty }
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("\(groups.reduce(0) { $0 + $1.1.count }) raccolte fondi").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 20)
                ForEach(groups, id: \.0) { year, entries in
                    YeEraHeader(title: year, count: entries.count)
                    ForEach(entries, id: \.self) { entry in
                        Button { selected = entry } label: { row(entry) }
                            .buttonStyle(.plain)
                            .yeEntrance()
                    }
                }
            }
            .sheet(item: $selected) { entry in
                YeGroupBuySheet(entry: entry, files: tab.fileMap)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
        .task(id: TrackerModel.shared.extraVersion) { await loader.load() }
    }

    private func row(_ entry: YeGroupBuyEntry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "dollarsign.circle.fill")
                .font(.title2)
                .foregroundStyle(entry.statusColor)
                .frame(width: 48, height: 48)
                .background(entry.statusColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title).font(.body.weight(.medium)).lineLimit(2)
                Text([entry.era, entry.startDate].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 4) {
                    if let finished = entry.finished, !finished.isEmpty {
                        Text(finished).font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .foregroundStyle(entry.statusColor)
                            .background(entry.statusColor.opacity(0.15), in: Capsule())
                    }
                    YeChips(values: [entry.gbType])
                }
            }
            Spacer(minLength: 0)
            if let price = entry.price {
                Text(price).font(.subheadline.weight(.semibold).monospacedDigit())
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 7)
        .contentShape(Rectangle())
    }
}

struct YeGroupBuySheet: View {
    var entry: YeGroupBuyEntry
    var files: [String: YeFile]
    @State private var viewer: YeViewerRequest?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.title).font(.headline)
                        if let era = entry.era { Text(era).font(.subheadline).foregroundStyle(.secondary) }
                        HStack {
                            if let finished = entry.finished {
                                Text(finished).font(.caption.weight(.semibold))
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .foregroundStyle(entry.statusColor)
                                    .background(entry.statusColor.opacity(0.15), in: Capsule())
                            }
                            Spacer()
                            if let price = entry.price { Text(price).font(.title3.weight(.bold).monospacedDigit()) }
                        }
                    }
                }
                let details: [(String, String)] = [("Inizio", entry.startDate), ("Fine", entry.endDate), ("Tipo", entry.gbType), ("Anno", entry.year)]
                    .compactMap { label, value in value.flatMap { $0.isEmpty ? nil : (label, $0) } }
                if !details.isEmpty {
                    Section("Dettagli") {
                        ForEach(details, id: \.0) { LabeledContent(LocalizedStringKey($0.0), value: $0.1) }
                    }
                }
                if let notes = entry.notes, !notes.isEmpty {
                    Section("Descrizione") { Text(notes).font(.callout).textSelection(.enabled) }
                }
                YeMediaSections(links: entry.links, files: files, title: entry.title, viewer: $viewer)
            }
            .navigationTitle("Raccolta fondi")
            .navigationBarTitleDisplayMode(.inline)
        }
        .fullScreenCover(item: $viewer) { YeMediaViewer(items: $0.items, start: $0.start) }
    }
}

// MARK: - Samples

struct YeSamplesSectionView: View {
    var query: String
    @State private var loader = YeExtraLoader<YeSampleEntry>(key: "samples")

    var body: some View {
        YeExtraStateView(loader: loader) { tab in
            let q = query.trimmingCharacters(in: .whitespaces).lowercased()
            let entries = tab.entries.filter { e in
                q.isEmpty || ([e.name?.raw, e.era] + (e.sources ?? []).map(\.source))
                    .compactMap { $0?.lowercased() }.contains { $0.contains(q) }
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("\(entries.count) brani con campionamenti").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 20)
                ForEach(yeGroupedByEra(entries) { $0.era }, id: \.0) { era, group in
                    YeEraHeader(title: era, count: group.count)
                    ForEach(group, id: \.self) { entry in
                        YeSampleRow(entry: entry).yeEntrance()
                    }
                }
            }
        }
        .task(id: TrackerModel.shared.extraVersion) { await loader.load() }
    }
}

/// Il brano e sotto i suoi campionamenti; quelli con un link si aprono nel browser.
private struct YeSampleRow: View {
    var entry: YeSampleEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title).font(.body.weight(.medium))
                    if let sub = entry.subtitle { Text(sub).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                YeChips(values: [entry.status]).fixedSize()
            }
            .accessibilityElement(children: .combine)
            ForEach(Array(entry.linkedSources.enumerated()), id: \.offset) { _, item in
                let source = item.source
                if let url = item.url {
                    Link(destination: url) { label(source, linked: true) }.buttonStyle(.plain)
                } else {
                    label(source, linked: false)
                }
            }
            Divider().padding(.top, 6)
        }
        .padding(.horizontal, 20).padding(.top, 8)
    }

    private func label(_ source: YeSampleSource, linked: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: linked ? "arrow.up.right.square" : "waveform")
                .foregroundStyle(linked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(source.source?.nilIfEmpty ?? "???").font(.subheadline)
                if let type = source.type?.nilIfEmpty { Text(type).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// File multimediali e link di una voce: immagini e video si aprono nel visualizzatore,
/// l'audio si può ascoltare in anteprima.
struct YeMediaSections: View {
    var links: [String]?
    var files: [String: YeFile]
    var title: String
    @Binding var viewer: YeViewerRequest?
    var includeAudio = true

    var body: some View {
        let media = yeMediaFiles(links: links, files: files)
        let visual = media.filter { $0.kind == .image || $0.kind == .video }
        let audio = includeAudio ? media.filter { $0.kind == .audio } : []
        if !visual.isEmpty || !audio.isEmpty {
            Section(includeAudio ? ("File" as LocalizedStringKey) : "Video e immagini") {
                ForEach(visual) { file in
                    Button {
                        if file.kind == .video {
                            YeVideoPresenter.play(file.url, title: title)
                        } else {
                            let items = visual.filter { $0.kind == .image }.map { YeViewerItem(file: $0, title: title) }
                            viewer = YeViewerRequest(items: items, start: visual.filter { $0.kind == .image }.firstIndex(of: file) ?? 0)
                        }
                    } label: {
                        Label(file.fileName, systemImage: file.kind == .video ? "play.rectangle.fill" : "photo.fill")
                    }
                }
                ForEach(audio) { file in
                    Button {
                        viewer = YeViewerRequest(items: [YeViewerItem(file: file, title: title)], start: 0)
                    } label: {
                        Label(file.fileName, systemImage: "waveform")
                    }
                }
            }
        }
        let external = yeExternalLinks(links)
        if !external.isEmpty {
            Section("Link") {
                ForEach(external, id: \.self) { url in
                    Link(destination: url) { Label(url.host() ?? url.absoluteString, systemImage: "arrow.up.right.square") }
                }
            }
        }
    }
}

// MARK: - Visualizzatore di immagini e video

struct YeViewerItem: Identifiable, Hashable {
    var id = UUID()
    var url: URL
    var thumbnail: URL?
    var isVideo: Bool
    var isAudio = false
    var title: String
    var subtitle: String?
    var notes: String?
    var details: [String] = []

    init(imageURL: URL, title: String, subtitle: String? = nil, notes: String? = nil) {
        url = imageURL
        thumbnail = imageURL
        isVideo = false
        self.title = title
        self.subtitle = subtitle
        self.notes = notes
    }

    init(file: YeMediaFile, title: String) {
        url = file.url
        thumbnail = file.kind == .image ? file.url : nil
        isVideo = file.kind == .video
        isAudio = file.kind == .audio
        self.title = title
        subtitle = file.fileName
    }

    /// Una voce di Art: l'immagine del tracker, oppure il primo file imgur.gg (anche video).
    init(art: YeArtEntry, files: [String: YeFile]) {
        let media = yeMediaFiles(links: art.links, files: files)
        let video = media.first { $0.kind == .video }
        let image = art.image.flatMap(URL.init(string:)) ?? media.first { $0.kind == .image }?.url
        url = video?.url ?? image ?? URL(string: "https://yetracker.cc")!
        thumbnail = image
        isVideo = video != nil
        title = (art.name ?? "").split(separator: "\n").first.map(String.init) ?? "Art"
        subtitle = art.era
        notes = art.notes
        details = [art.projectType, art.artType, art.designer.map { "Design: \($0)" }, art.use].compactMap { $0 }.filter { !$0.isEmpty }
    }
}

struct YeViewerRequest: Identifiable {
    var id = UUID()
    var items: [YeViewerItem]
    var start: Int
}

/// A schermo intero, come Foto: scorri tra le immagini, pizzica o tocca due volte per ingrandire,
/// trascina in basso per chiudere. I video si riproducono con il player di sistema.
struct YeMediaViewer: View {
    var items: [YeViewerItem]
    @State var start: Int
    @Environment(\.dismiss) private var dismiss
    @State private var showInfo = true
    @State private var dragDown: CGFloat = 0

    init(items: [YeViewerItem], start: Int) {
        self.items = items
        _start = State(initialValue: start)
    }

    var body: some View {
        let current = items.indices.contains(start) ? items[start] : nil
        ZStack {
            Color.black.opacity(1 - min(0.6, dragDown / 500)).ignoresSafeArea()
            TabView(selection: $start) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    page(item, isCurrent: index == start)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            .offset(y: dragDown)
            .simultaneousGesture(
                DragGesture(minimumDistance: 30)
                    .onChanged { v in if v.translation.height > 0 && abs(v.translation.width) < v.translation.height { dragDown = v.translation.height } }
                    .onEnded { v in
                        if v.translation.height > 140 { dismiss() } else { withAnimation(.spring) { dragDown = 0 } }
                    }
            )
            .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { showInfo.toggle() } }

            if showInfo, let current {
                VStack {
                    HStack {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44)
                        }
                        .modifier(YeViewerButton())
                        .accessibilityLabel("Chiudi")
                        Spacer()
                        if items.count > 1 {
                            Text("\(start + 1) di \(items.count)").font(.subheadline.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .modifier(YeViewerButton())
                        }
                        Spacer()
                        ShareLink(item: current.url) {
                            Image(systemName: "square.and.arrow.up").font(.headline).frame(width: 44, height: 44)
                        }
                        .modifier(YeViewerButton())
                    }
                    .padding(.horizontal)
                    Spacer()
                    if !current.isVideo {
                        info(current)
                    }
                }
                .foregroundStyle(.white)
                .transition(.opacity)
            }
        }
        .statusBarHidden(!showInfo)
        .onAppear { PlayerEngine.shared.pause() }
    }

    @ViewBuilder
    private func page(_ item: YeViewerItem, isCurrent: Bool) -> some View {
        if item.isVideo {
            // Il video si apre nel player di sistema, che ruota in orizzontale.
            Button { YeVideoPresenter.play(item.url, title: item.title, thumbnail: item.thumbnail) } label: {
                ZStack {
                    YeRemoteImage(url: item.thumbnail ?? item.url, maxPoints: 600, video: item.thumbnail == nil) { Color.black }
                        .scaledToFit()
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 72))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.35))
                        .shadow(radius: 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(YePressStyle())
            .accessibilityLabel(Text("Guarda il video"))
        } else if item.isAudio {
            YeVideoPage(url: item.url, isCurrent: isCurrent, audioOnly: true, title: item.title)
        } else {
            YeZoomableImage(url: item.url)
        }
    }

    private func info(_ item: YeViewerItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.title).font(.headline)
            if let subtitle = item.subtitle { Text(subtitle).font(.subheadline).opacity(0.8) }
            if !item.details.isEmpty { Text(item.details.joined(separator: " · ")).font(.caption).opacity(0.7) }
            if let notes = item.notes, !notes.isEmpty {
                ScrollView { Text(notes).font(.callout).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 120)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.top, 36).padding(.bottom, 16)
        // Il testo resta leggibile anche sopra le immagini chiare.
        .background(LinearGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .black.opacity(0.8), location: 0.3),
            .init(color: .black.opacity(0.9), location: 1),
        ], startPoint: .top, endPoint: .bottom).ignoresSafeArea(edges: .bottom))
    }
}

private struct YeViewerButton: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.clear.interactive(), in: .capsule)
        } else {
            content.background(.ultraThinMaterial, in: Capsule())
        }
    }
}

/// Immagine ingrandibile: pizzica, trascina, doppio tocco.
struct YeZoomableImage: View {
    var url: URL
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFit()
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { v in scale = min(5, max(1, lastScale * v.magnification)) }
                            .onEnded { _ in
                                lastScale = scale
                                if scale <= 1 { withAnimation(.spring) { offset = .zero; lastOffset = .zero } }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .onChanged { v in
                                guard scale > 1 else { return }
                                offset = CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height)
                            }
                            .onEnded { _ in lastOffset = offset },
                        including: scale > 1 ? .all : .subviews
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                            if scale > 1 { scale = 1; offset = .zero } else { scale = 2.5 }
                            lastScale = scale
                            lastOffset = offset
                        }
                    }
            case .failure:
                Image(systemName: "photo.badge.exclamationmark").font(.largeTitle).foregroundStyle(.white.opacity(0.6))
            default:
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Pagina video (o anteprima audio) con i controlli di sistema (AVKit).
private struct YeVideoPage: View {
    var url: URL
    var isCurrent: Bool
    var audioOnly: Bool
    var title: String
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player) {
                    if audioOnly {
                        VStack(spacing: 12) {
                            Image(systemName: "waveform").font(.system(size: 64)).foregroundStyle(.white.opacity(0.8))
                            Text(title).font(.headline).foregroundStyle(.white)
                        }
                    }
                }
            } else {
                ProgressView().tint(.white)
            }
        }
        .onAppear {
            if player == nil {
                let new = AVPlayer(url: url)
                // Niente pulsante di casting/AirPlay sul video: non serve.
                new.allowsExternalPlayback = false
                new.isMuted = YeTestMute.factor == 0   // muto solo nei test sul simulatore
                player = new
            }
            if isCurrent { player?.play() }
        }
        .onChange(of: isCurrent) { _, current in
            if current { player?.play() } else { player?.pause() }
        }
        .onDisappear { player?.pause() }
    }
}
