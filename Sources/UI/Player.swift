import AVFoundation
import MediaPlayer
import SwiftUI

/// Plein écran : charge la fiche puis notre lecteur (interface Video, pas celle d'Apple).
struct PlayerScreen: View {
    let request: AppState.PlayRequest
    @EnvironmentObject var state: AppState
    @StateObject private var model = PlayerModel()
    @State private var error: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if model.detail != nil {
                PlayerView(model: model)
            } else if let error {
                ErrorView(message: error) { state.playing = nil }
            } else {
                ProgressView().scaleEffect(1.6)
            }
        }
        .task(id: request.uid) {
            do {
                let d: VideoDetail = try await API.get("/api/tv/video/\(request.id)")
                model.load(d, start: request.start ?? d.resume)
            } catch { self.error = error.localizedDescription }
        }
        .onDisappear { model.stop() }
    }
}

// ---------- modèle : AVPlayer, temps, pistes audio, positions partagées, vidéo suivante
@MainActor
final class PlayerModel: ObservableObject {
    let player = AVPlayer()
    @Published var detail: VideoDetail?
    @Published var time: Double = 0
    @Published var duration: Double = 0
    @Published var playing = false
    @Published var buffering = true
    @Published var failed: String?
    @Published var audioOptions: [AVMediaSelectionOption] = []
    @Published var audioSelected: AVMediaSelectionOption?
    @Published var rate: Float = 1
    @Published var ended = false

    private var timeObs: Any?
    private var obs: [NSKeyValueObservation] = []
    private var endObs: NSObjectProtocol?
    private var lastSave = Date.distantPast

    var next: TVItem? { detail?.next.first { !$0.isLive } }
    var isLive: Bool { detail?.live ?? false }
    var chapter: Chapter? { detail?.chapters.last { $0.start <= time + 0.5 } }

    func load(_ d: VideoDetail, start: Double) {
        save(force: true)
        detail = d
        failed = nil
        ended = false
        time = start
        duration = d.duration ?? 0
        buffering = true
        let asset = AVURLAsset(url: API.url(d.playback.hls), options: [AVURLAssetHTTPCookiesKey: API.cookies])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 30
        player.replaceCurrentItem(with: item)
        player.automaticallyWaitsToMinimizeStalling = true
        if start > 5, !d.live { player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
        player.playImmediately(atRate: rate)

        obs = [
            item.observe(\.status) { [weak self] it, _ in
                Task { @MainActor in
                    guard let self else { return }
                    if it.status == .failed { self.failed = (it.error as NSError?)?.localizedFailureReason ?? it.error?.localizedDescription ?? "Lecture impossible" }
                    if it.status == .readyToPlay { self.loadAudio(it) }
                }
            },
            player.observe(\.timeControlStatus) { [weak self] p, _ in
                Task { @MainActor in
                    self?.playing = p.timeControlStatus != .paused
                    self?.buffering = p.timeControlStatus == .waitingToPlayAtSpecifiedRate
                    Live.shared.publish()
                    self?.nowPlaying()
                }
            },
        ]
        if let o = timeObs { player.removeTimeObserver(o) }
        timeObs = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            Task { @MainActor in
                guard let self else { return }
                self.time = t.seconds.isFinite ? t.seconds : 0
                if let d = self.player.currentItem?.duration.seconds, d.isFinite, d > 0 { self.duration = d }
                self.save()
            }
        }
        if let o = endObs { NotificationCenter.default.removeObserver(o) }
        endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.save(force: true, ended: true)
                self.ended = true
                if let n = self.next { AppState.shared.play(n.id) } else { AppState.shared.playing = nil }
            }
        }
        Live.shared.player = player
        Live.shared.now = (d.id, d.title, d.channel, d.live)
        Live.shared.publish()
        nowPlaying()
    }

    func stop() {
        save(force: true)
        if let o = timeObs { player.removeTimeObserver(o); timeObs = nil }
        if let o = endObs { NotificationCenter.default.removeObserver(o) }
        obs = []
        player.pause()
        player.replaceCurrentItem(with: nil)
        Live.shared.player = nil
        Live.shared.now = nil
        Live.shared.publish()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func toggle() { playing ? player.pause() : player.playImmediately(atRate: rate) }
    func seek(to t: Double) {
        let c = max(0, min(t, duration > 0 ? duration - 1 : t))
        time = c
        player.seek(to: CMTime(seconds: c, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    func seek(by d: Double) { seek(to: time + d) }
    func setRate(_ r: Float) { rate = r; if playing { player.rate = r } }

    private func loadAudio(_ item: AVPlayerItem) {
        Task {
            guard let g = try? await item.asset.loadMediaSelectionGroup(for: .audible) else { return }
            audioOptions = g.options
            audioSelected = item.currentMediaSelection.selectedMediaOption(in: g)
        }
    }
    func selectAudio(_ o: AVMediaSelectionOption) {
        guard let item = player.currentItem else { return }
        Task {
            guard let g = try? await item.asset.loadMediaSelectionGroup(for: .audible) else { return }
            item.select(o, in: g)
            audioSelected = o
        }
    }

    /// Position partagée avec les autres appareils (rangée « Reprendre », bandeau « Reprendre ici »)
    private func save(force: Bool = false, ended: Bool = false) {
        guard let d = detail, !d.live, force || Date().timeIntervalSince(lastSave) > 10 else { return }
        guard duration > 0, time > 1 || ended else { return }
        lastSave = Date()
        let pos = ended || time > duration - 15 ? 0 : time
        let body: [String: Any] = ["id": d.id, "t": pos, "d": duration, "title": d.title, "channel": d.channel ?? ""]
        Task { try? await API.post("/api/pos", body) }
    }

    /// Centre de contrôle / Siri : titre, chaîne, temps
    private func nowPlaying() {
        guard let d = detail else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: d.title, MPMediaItemPropertyArtist: d.channel ?? "",
            MPMediaItemPropertyPlaybackDuration: duration, MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? Double(rate) : 0,
        ]
    }
}

// ---------- boutons du lecteur : verre, blanc quand ils ont le focus, sans l'agrandissement automatique de tvOS
struct PlayerButtonStyle: ButtonStyle {
    var round = false
    func makeBody(configuration: Configuration) -> some View { Inner(configuration: configuration, round: round) }
    struct Inner: View {
        let configuration: ButtonStyleConfiguration
        let round: Bool
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color.black : Color.white)
                .background {
                    if round { Circle().fill(focused ? AnyShapeStyle(Color.white) : AnyShapeStyle(.ultraThinMaterial)) }
                    else { Capsule().fill(focused ? AnyShapeStyle(Color.white) : AnyShapeStyle(.ultraThinMaterial)) }
                }
                .scaleEffect(configuration.isPressed ? 0.94 : focused ? 1.05 : 1)
                .shadow(color: .black.opacity(focused ? 0.35 : 0), radius: 12, y: 6)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
    }
}

// ---------- surface vidéo
struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer
    final class V: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var pl: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> V {
        let v = V()
        v.pl.player = player
        v.pl.videoGravity = .resizeAspect
        v.backgroundColor = .black
        return v
    }
    func updateUIView(_ v: V, context: Context) { v.pl.player = player }
}

// ---------- interface du lecteur
struct PlayerView: View {
    @ObservedObject var model: PlayerModel
    @EnvironmentObject var state: AppState
    @State private var controls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrub: Double?          // instant visé pendant l'avance rapide
    @State private var scrubTask: Task<Void, Never>?
    @State private var scrubStep: Double = 10
    @State private var panel: Panel?
    @State private var recs = false   // rangée « À suivre » affichée (flèche bas depuis les boutons)
    @FocusState private var focus: Field?

    enum Field: Hashable { case bar, back, play, fwd, chapters, audio, speed, next, chapter(Double), rec(String) }
    enum Panel { case chapters }

    var body: some View {
        ZStack {
            VideoSurface(player: model.player).ignoresSafeArea()
            if model.buffering && !model.ended { ProgressView().scaleEffect(1.8).tint(.white) }
            if let f = model.failed { failure(f) }
            overlay.opacity(controls ? 1 : 0).animation(.easeInOut(duration: 0.35), value: controls)
            if let n = model.next, !model.isLive, model.duration > 30, model.duration - model.time < 12, model.time > 5 { upNext(n) }
        }
        .ignoresSafeArea()
        .onAppear { show(); focus = .play }
        .onPlayPauseCommand { model.toggle(); show() }
        .onMoveCommand { dir in
            // commandes masquées : gauche/droite = ±10 s directement, haut/bas = afficher
            if !controls {
                if dir == .left { model.seek(by: -10) }
                if dir == .right { model.seek(by: 10) }
                show(focusing: dir == .up || dir == .down ? .play : nil)
                return
            }
            // flèche bas depuis la ligne de boutons : la rangée « À suivre » apparaît et prend le focus
            if dir == .down, !recs, let first = model.detail?.next.first, isButton(focus) {
                withAnimation(.easeOut(duration: 0.3)) { recs = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focus = .rec(first.id) }
            }
            show()
        }
        .onExitCommand {
            if recs { withAnimation { recs = false }; focus = .play; return }
            if panel != nil { panel = nil; focus = .chapters; return }
            if controls && model.playing { controls = false; return }
            state.playing = nil
        }
        .onChange(of: focus) { _, f in
            // retour vers le haut : la rangée « À suivre » se range
            if recs, let f, case .rec = f {} else if recs { withAnimation(.easeOut(duration: 0.3)) { recs = false } }
            show()
        }
        .onChange(of: model.playing) { _, p in if !p { show() } else { scheduleHide() } }
    }

    // MARK: affichage des commandes
    private func show(focusing f: Field? = nil) {
        controls = true
        if let f { focus = f }
        scheduleHide()
    }
    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, model.playing, panel == nil, scrub == nil, !recs else { return }
            controls = false
        }
    }

    private var overlay: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.7), .clear, .clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                header
                Spacer()
                if panel == .chapters { chaptersPanel.padding(.bottom, 30) }
                if !model.isLive { scrubBar }
                buttons.padding(.top, 30)
                if recs { upNextRow.padding(.top, 30).transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
            .padding(.horizontal, 90)
            .padding(.top, 60)
            .padding(.bottom, 40)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 24) {
            if let d = model.detail {
                RemoteImage(url: d.channelImage ?? d.imageFallback).frame(width: 70, height: 70).clipShape(Circle())
                VStack(alignment: .leading, spacing: 6) {
                    Text(d.title).font(.system(size: 38, weight: .bold)).lineLimit(1)
                    Text([d.channel, Format.ago(d.date)].compactMap { $0 }.joined(separator: "  ·  ")).font(.system(size: 24, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                if model.isLive { Badge(text: "EN DIRECT", color: state.accent) }
                if model.rate != 1 { Badge(text: "\(model.rate.formatted())×", color: .white.opacity(0.2)) }
            }
        }
    }

    // MARK: barre de lecture (gauche/droite pour avancer, vignette d'aperçu)
    private var scrubBar: some View {
        let shown = scrub ?? model.time, d = max(model.duration, 1)
        let focused = focus == .bar
        return VStack(alignment: .leading, spacing: 14) {
            if let c = model.detail?.chapters.last(where: { $0.start <= shown + 0.5 }) {
                Text(c.title).font(.system(size: 24, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(.white).frame(width: g.size.width * min(1, shown / d))
                    ForEach(model.detail?.chapters.dropFirst() ?? [], id: \.start) { c in
                        Rectangle().fill(.black.opacity(0.6)).frame(width: 4).offset(x: g.size.width * c.start / d - 2)
                    }
                    if focused {
                        Circle().fill(.white).frame(width: 26, height: 26).shadow(radius: 8)
                            .offset(x: g.size.width * min(1, shown / d) - 13)
                    }
                    if let s = scrub {
                        preview(at: s).offset(x: min(max(0, g.size.width * s / d - 200), g.size.width - 400), y: -290)
                    }
                }
            }
            .frame(height: focused ? 12 : 8)
            .animation(.easeOut(duration: 0.2), value: focused)
            HStack {
                Text(Format.duration(shown).isEmpty ? "0:00" : Format.duration(shown))
                Spacer()
                Text("-" + (Format.duration(max(0, d - shown)).isEmpty ? "0:00" : Format.duration(max(0, d - shown))))
            }
            .font(.system(size: 24, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
        }
        .padding(.vertical, 10)
        .focusable()
        .focusEffectDisabled()
        .focused($focus, equals: .bar)
        .onMoveCommand { dir in
            guard focus == .bar, dir == .left || dir == .right else { return }
            // avance rapide qui accélère quand on insiste, puis saut après une courte pause
            let base = scrub ?? model.time
            scrubStep = scrub == nil ? 10 : min(scrubStep * 1.35, max(60, d / 40))
            scrub = max(0, min(d - 1, base + (dir == .right ? scrubStep : -scrubStep)))
            scrubTask?.cancel()
            scrubTask = Task {
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard !Task.isCancelled, let s = scrub else { return }
                model.seek(to: s)
                scrub = nil
                scheduleHide()
            }
            show()
        }
    }

    private func preview(at t: Double) -> some View {
        VStack(spacing: 10) {
            Group {
                if let sb = model.detail?.storyboard { FrameImage(frame: sb.frame(at: t)) } else { RemoteImage(url: model.detail?.imageFallback) }
            }
            .frame(width: 400, height: 225)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white, lineWidth: 4))
            .shadow(color: .black.opacity(0.6), radius: 30)
            Text(Format.duration(t).isEmpty ? "0:00" : Format.duration(t)).font(.system(size: 26, weight: .bold)).monospacedDigit()
                .padding(.horizontal, 14).padding(.vertical, 6).background(.black.opacity(0.55), in: Capsule())
        }
        .frame(width: 400)
    }

    // MARK: boutons
    private var buttons: some View {
        HStack(spacing: 22) {
            if !model.isLive {
                round("gobackward.10", .back) { model.seek(by: -10) }
            }
            round(model.playing ? "pause.fill" : "play.fill", .play, big: true) { model.toggle() }
            if !model.isLive {
                round("goforward.10", .fwd) { model.seek(by: 10) }
            }
            Spacer()
            if !(model.detail?.chapters.isEmpty ?? true) {
                pill("Chapitres", "list.bullet.rectangle", .chapters) { panel = panel == nil ? .chapters : nil }
            }
            if model.audioOptions.count > 1 {
                Menu {
                    ForEach(model.audioOptions, id: \.self) { o in
                        Button { model.selectAudio(o) } label: {
                            if o == model.audioSelected { Label(o.displayName, systemImage: "checkmark") } else { Text(o.displayName) }
                        }
                    }
                } label: { pillLabel("Audio", "waveform") }
                .menuStyle(.button).buttonStyle(PlayerButtonStyle()).focusEffectDisabled()
                .focused($focus, equals: .audio)
            }
            if !model.isLive {
                Menu {
                    ForEach([0.75, 1, 1.25, 1.5, 2] as [Float], id: \.self) { r in
                        Button { model.setRate(r) } label: {
                            let t = r == 1 ? "Normale" : "\(r.formatted())×"
                            if r == model.rate { Label(t, systemImage: "checkmark") } else { Text(t) }
                        }
                    }
                } label: { pillLabel("Vitesse", "gauge.with.dots.needle.50percent") }
                .menuStyle(.button).buttonStyle(PlayerButtonStyle()).focusEffectDisabled()
                .focused($focus, equals: .speed)
            }
            if let n = model.next {
                pill("Suivante", "forward.end.fill", .next) { state.play(n.id) }
            }
        }
        .focusSection()
    }

    private func round(_ icon: String, _ f: Field, big: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: { action(); show() }) {
            Image(systemName: icon).font(.system(size: big ? 26 : 22, weight: .semibold)).frame(width: big ? 64 : 54, height: big ? 64 : 54)
        }
        .buttonStyle(PlayerButtonStyle(round: true))
        .focusEffectDisabled()
        .focused($focus, equals: f)
    }
    private func pill(_ title: String, _ icon: String, _ f: Field, action: @escaping () -> Void) -> some View {
        Button(action: { action(); show() }) { pillLabel(title, icon) }
            .buttonStyle(PlayerButtonStyle())
            .focusEffectDisabled()
            .focused($focus, equals: f)
    }
    private func pillLabel(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).font(.system(size: 22, weight: .semibold)).padding(.horizontal, 22).frame(height: 54)
    }

    // MARK: à suivre (flèche bas depuis les boutons)
    private var upNextRow: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("À suivre").font(.system(size: 24, weight: .bold)).foregroundStyle(.white.opacity(0.85))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 30) {
                    ForEach(model.detail?.next ?? []) { n in
                        VStack(alignment: .leading, spacing: 10) {
                            Button { state.play(n.id) } label: {
                                ZStack(alignment: .bottomTrailing) {
                                    RemoteImage(url: n.image).frame(width: 300, height: 169).clipped()
                                    if let d = n.duration, d > 0 { Badge(text: Format.duration(d), color: .black.opacity(0.7)).padding(8) }
                                }
                            }
                            .buttonStyle(.card)
                            .focused($focus, equals: .rec(n.id))
                            Text(n.title).font(.system(size: 20, weight: .semibold)).lineLimit(2).frame(width: 300, alignment: .leading)
                        }
                    }
                }
                .padding(.vertical, 16)
            }
            .scrollClipDisabled()
            .frame(height: 250)
        }
        .focusSection()
    }

    private func isButton(_ f: Field?) -> Bool {
        switch f { case .back, .play, .fwd, .chapters, .audio, .speed, .next: return true; default: return false }
    }

    // MARK: chapitres
    private var chaptersPanel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 30) {
                ForEach(model.detail?.chapters ?? []) { c in
                    VStack(alignment: .leading, spacing: 10) {
                        Button { model.seek(to: c.start); panel = nil; focus = .play } label: {
                            FrameImage(frame: c.frame).frame(width: 300, height: 169)
                        }
                        .buttonStyle(.card)
                        .focused($focus, equals: .chapter(c.start))
                        Text(c.title).font(.system(size: 21, weight: .semibold)).lineLimit(1).frame(width: 300, alignment: .leading)
                        Text(Format.duration(c.start).isEmpty ? "0:00" : Format.duration(c.start)).font(.system(size: 19, weight: .bold)).foregroundStyle(state.accent)
                    }
                }
            }
            .padding(.vertical, 20)
        }
        .scrollClipDisabled()
        .frame(height: 250)
        .focusSection()
        .onAppear { if let c = model.chapter { focus = .chapter(c.start) } }
    }

    // MARK: vidéo suivante
    private func upNext(_ n: TVItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("À SUIVRE DANS \(max(0, Int(model.duration - model.time)))").font(.system(size: 19, weight: .bold)).foregroundStyle(.white.opacity(0.7))
            RemoteImage(url: n.image).frame(width: 420, height: 236).clipShape(RoundedRectangle(cornerRadius: 16))
            Text(n.title).font(.system(size: 24, weight: .semibold)).lineLimit(2).frame(width: 420, alignment: .leading)
            Button { state.play(n.id) } label: { Label("Lire maintenant", systemImage: "play.fill") }
        }
        .padding(24)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(.trailing, 90).padding(.top, 170)
    }

    private func failure(_ msg: String) -> some View {
        VStack(spacing: 24) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 64)).foregroundStyle(.yellow)
            Text("Lecture impossible").font(.system(size: 40, weight: .bold))
            Text(msg).font(.system(size: 24)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 1000)
            Button("Fermer") { state.playing = nil }
        }
        .padding(60)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30))
    }
}
