import AVFoundation
import AVKit
import SwiftUI

/// Plein écran : charge la fiche, puis le lecteur Apple (défilement au pavé tactile, chapitres, langues, sous-titres).
struct PlayerScreen: View {
    let request: AppState.PlayRequest
    @EnvironmentObject var state: AppState
    @State private var detail: VideoDetail?
    @State private var error: String?

    var body: some View {
        ZStack {
            Color.black
            if let detail {
                PlayerController(detail: detail, start: request.start ?? detail.resume) { next in
                    // fin de la vidéo : la suivante de la chaîne, sinon retour
                    if let next { state.play(next) } else { state.playing = nil }
                }
            } else if let error {
                ErrorView(message: error) { state.playing = nil }
            } else {
                ProgressView().scaleEffect(1.6)
            }
        }
        .task(id: request.uid) {
            detail = nil
            do { detail = try await API.get("/api/tv/video/\(request.id)") } catch { self.error = error.localizedDescription }
        }
    }
}

struct PlayerController: UIViewControllerRepresentable {
    let detail: VideoDetail
    let start: Double
    var onEnd: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onEnd: onEnd) }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.allowsPictureInPicturePlayback = true
        context.coordinator.start(detail, start: start, in: vc)
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        if context.coordinator.current?.id != detail.id { context.coordinator.start(detail, start: start, in: vc) }
    }
    static func dismantleUIViewController(_ vc: AVPlayerViewController, coordinator: Coordinator) { coordinator.stop() }

    @MainActor
    final class Coordinator: NSObject {
        var current: VideoDetail?
        let player = AVPlayer()
        private var timeObs: Any?
        private var endObs: NSObjectProtocol?
        private var lastSave = Date.distantPast
        let onEnd: (String?) -> Void

        init(onEnd: @escaping (String?) -> Void) { self.onEnd = onEnd }

        func start(_ d: VideoDetail, start: Double, in vc: AVPlayerViewController) {
            save(force: true)
            current = d
            // le cookie de session accompagne aussi les requêtes du lecteur (listes HLS et segments)
            let asset = AVURLAsset(url: API.url(d.playback.hls), options: [AVURLAssetHTTPCookiesKey: API.cookies])
            let item = AVPlayerItem(asset: asset)
            item.preferredForwardBufferDuration = 30
            item.externalMetadata = metadata(d)
            if !d.chapters.isEmpty { item.navigationMarkerGroups = [chapters(d)] }
            player.replaceCurrentItem(with: item)
            vc.player = player
            if start > 5, !d.live { player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
            player.play()
            artwork(d, item: item)

            Live.shared.player = player
            Live.shared.now = (d.id, d.title, d.channel, d.live)
            Live.shared.publish()

            if let o = timeObs { player.removeTimeObserver(o) }
            timeObs = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 10, preferredTimescale: 1), queue: .main) { [weak self] _ in
                Task { @MainActor in self?.save() }
            }
            if let o = endObs { NotificationCenter.default.removeObserver(o) }
            endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.save(force: true, ended: true)
                    self.onEnd(self.current?.next.first(where: { !$0.isLive })?.id)
                }
            }
        }

        func stop() {
            save(force: true)
            if let o = timeObs { player.removeTimeObserver(o) }
            if let o = endObs { NotificationCenter.default.removeObserver(o) }
            player.pause()
            player.replaceCurrentItem(with: nil)
            Live.shared.player = nil
            Live.shared.now = nil
            Live.shared.publish()
        }

        /// Position partagée avec les autres appareils (rangée « Reprendre », bandeau « Reprendre ici »)
        private func save(force: Bool = false, ended: Bool = false) {
            guard let d = current, !d.live, force || Date().timeIntervalSince(lastSave) > 9 else { return }
            let t = player.currentTime().seconds, dur = player.currentItem?.duration.seconds ?? d.duration ?? 0
            guard t.isFinite, dur.isFinite, dur > 0, t > 1 || ended else { return }
            lastSave = Date()
            let pos = ended || t > dur - 15 ? 0 : t
            let body: [String: Any] = ["id": d.id, "t": pos, "d": dur, "title": d.title, "channel": d.channel ?? ""]
            Task { try? await API.post("/api/pos", body) }
        }

        private func meta(_ id: AVMetadataIdentifier, _ value: NSCopying & NSObjectProtocol) -> AVMetadataItem {
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = value
            m.extendedLanguageTag = "und"
            return m
        }
        private func metadata(_ d: VideoDetail) -> [AVMetadataItem] {
            var items = [meta(.commonIdentifierTitle, d.title as NSString)]
            if let c = d.channel { items.append(meta(.iTunesMetadataTrackSubTitle, c as NSString)) }
            if let desc = d.description, !desc.isEmpty { items.append(meta(.commonIdentifierDescription, String(desc.prefix(800)) as NSString)) }
            return items
        }
        private func artwork(_ d: VideoDetail, item: AVPlayerItem) {
            Task {
                for u in [d.image, d.imageFallback] {
                    guard let url = URL(string: u), let (data, resp) = try? await URLSession.shared.data(from: url),
                          (resp as? HTTPURLResponse)?.statusCode == 200, data.count > 2000 else { continue }
                    let art = meta(.commonIdentifierArtwork, data as NSData)
                    (art as? AVMutableMetadataItem)?.dataType = kCMMetadataBaseDataType_JPEG as String
                    item.externalMetadata.append(art)
                    return
                }
            }
        }
        /// Chapitres dans la barre de lecture (glisser vers le bas → Chapitres)
        private func chapters(_ d: VideoDetail) -> AVNavigationMarkersGroup {
            let total = d.duration ?? 0
            let groups: [AVTimedMetadataGroup] = d.chapters.enumerated().map { i, c in
                let end = i + 1 < d.chapters.count ? d.chapters[i + 1].start : total
                let range = CMTimeRange(start: CMTime(seconds: c.start, preferredTimescale: 600), end: CMTime(seconds: max(end, c.start + 1), preferredTimescale: 600))
                return AVTimedMetadataGroup(items: [meta(.commonIdentifierTitle, c.title as NSString)], timeRange: range)
            }
            return AVNavigationMarkersGroup(title: nil, timedNavigationMarkers: groups)
        }
    }
}
