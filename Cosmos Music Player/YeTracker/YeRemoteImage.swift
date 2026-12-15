import SwiftUI
import ImageIO
import CryptoKit
import AVFoundation

/// Immagini remote del tracker con cache in memoria e su disco e miniature ridotte.
///
/// `AsyncImage` nelle griglie lunghe annulla il download quando la cella esce dallo schermo e poi
/// resta vuota (era il motivo delle anteprime mancanti in Art, che si vedevano solo aprendole).
/// Qui il download continua anche fuori schermo, i fallimenti si riprovano e le immagini
/// (alcune pesano qualche MB) vengono ridotte alla dimensione che serve.
actor YeImageLoader {
    static let shared = YeImageLoader()

    private let memory = NSCache<NSString, UIImage>()
    /// L'ultima immagine caricata per ogni indirizzo, di qualunque misura: si mostra subito mentre
    /// arriva quella giusta (NSCache si può usare da ogni thread).
    nonisolated(unsafe) private static let latest: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 400
        return cache
    }()

    nonisolated static func alreadyLoaded(_ url: URL) -> UIImage? { latest.object(forKey: url as NSURL) }
    private var running: [String: Task<UIImage?, Never>] = [:]
    private let session: URLSession

    private init() {
        memory.countLimit = 400
        let config = URLSessionConfiguration.default
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YeTracker/images", isDirectory: true)
        config.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 512 << 20, directory: dir)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 60
        session = URLSession(configuration: config)
    }

    /// Miniature già pronte su disco: all'avvio le copertine compaiono subito, senza riscaricare
    /// e ridecodificare le immagini originali (alcune pesano qualche MB).
    nonisolated static let thumbDirectory: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YeTracker/thumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    nonisolated private static func thumbURL(for key: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return thumbDirectory.appendingPathComponent(hash + ".jpg")
    }

    func clearMemory() { memory.removeAllObjects(); Self.latest.removeAllObjects() }

    func image(for url: URL, maxPixel: CGFloat, video: Bool = false) async -> UIImage? {
        let key = "\(url.absoluteString)#\(Int(maxPixel))" as NSString
        if let cached = memory.object(forKey: key) { return cached }
        if let task = running[key as String] { return await task.value }
        let session = self.session
        let thumbFile = Self.thumbURL(for: key as String)
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            if let data = try? Data(contentsOf: thumbFile), let image = UIImage(data: data) {
                return image.preparingForDisplay() ?? image
            }
            if video {
                let frame = await Self.videoFrame(url: url, maxPixel: maxPixel)
                if let frame { try? frame.jpegData(compressionQuality: 0.85)?.write(to: thumbFile) }
                return frame
            }
            for attempt in 0..<3 {
                if let (data, response) = try? await session.data(from: url),
                   (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
                   let image = Self.downsample(data, maxPixel: maxPixel) {
                    try? image.jpegData(compressionQuality: 0.85)?.write(to: thumbFile, options: .atomic)
                    return image
                }
                try? await Task.sleep(for: .milliseconds(400 * (attempt + 1)))
            }
            return nil
        }
        running[key as String] = task
        let image = await task.value
        running[key as String] = nil
        if let image {
            memory.setObject(image, forKey: key)
            Self.latest.setObject(image, forKey: url as NSURL)
        }
        return image
    }

    /// Decodifica direttamente alla dimensione voluta, senza tenere in memoria l'immagine intera.
    nonisolated static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        let thumb = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixel),
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumb) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Un fotogramma del video, per le voci di Art che hanno solo un video.
    nonisolated static func videoFrame(url: URL, maxPixel: CGFloat) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        guard let (cg, _) = try? await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Immagine remota con dissolvenza all'arrivo. `maxPixel` è il lato massimo in punti della vista.
struct YeRemoteImage<Placeholder: View>: View {
    var url: URL?
    var maxPoints: CGFloat = 300
    var video = false
    @ViewBuilder var placeholder: () -> Placeholder
    @State private var image: UIImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else if let url, let ready = YeImageLoader.alreadyLoaded(url) {
                // Aprendo un'era la copertina della griglia c'è già: senza questo, durante lo zoom
                // si vedeva un riquadro vuoto finché non arrivava quella grande.
                Image(uiImage: ready)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            let loaded = await YeImageLoader.shared.image(for: url, maxPixel: maxPoints * scale, video: video)
            withAnimation(.easeOut(duration: 0.22)) { image = loaded }
        }
    }
}

extension YeRemoteImage where Placeholder == Color {
    init(url: URL?, maxPoints: CGFloat = 300, video: Bool = false) {
        self.init(url: url, maxPoints: maxPoints, video: video) { Color.secondary.opacity(0.15) }
    }
}

// MARK: - Player video nativo

import AVKit

/// Il player video di sistema a schermo intero (AVPlayerViewController): ruota in orizzontale
/// da solo, mentre il resto dell'app resta in verticale. Chiudendolo (X o swipe in basso) il video
/// continua nella barra del mini player; toccandola si riapre.
@MainActor
enum YeVideoPresenter {
    static func play(_ url: URL, title: String? = nil, thumbnail: URL? = nil) {
        YeVideoSession.shared.start(url: url, title: title, thumbnail: thumbnail)
        present()
    }

    /// Riapre a schermo intero il video della barra.
    static func present() {
        let session = YeVideoSession.shared
        // Il video è già nella finestrella sopra le altre app: basta chiuderla, si riapre da solo.
        guard !session.isInPictureInPicture else { return }
        guard let player = session.player, let top = topController() else { return }
        PlayerEngine.shared.pause()
        let controller = YeVideoController()
        controller.player = player
        controller.modalPresentationStyle = .fullScreen
        // Uscendo dall'app il video continua nella finestrella, come su Android.
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.delegate = session
        YeOrientation.setLandscapeAllowed(true)
        top.present(controller, animated: true) { player.play() }
    }

    static func topController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}

final class YeVideoController: AVPlayerViewController {
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Il video non si ferma: resta nella barra del mini player.
        YeOrientation.setLandscapeAllowed(false)
    }
}

/// Il video aperto per ultimo, che resta nella barra del mini player dopo averlo chiuso.
@MainActor
@Observable
final class YeVideoSession: NSObject {
    static let shared = YeVideoSession()

    private(set) var player: AVPlayer?
    private(set) var title: String?
    private(set) var thumbnail: URL?
    private(set) var url: URL?
    var isPlaying = false
    var isActive: Bool { player != nil }
    /// Il video è nella finestrella di sistema (Picture in Picture).
    fileprivate(set) var isInPictureInPicture = false
    private var observation: NSKeyValueObservation?
    private var musicTask: Task<Void, Never>?

    private override init() { super.init() }

    func start(url: URL, title: String?, thumbnail: URL?) {
        if self.url == url, player != nil { return }
        stop()
        let player = AVPlayer(url: url)
        player.allowsExternalPlayback = false        // niente pulsante di casting
        player.isMuted = YeTestMute.isMuted     // muto solo nei test sul simulatore
        self.player = player
        self.url = url
        self.title = title
        self.thumbnail = thumbnail
        observation = player.observe(\.timeControlStatus, options: [.initial, .new]) { player, _ in
            let playing = player.timeControlStatus != .paused
            Task { @MainActor in YeVideoSession.shared.isPlaying = playing }
        }
        // Se riparte la musica il video va in pausa.
        musicTask = Task { @MainActor [weak self] in
            for await playing in PlayerEngine.shared.$isPlaying.values where playing {
                self?.player?.pause()
            }
        }
    }

    func togglePlay() {
        guard let player else { return }
        if isPlaying {
            player.pause()
        } else {
            PlayerEngine.shared.pause()
            player.play()
        }
    }

    func stop() {
        player?.pause()
        observation = nil
        musicTask?.cancel()
        player = nil
        url = nil
        title = nil
        thumbnail = nil
        isPlaying = false
    }
}

extension YeVideoSession: @MainActor AVPlayerViewControllerDelegate {
    func playerViewControllerWillStartPictureInPicture(_ controller: AVPlayerViewController) { isInPictureInPicture = true }

    func playerViewControllerDidStopPictureInPicture(_ controller: AVPlayerViewController) { isInPictureInPicture = false }

    func playerViewController(_ controller: AVPlayerViewController, failedToStartPictureInPictureWithError error: any Error) {
        isInPictureInPicture = false
    }

    /// Dalla finestrella si torna al video a schermo intero.
    func playerViewController(
        _ controller: AVPlayerViewController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        guard controller.presentingViewController == nil, let top = YeVideoPresenter.topController() else {
            completionHandler(true)
            return
        }
        YeOrientation.setLandscapeAllowed(true)
        top.present(controller, animated: true) { completionHandler(true) }
    }
}

/// La barra del video nel mini player: copertina con il simbolo del video, titolo, play/pausa, chiudi.
struct YeVideoMiniBar: View {
    var compact = false
    @State private var session = YeVideoSession.shared

    var body: some View {
        HStack(spacing: 10) {
            Button { YeVideoPresenter.present() } label: {
                HStack(spacing: 10) {
                    ZStack {
                        YeRemoteImage(url: session.thumbnail ?? session.url, maxPoints: 48, video: session.thumbnail == nil) { Color.black }
                        Image(systemName: "play.rectangle.fill").font(.caption).foregroundStyle(.white).shadow(radius: 2)
                    }
                    .frame(width: compact ? 32 : 46, height: compact ? 32 : 46)
                    .clipShape(RoundedRectangle(cornerRadius: compact ? 6 : 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(session.title ?? String(localized: "Video")).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text("Video").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Riapri il video"))

            Button { session.togglePlay() } label: {
                Image(systemName: session.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(session.isPlaying ? Text("Pausa") : Text("Riproduci"))

            Button { withAnimation(.smooth) { session.stop() } } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Chiudi il video"))
        }
        .padding(.horizontal, compact ? 12 : 10)
        .padding(.vertical, compact ? 0 : 8)
    }
}
