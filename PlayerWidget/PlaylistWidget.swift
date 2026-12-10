//
//  PlaylistWidget.swift
//  PlayerWidget
//
//  Ye Player: widget "Playlist" nello stile di "Ascoltati di recente" di Apple Music. Le ultime
//  playlist ascoltate con la loro copertina; un tocco apre la playlist nell'app. Lo sfondo prende
//  il colore della prima copertina, come il widget "In riproduzione".
//

import WidgetKit
import SwiftUI
import UIKit

// MARK: - Timeline

struct PlaylistWidgetEntry: TimelineEntry {
    let date: Date
    let playlists: [WidgetPlaylistData]
    let tint: Color
}

struct PlaylistWidgetProvider: TimelineProvider {
    static let fallbackTint = Color(red: 0.22, green: 0.20, blue: 0.24)

    func placeholder(in context: Context) -> PlaylistWidgetEntry {
        PlaylistWidgetEntry(
            date: Date(),
            playlists: [
                WidgetPlaylistData(id: "1", name: "Preferiti", trackCount: 25, colorHex: "", artworkPaths: []),
                WidgetPlaylistData(id: "2", name: "Grails", trackCount: 30, colorHex: "", artworkPaths: []),
                WidgetPlaylistData(id: "3", name: "In macchina", trackCount: 45, colorHex: "", artworkPaths: []),
            ],
            tint: Self.fallbackTint
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (PlaylistWidgetEntry) -> Void) {
        completion(currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PlaylistWidgetEntry>) -> Void) {
        completion(Timeline(entries: [currentEntry()], policy: .after(Date().addingTimeInterval(3600))))
    }

    private func currentEntry() -> PlaylistWidgetEntry {
        let playlists = PlaylistDataManager.shared.getPlaylists()
        let tint = playlists.first.flatMap { YePlaylistCover.firstImage(of: $0) }.map(YePlaylistCover.tint(for:)) ?? Self.fallbackTint
        return PlaylistWidgetEntry(date: Date(), playlists: playlists, tint: tint)
    }
}

// MARK: - Copertine

enum YePlaylistCover {
    static func load(_ filename: String) -> UIImage? {
        guard !filename.isEmpty, let container = YeAppGroup.containerURL,
              let data = try? Data(contentsOf: container.appendingPathComponent(filename)) else { return nil }
        return YeWidgetImage.load(data, maxPixels: 300)
    }

    /// La copertina scelta dall'utente oppure la prima delle copertine dei brani.
    static func firstImage(of playlist: WidgetPlaylistData) -> UIImage? {
        if let custom = playlist.customCoverImagePath, let image = load(custom) { return image }
        return playlist.artworkPaths.lazy.compactMap(load).first
    }

    /// Colore medio dell'immagine, scurito finché il testo bianco si legge bene.
    static func tint(for image: UIImage) -> Color {
        guard let cg = image.cgImage else { return PlaylistWidgetProvider.fallbackTint }
        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn: Bool = pixel.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return PlaylistWidgetProvider.fallbackTint }
        var r = Double(pixel[0]) / 255, g = Double(pixel[1]) / 255, b = Double(pixel[2]) / 255
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let scale = (luminance > 0.45 ? 0.45 / luminance : 1) * 0.92
        r *= scale; g *= scale; b *= scale
        return Color(red: r, green: g, blue: b)
    }
}

/// Copertina di una playlist: quella scelta, altrimenti il mosaico 2×2 delle copertine dei brani.
struct PlaylistCoverView: View {
    let playlist: WidgetPlaylistData
    let size: CGFloat

    var body: some View {
        Group {
            if let custom = playlist.customCoverImagePath, let image = YePlaylistCover.load(custom) {
                Image(uiImage: image).resizable().widgetAccentedRenderingMode(.fullColor).aspectRatio(contentMode: .fill)
            } else {
                let images = playlist.artworkPaths.compactMap(YePlaylistCover.load)
                if images.count >= 4 {
                    let half = size / 2
                    VStack(spacing: 0) {
                        HStack(spacing: 0) { tile(images[0], half); tile(images[1], half) }
                        HStack(spacing: 0) { tile(images[2], half); tile(images[3], half) }
                    }
                } else if let first = images.first {
                    Image(uiImage: first).resizable().widgetAccentedRenderingMode(.fullColor).aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Color.white.opacity(0.12)
                        Image(systemName: "music.note.list")
                            .font(.system(size: size * 0.32))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.1, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
    }

    private func tile(_ image: UIImage, _ side: CGFloat) -> some View {
        Image(uiImage: image).resizable().widgetAccentedRenderingMode(.fullColor)
            .aspectRatio(contentMode: .fill).frame(width: side, height: side).clipped()
    }
}

// MARK: - Views

struct PlaylistWidgetView: View {
    let entry: PlaylistWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if entry.playlists.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: "music.note.list").font(.system(size: 24)).foregroundStyle(.white.opacity(0.8))
                Spacer(minLength: 0)
                Text("Nessuna playlist").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Text("Creane una in Ye Player").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if family == .systemSmall, let playlist = entry.playlists.first {
            VStack(alignment: .leading, spacing: 2) {
                PlaylistCoverView(playlist: playlist, size: 84)
                Spacer(minLength: 6)
                Text(playlist.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1).widgetAccentable()
                Text(countText(playlist.trackCount)).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .widgetURL(URL(string: "yeplayer://playlist/\(playlist.id)"))
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("PLAYLIST")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                HStack(alignment: .top, spacing: 12) {
                    ForEach(entry.playlists.prefix(3), id: \.id) { playlist in
                        Link(destination: URL(string: "yeplayer://playlist/\(playlist.id)")!) {
                            VStack(alignment: .leading, spacing: 2) {
                                PlaylistCoverView(playlist: playlist, size: 88)
                                Text(playlist.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                                    .padding(.top, 4).widgetAccentable()
                                Text(countText(playlist.trackCount)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                            }
                            .frame(width: 88, alignment: .leading)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func countText(_ count: Int) -> String { count == 1 ? String(localized: "1 brano") : String(localized: "\(count) brani") }
}

// MARK: - Configuration

struct PlaylistWidget: Widget {
    let kind: String = "PlaylistWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PlaylistWidgetProvider()) { entry in
            PlaylistWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [entry.tint, entry.tint.mix(with: .black, by: 0.45)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
        }
        .configurationDisplayName("Playlist")
        .description("Le playlist che hai ascoltato di recente.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}
