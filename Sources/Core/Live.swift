import AVFoundation
import Foundation

/// Canal en direct avec les autres appareils (SSE /api/live) : l'Apple TV publie ce qu'elle lit et obéit à la télécommande
/// (PWA Video sur l'iPhone) : lecture, pause, avance/recul, saut à un instant, ouverture d'une vidéo.
@MainActor
final class Live {
    static let shared = Live()

    let device: String = {
        if let d = UserDefaults.standard.string(forKey: "video.device") { return d }
        let d = UUID().uuidString
        UserDefaults.standard.set(d, forKey: "video.device")
        return d
    }()
    let name = "Apple TV"

    /// Lecteur en cours (renseigné par PlayerView)
    weak var player: AVPlayer?
    var now: (id: String, title: String, channel: String?, live: Bool)?

    private var task: Task<Void, Never>?
    private var publishTimer: Timer?

    func connect() {
        guard task == nil, API.isPaired else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.listen()
                try? await Task.sleep(nanoseconds: 4_000_000_000) // reconnexion
            }
        }
        publishTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in Task { @MainActor in Live.shared.publish() } }
    }
    func disconnect() {
        task?.cancel()
        task = nil
        publishTimer?.invalidate()
        publishTimer = nil
    }

    private func listen() async {
        var c = URLComponents(url: API.url("/api/live"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "dev", value: device), URLQueryItem(name: "name", value: name)]
        var r = URLRequest(url: c.url!)
        r.timeoutInterval = 3600
        r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        guard let (bytes, resp) = try? await API.session.bytes(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
        do {
            for try await line in bytes.lines {
                guard line.hasPrefix("data: "), let d = line.dropFirst(6).data(using: .utf8),
                      let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                if m["type"] as? String == "cmd" { handle(m) }
                if m["type"] as? String == "replaced" { return }
            }
        } catch {}
    }

    private func handle(_ m: [String: Any]) {
        let action = m["action"] as? String ?? ""
        let value = (m["value"] as? Double) ?? (m["value"] as? Int).map(Double.init)
        let t = (m["t"] as? Double) ?? 0
        switch action {
        case "play": player?.play()
        case "pause": player?.pause()
        case "toggle": if let p = player { p.rate == 0 ? p.play() : p.pause() }
        case "seekBy": if let p = player, let v = value { p.seek(to: CMTime(seconds: max(0, p.currentTime().seconds + v), preferredTimescale: 600)) }
        case "seek": if let p = player, let v = value ?? Optional(t) { p.seek(to: CMTime(seconds: v, preferredTimescale: 600)) }
        case "open": if let id = m["id"] as? String { AppState.shared.play(id, from: t) }
        case "stop": AppState.shared.playing = nil
        default: break
        }
        publish()
    }

    /// Publie l'état de lecture (bandeau « En cours sur Apple TV », télécommande)
    func publish() {
        guard API.isPaired else { return }
        var state: Any = NSNull()
        if let n = now, let p = player {
            let t = p.currentTime().seconds, d = p.currentItem?.duration.seconds ?? 0
            state = ["id": n.id, "title": n.title, "channel": n.channel ?? "", "t": t.isFinite ? t : 0, "d": d.isFinite ? d : 0, "playing": p.rate != 0, "live": n.live] as [String: Any]
        }
        let body: [String: Any] = ["dev": device, "state": state]
        Task { try? await API.post("/api/live/state", body) }
    }
}
