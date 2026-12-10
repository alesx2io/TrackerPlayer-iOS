//
//  PlayerWidget.swift
//  PlayerWidget
//
//  Ye Player: widget "In riproduzione" in stile Apple Music. Lo sfondo prende il colore della
//  copertina (come la pagina dell'album nell'app) e i pulsanti precedente, play/pausa e successivo
//  funzionano dalla Home senza aprire l'app (vedi YeWidgetControls.swift).
//

import WidgetKit
import SwiftUI
import AppIntents
import UIKit

// MARK: - Stile

/// Come mostrare la copertina. Sono due widget distinti nella galleria e non un'opzione di "Modifica
/// widget": quella passa dai metadati degli App Intents, che con l'app ri-firmata possono non essere
/// trovati, e allora iOS lascia il widget sullo scheletro grigio.
enum YeNowPlayingStyle: String {
    case artwork
    case fullBleed
}

// MARK: - Timeline

struct WidgetEntry: TimelineEntry {
    let date: Date
    let trackData: WidgetTrackData?
    let artwork: UIImage?
    /// Colore principale della copertina, già scurito quanto basta per il testo bianco.
    let tint: Color
    var style: YeNowPlayingStyle = .artwork
}

struct PlayerWidgetProvider: TimelineProvider {
    let style: YeNowPlayingStyle
    private static let fallbackTint = Color(red: 0.22, green: 0.20, blue: 0.24)

    func placeholder(in context: Context) -> WidgetEntry {
        WidgetEntry(
            date: Date(),
            trackData: WidgetTrackData(trackId: "placeholder", title: String(localized: "Brano"), artist: "Kanye West", isPlaying: true, backgroundColorHex: ""),
            artwork: nil,
            tint: Self.fallbackTint
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (WidgetEntry) -> Void) {
        completion(currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetEntry>) -> Void) {
        YeAppGroup.captureWidgetErrors()
        let entry = currentEntry()
        YeAppGroup.recordWidgetRun("now playing \(style.rawValue) \(context.family)", entry.trackData == nil ? "no song" : (entry.artwork == nil ? "no cover" : "ok"))
        // L'app aggiorna il widget a ogni cambio di brano o di stato; questo è solo un ripiego.
        let next = Date().addingTimeInterval(entry.trackData?.isPlaying == true ? 15 * 60 : 60 * 60)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func currentEntry() -> WidgetEntry {
        let track = WidgetDataManager.shared.getCurrentTrack()
        let image = track == nil ? nil : WidgetDataManager.shared.getArtwork().flatMap { YeWidgetImage.load($0) }
        return WidgetEntry(
            date: Date(),
            trackData: track,
            artwork: image,
            tint: image.map(Self.tint(for:)) ?? Self.fallbackTint,
            style: style
        )
    }

    /// Colore medio della copertina, scurito finché il testo bianco si legge bene.
    private static func tint(for image: UIImage) -> Color {
        guard let cg = image.cgImage else { return fallbackTint }
        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn: Bool = pixel.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return fallbackTint }
        var r = Double(pixel[0]) / 255, g = Double(pixel[1]) / 255, b = Double(pixel[2]) / 255
        // Luminanza percepita: oltre 0,45 il bianco non si legge, quindi si scurisce.
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let scale = (luminance > 0.45 ? 0.45 / luminance : 1) * 0.92
        r *= scale; g *= scale; b *= scale
        return Color(red: r, green: g, blue: b)
    }
}

// MARK: - Views

struct PlayerWidgetView: View {
    let entry: WidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch (family, entry.style == .fullBleed && entry.artwork != nil) {
            case (.systemSmall, true): SmallFullBleedView(entry: entry)
            case (_, true): MediumFullBleedView(entry: entry)
            case (.systemSmall, false): SmallNowPlayingView(entry: entry)
            default: MediumNowPlayingView(entry: entry)
            }
        }
        .widgetURL(URL(string: "yeplayer://player"))
    }
}

/// La copertina (o un segnaposto) con gli angoli e l'ombra delle copertine di Apple Music.
private struct WidgetArtwork: View {
    let image: UIImage?
    let size: CGFloat
    let corner: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .widgetAccentedRenderingMode(.fullColor)
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.white.opacity(0.12)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.36, weight: .regular))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
    }
}

/// Precedente, play/pausa, successivo: i simboli e le proporzioni dei controlli di Apple Music.
/// (Niente Liquid Glass: `glassEffect` nei widget non viene disegnato e fa sparire i pulsanti.)
private struct TransportControls: View {
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: 0) {
            Button(intent: YeWidgetPreviousIntent()) { symbol("backward.fill", size: 20) }
            Button(intent: YeWidgetPlayPauseIntent()) {
                symbol(isPlaying ? "pause.fill" : "play.fill", size: 26)
                    .contentTransition(.symbolEffect(.replace))
            }
            Button(intent: YeWidgetNextIntent()) { symbol("forward.fill", size: 20) }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .widgetAccentable()
    }

    private func symbol(_ name: String, size: CGFloat) -> some View {
        Image(systemName: name)
            .font(.system(size: size))
            .frame(maxWidth: .infinity, minHeight: 36)
            .contentShape(Rectangle())
    }
}

/// Medio: copertina a sinistra, titolo e artista a destra, comandi sotto, sfondo del colore della copertina.
struct MediumNowPlayingView: View {
    let entry: WidgetEntry

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            WidgetArtwork(image: entry.artwork, size: 126, corner: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.trackData?.isPlaying == true ? "IN RIPRODUZIONE" : "IN PAUSA")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Text(entry.trackData?.title ?? String(localized: "Nessun brano"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .widgetAccentable()
                Text(entry.trackData?.artist ?? String(localized: "Apri Ye Player per ascoltare"))
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if entry.trackData != nil {
                    TransportControls(isPlaying: entry.trackData?.isPlaying == true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
    }
}

/// Piccolo: copertina in alto a sinistra, play/pausa in alto a destra, titolo e artista in basso.
struct SmallNowPlayingView: View {
    let entry: WidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                WidgetArtwork(image: entry.artwork, size: 64, corner: 9)
                Spacer(minLength: 0)
                if entry.trackData != nil {
                    Button(intent: YeWidgetPlayPauseIntent()) {
                        Image(systemName: entry.trackData?.isPlaying == true ? "pause.fill" : "play.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(entry.tint)
                            .frame(width: 36, height: 36)
                            .background(.white, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .widgetAccentable()
                }
            }
            Spacer(minLength: 6)
            Text(entry.trackData?.title ?? String(localized: "Nessun brano"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .widgetAccentable()
            Text(entry.trackData?.artist ?? String(localized: "Apri Ye Player"))
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Copertina a tutto schermo: l'immagine riempie il widget, una sfumatura scura in basso tiene
/// leggibili titolo e comandi (come le schede "In riproduzione" di Apple Music).
private struct FullBleedBackground: View {
    let image: UIImage
    var body: some View {
        GeometryReader { geo in
            Image(uiImage: image)
                .resizable()
                .widgetAccentedRenderingMode(.fullColor)
                .aspectRatio(contentMode: .fill)
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .overlay(
                    LinearGradient(
                        colors: [.black.opacity(0.0), .black.opacity(0.15), .black.opacity(0.7)],
                        startPoint: .top, endPoint: .bottom
                    )
                )
        }
    }
}

struct SmallFullBleedView: View {
    let entry: WidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer(minLength: 0)
                Button(intent: YeWidgetPlayPauseIntent()) {
                    Image(systemName: entry.trackData?.isPlaying == true ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(.ultraThinMaterial, in: Circle())
                        .environment(\.colorScheme, .dark)
                }
                .buttonStyle(.plain)
                .widgetAccentable()
            }
            Spacer(minLength: 0)
            Text(entry.trackData?.title ?? "")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                .shadow(color: .black.opacity(0.4), radius: 3)
                .widgetAccentable()
            Text(entry.trackData?.artist ?? "")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                .shadow(color: .black.opacity(0.4), radius: 3)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct MediumFullBleedView: View {
    let entry: WidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.trackData?.isPlaying == true ? "IN RIPRODUZIONE" : "IN PAUSA")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
                .shadow(color: .black.opacity(0.4), radius: 3)
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.trackData?.title ?? "")
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                        .widgetAccentable()
                    Text(entry.trackData?.artist ?? "")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                }
                .shadow(color: .black.opacity(0.4), radius: 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                TransportControls(isPlaying: entry.trackData?.isPlaying == true)
                    .frame(width: 150)
                    .shadow(color: .black.opacity(0.4), radius: 3)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Configuration

/// Copertina piccola, sfondo del suo colore.
struct PlayerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PlayerWidget", provider: PlayerWidgetProvider(style: .artwork)) { entry in
            PlayerWidgetView(entry: entry).containerBackground(for: .widget) { NowPlayingBackground(entry: entry) }
        }
        .configurationDisplayName("In riproduzione")
        .description("Il brano che stai ascoltando, con i comandi per mettere in pausa e cambiare brano.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

/// La copertina riempie tutto il widget.
struct PlayerCoverWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PlayerCoverWidget", provider: PlayerWidgetProvider(style: .fullBleed)) { entry in
            PlayerWidgetView(entry: entry).containerBackground(for: .widget) { NowPlayingBackground(entry: entry) }
        }
        .configurationDisplayName("In riproduzione, copertina intera")
        .description("La copertina riempie il widget, con titolo e comandi sopra.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

private struct NowPlayingBackground: View {
    let entry: WidgetEntry

    var body: some View {
        if entry.style == .fullBleed, let artwork = entry.artwork {
            FullBleedBackground(image: artwork)
        } else {
            // Colore della copertina in alto che scurisce verso il basso, come la pagina dell'album
            // nell'app. Nelle Home tinte o trasparenti di iOS 26 il sistema lo toglie.
            LinearGradient(colors: [entry.tint, entry.tint.mix(with: .black, by: 0.45)], startPoint: .top, endPoint: .bottom)
        }
    }
}
