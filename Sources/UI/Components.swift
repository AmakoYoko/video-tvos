import SwiftUI

// ---------- images distantes (avec repli : maxresdefault n'existe pas pour toutes les vidéos)
struct RemoteImage: View {
    let url: String?
    var fallback: String? = nil
    @State private var useFallback = false

    var body: some View {
        let u = (useFallback ? fallback : url).flatMap { URL(string: $0) }
        AsyncImage(url: u, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
            switch phase {
            case .success(let img): img.resizable().scaledToFill()
            case .failure:
                Color.white.opacity(0.06).onAppear { if fallback != nil && !useFallback { useFallback = true } }
            default: Color.white.opacity(0.06)
            }
        }
    }
}

/// Case d'une planche d'aperçus (chapitres) : l'image entière est agrandie et décalée pour ne montrer que la case.
struct FrameImage: View {
    let frame: Frame
    var body: some View {
        GeometryReader { g in
            if let c = frame.crop, c.count == 4, c[2] > 0, c[3] > 0 {
                let w = g.size.width / c[2], h = g.size.height / c[3]
                AsyncImage(url: URL(string: frame.url)) { img in
                    img.resizable().frame(width: w, height: h).offset(x: -c[0] * w, y: -c[1] * h)
                } placeholder: { Color.white.opacity(0.06) }
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                .clipped()
            } else {
                RemoteImage(url: frame.url).frame(width: g.size.width, height: g.size.height).clipped()
            }
        }
    }
}

// ---------- vignettes
struct VideoCard: View {
    let item: TVItem
    var width: CGFloat = 440
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // clic : la vidéo démarre ; appui long : fiche, chaîne
            Button { item.isChannel ? state.open(.channel(item.id)) : state.play(item.id) } label: {
                ZStack(alignment: .bottomTrailing) {
                    RemoteImage(url: item.image)
                        .frame(width: width, height: width * 9 / 16)
                        .clipped()
                    if item.isLive {
                        Badge(text: "EN DIRECT", color: state.accent).padding(12)
                    } else if let p = item.progress, p > 0.02 {
                        ProgressBar(value: p).padding(.horizontal, 16).padding(.bottom, 14)
                    } else if let d = item.duration, d > 0 {
                        Badge(text: Format.duration(d), color: .black.opacity(0.7)).padding(12)
                    }
                }
                .frame(width: width, height: width * 9 / 16)
            }
            .buttonStyle(.card)
            .contextMenu {
                if !item.isChannel {
                    Button { state.play(item.id) } label: { Label("Lecture", systemImage: "play.fill") }
                    if (item.progress ?? 0) > 0.02 { Button { state.play(item.id, from: 0) } label: { Label("Depuis le début", systemImage: "arrow.counterclockwise") } }
                    Button { state.open(.video(item.id)) } label: { Label("Infos et chapitres", systemImage: "info.circle") }
                    if let c = item.channelId { Button { state.open(.channel(c)) } label: { Label(item.subtitle ?? "Chaîne", systemImage: "person.crop.circle") } }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.system(size: 24, weight: .semibold)).lineLimit(2)
                if !item.caption.isEmpty {
                    Text(item.caption).font(.system(size: 20)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: width, alignment: .leading)
        }
    }
}

struct ChannelCard: View {
    let item: TVItem
    var size: CGFloat = 200
    var body: some View {
        VStack(spacing: 16) {
            NavigationLink(value: Route.channel(item.id)) {
                RemoteImage(url: item.image).frame(width: size, height: size).clipShape(Circle())
            }
            .buttonStyle(.card)
            .clipShape(Circle())
            Text(item.title).font(.system(size: 22, weight: .medium)).lineLimit(1).frame(width: size + 40)
        }
    }
}

struct Badge: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.system(size: 18, weight: .bold)).monospacedDigit()
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(color, in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(.white)
    }
}

struct ProgressBar: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3))
                Capsule().fill(.white).frame(width: g.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 7)
    }
}

// ---------- sections d'une page (briques pilotées par le serveur)
struct SectionView: View {
    let section: TVSection
    var body: some View {
        switch section.type {
        case "hero": HeroView(section: section)
        case "grid": GridSection(section: section)
        default: RowSection(section: section)
        }
    }
}

struct SectionHeader: View {
    let title: String?
    let subtitle: String?
    var inset: CGFloat = 80
    var body: some View {
        if let title {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(title).font(.system(size: 34, weight: .bold))
                if let subtitle { Text(subtitle).font(.system(size: 22)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, inset)
        }
    }
}

struct RowSection: View {
    let section: TVSection
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: section.title, subtitle: section.subtitle)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: section.style == "channel" ? 50 : 48) {
                    ForEach(section.items) { item in
                        if section.style == "channel" || item.isChannel { ChannelCard(item: item) } else { VideoCard(item: item) }
                    }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 36)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}

struct GridSection: View {
    let section: TVSection
    @State private var extra: [TVItem] = []
    @State private var more: More?
    @State private var started = false
    @State private var loading = false
    private let cols = Array(repeating: GridItem(.fixed(404), spacing: 48, alignment: .top), count: 4)

    var body: some View {
        let items = section.items + extra
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: section.title, subtitle: section.subtitle, inset: 80)
            LazyVGrid(columns: cols, alignment: .center, spacing: 60) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    Group {
                        if item.isChannel { ChannelCard(item: item) } else { VideoCard(item: item, width: 404) }
                    }
                    // défilement infini : à 8 vignettes de la fin, on demande la suite
                    .onAppear { if i >= items.count - 8 { Task { await loadMore() } } }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
            if loading { ProgressView().frame(maxWidth: .infinity).padding(.bottom, 40) }
        }
        .focusSection()
        .onAppear { if !started { started = true; more = section.more } }
    }

    private func loadMore() async {
        guard let m = more, !loading else { return }
        loading = true
        defer { loading = false }
        guard let p: FeedPage = try? await API.get("/api/tv/feed?source=\(API.q(m.source))&page=\(m.page)") else { return }
        let seen = Set((section.items + extra).map(\.id))
        extra += p.items.filter { !seen.contains($0.id) }
        more = p.more
    }
}

/// Grand bandeau d'accueil : image plein écran, titre, boutons ; change tout seul tant qu'on n'y est pas.
struct HeroView: View {
    let section: TVSection
    @EnvironmentObject var state: AppState
    @State private var index = 0
    @FocusState private var focus: String?
    private let timer = Timer.publish(every: 8, on: .main, in: .common).autoconnect()

    var body: some View {
        let items = Array(section.items.prefix(6))
        let item = items[min(index, items.count - 1)]
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: item.imageHQ ?? item.image, fallback: item.image)
                .containerRelativeFrame(.horizontal)
                .frame(height: 900).clipped()
                .id(item.id)
                .transition(.opacity)
            LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
            // fondu progressif vers le fond de la page (pas de coupure entre le bandeau et les rangées)
            LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.85), location: 0.18),
                                   .init(color: .black.opacity(0.35), location: 0.45), .init(color: .clear, location: 0.7)],
                           startPoint: .bottom, endPoint: .top)
            VStack(alignment: .leading, spacing: 22) {
                if let t = section.title {
                    Label(t.uppercased(), systemImage: "sparkles").font(.system(size: 22, weight: .bold)).foregroundStyle(.white.opacity(0.8))
                }
                Text(item.title).font(.system(size: 62, weight: .heavy)).lineLimit(3).frame(maxWidth: 900, alignment: .leading)
                    .shadow(color: .black.opacity(0.5), radius: 20)
                Text([item.subtitle, Format.duration(item.duration), Format.ago(item.date)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  "))
                    .font(.system(size: 24, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                HStack(spacing: 24) {
                    Button { state.play(item.id) } label: { Label("Lecture", systemImage: "play.fill").padding(.horizontal, 12) }
                        .focused($focus, equals: "play")
                    NavigationLink(value: Route.video(item.id)) { Image(systemName: "info.circle") }
                        .focused($focus, equals: "info")
                }
                .padding(.top, 6)
                HStack(spacing: 10) {
                    ForEach(items.indices, id: \.self) { i in
                        Capsule().fill(.white.opacity(i == index ? 1 : 0.35)).frame(width: i == index ? 30 : 10, height: 10)
                    }
                }
                .padding(.top, 10)
            }
            .padding(.leading, 90)
            .padding(.bottom, 80)
        }
        .containerRelativeFrame(.horizontal)
        .frame(height: 900)
        .focusSection()
        .onReceive(timer) { _ in
            guard focus == nil, items.count > 1 else { return }
            withAnimation(.easeInOut(duration: 0.6)) { index = (index + 1) % items.count }
        }
        .onMoveCommand { dir in
            // gauche/droite sur les boutons : vidéo précédente/suivante du bandeau
            guard focus != nil, items.count > 1 else { return }
            if dir == .right, focus == "info" { withAnimation { index = (index + 1) % items.count } }
            if dir == .left, focus == "play" { withAnimation { index = (index - 1 + items.count) % items.count } }
        }
    }
}

/// Page générique (Accueil, Abonnements, Bibliothèque…) : sections fournies par /api/tv/page/<nom>
struct PageView: View {
    let name: String
    @State private var page: TVPage?
    @State private var error: String?
    @State private var loadedAt = Date.distantPast

    var body: some View {
        Group {
            if let page {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 40) {
                        ForEach(page.sections) { s in SectionView(section: s) }
                    }
                    .padding(.bottom, 80)
                }
                .ignoresSafeArea(edges: page.sections.first?.type == "hero" ? [.top, .horizontal] : [])
                .background(Color.black.ignoresSafeArea())
            } else if let error {
                ErrorView(message: error) { Task { await load() } }
            } else {
                ProgressView().scaleEffect(1.5)
            }
        }
        .task { if Date().timeIntervalSince(loadedAt) > 300 { await load() } }
    }

    private func load() async {
        do {
            page = try await API.get("/api/tv/page/\(name)")
            error = nil
            loadedAt = Date()
        } catch {
            if page == nil { self.error = error.localizedDescription }
        }
    }
}
