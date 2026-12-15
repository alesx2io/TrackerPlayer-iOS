import SwiftUI
@preconcurrency import GRDB

/// Dati di un brano corretti a mano. Stanno a parte, perché i brani del tracker si riscrivono a ogni
/// ascolto con i dati del sito: così la correzione resta.
struct YeTrackEdit: Codable, Hashable, Sendable {
    var title: String?
    var artist: String?
    var album: String?
    var year: Int?
}

enum YeTrackEdits {
    static let key = "ye.track.edits"

    nonisolated static var all: [String: YeTrackEdit] {
        get {
            guard let data = UserDefaults.standard.data(forKey: key) else { return [:] }
            return (try? JSONDecoder().decode([String: YeTrackEdit].self, from: data)) ?? [:]
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    /// Applica le correzioni ai brani appena scritti nella libreria.
    nonisolated static func apply(to rows: [Track]) {
        let edits = all
        guard !edits.isEmpty else { return }
        for row in rows { if let edit = edits[row.stableId] { try? write(edit, to: row) } }
    }

    /// Scrive la correzione nella libreria, con artista e album collegati.
    nonisolated static func write(_ edit: YeTrackEdit, to track: Track) throws {
        let db = DatabaseManager.shared
        var row = track
        row.id = nil
        if let title = edit.title { row.title = title }
        if let year = edit.year { row.year = year }
        let oldAlbum = track.albumId.flatMap { id in try? db.read { try Album.fetchOne($0, key: id) } }
        var artistName = edit.artist
        if artistName == nil, edit.album != nil { artistName = oldAlbum?.albumArtist }
        if let name = edit.artist { row.artistId = try db.upsertArtist(name: name).id }
        if let album = edit.album ?? (edit.artist != nil ? oldAlbum?.title : nil) {
            row.albumId = try db.upsertAlbum(title: album, artistId: row.artistId, year: row.year, albumArtist: artistName ?? oldAlbum?.albumArtist).id
        }
        let artists = row.artistId.map { [$0] } ?? []
        if edit.artist != nil {
            try db.upsertTrackWithArtistRelationships(row, trackArtistIds: artists, albumArtistIds: artists)
        } else {
            try db.upsertTracks([row])
        }
    }
}

/// "Modifica dati": titolo, artista, album e anno del brano nella libreria. Il file non cambia.
struct YeTrackEditor: View {
    var track: Track
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var year = ""
    @State private var original = YeTrackEdit()
    @State private var error: String?

    private var isEdited: Bool { YeTrackEdits.all[track.stableId] != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Titolo") { TextField("Titolo", text: $title).multilineTextAlignment(.trailing) }
                    LabeledContent("Artista") { TextField("Artista", text: $artist).multilineTextAlignment(.trailing) }
                    LabeledContent("Album") { TextField("Album", text: $album).multilineTextAlignment(.trailing) }
                    LabeledContent("Anno") { TextField("Anno", text: $year).multilineTextAlignment(.trailing).keyboardType(.numberPad) }
                } footer: {
                    Text("Cambia come il brano si vede nella libreria e nel player. Il file e il tracker restano come sono.")
                }
                if isEdited, track.stableId.hasPrefix("yetracker:") {
                    Section {
                        Button("Torna ai dati del tracker", role: .destructive, action: reset)
                    } footer: {
                        Text("I dati del sito tornano al prossimo ascolto dal Tracker.")
                    }
                }
            }
            .navigationTitle("Modifica dati")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva", action: save).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .alert("Modifica non riuscita", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {} message: { Text(error ?? "") }
        }
        .onAppear(perform: load)
    }

    private func load() {
        let db = DatabaseManager.shared
        title = track.title
        artist = (try? db.getArtistDisplayName(forTrackStableId: track.stableId, fallbackArtistId: track.artistId)) ?? ""
        album = track.albumId.flatMap { id in try? db.read { try Album.fetchOne($0, key: id) } }?.title ?? ""
        year = track.year.map(String.init) ?? ""
        original = YeTrackEdit(title: title, artist: artist, album: album, year: track.year)
    }

    private func save() {
        func changed(_ value: String, _ old: String?) -> String? {
            let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty || value == old ? nil : value
        }
        // Solo i campi cambiati: gli altri continuano a seguire il tracker.
        var edit = YeTrackEdits.all[track.stableId] ?? YeTrackEdit()
        if let value = changed(title, original.title) { edit.title = value }
        if let value = changed(artist, original.artist) { edit.artist = value }
        if let value = changed(album, original.album) { edit.album = value }
        if let value = Int(year), value != original.year, (1900...2100).contains(value) { edit.year = value }
        guard edit != YeTrackEdits.all[track.stableId] ?? YeTrackEdit() else { dismiss(); return }
        do {
            try YeTrackEdits.write(edit, to: track)
            YeTrackEdits.all[track.stableId] = edit
            PlayerEngine.shared.yeTrackWasEdited(track.stableId)
            NotificationCenter.default.post(name: NSNotification.Name("LibraryNeedsRefresh"), object: nil)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func reset() {
        YeTrackEdits.all[track.stableId] = nil
        dismiss()
    }
}
