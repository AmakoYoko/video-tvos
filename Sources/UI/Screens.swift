import CoreImage.CIFilterBuiltins
import SwiftUI

// ---------- fiche vidéo
struct DetailView: View {
    let id: String
    @EnvironmentObject var state: AppState
    @State private var v: VideoDetail?
    @State private var error: String?
    @State private var fullText = false

    var body: some View {
        Group {
            if let v { content(v) } else if let error { ErrorView(message: error) { Task { await load() } } } else { ProgressView().scaleEffect(1.5) }
        }
        .task { await load() }
    }

    private func load() async {
        do { v = try await API.get("/api/tv/video/\(id)") } catch { self.error = error.localizedDescription }
    }

    @ViewBuilder private func content(_ v: VideoDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                ZStack(alignment: .bottomLeading) {
                    RemoteImage(url: v.image, fallback: v.imageFallback).frame(maxWidth: .infinity).frame(height: 1080).clipped()
                    LinearGradient(colors: [.black.opacity(0.92), .black.opacity(0.65), .black.opacity(0.15)], startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.black, .clear], startPoint: .bottom, endPoint: .center)
                    VStack(alignment: .leading, spacing: 26) {
                        if let ch = v.channel {
                            HStack(spacing: 18) {
                                RemoteImage(url: v.channelImage ?? v.imageFallback).frame(width: 64, height: 64).clipShape(Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ch).font(.system(size: 26, weight: .semibold))
                                    if let f = Format.count(v.followers) { Text("\(f) abonnés").font(.system(size: 20)).foregroundStyle(.secondary) }
                                }
                            }
                        }
                        Text(v.title).font(.system(size: 58, weight: .heavy)).lineLimit(3).frame(maxWidth: 1100, alignment: .leading)
                        Text(meta(v)).font(.system(size: 24, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                        HStack(spacing: 24) {
                            Button { state.play(v.id, from: v.resume) } label: {
                                Label(v.resume > 5 ? "Reprendre (\(Format.duration(v.resume)))" : "Lecture", systemImage: "play.fill").padding(.horizontal, 10)
                            }
                            if v.resume > 5 {
                                Button { state.play(v.id, from: 0) } label: { Label("Depuis le début", systemImage: "arrow.counterclockwise") }
                            }
                            if let cid = v.channelId {
                                NavigationLink(value: Route.channel(cid)) { Image(systemName: "person.crop.circle") }
                            }
                        }
                        if let d = v.description, !d.isEmpty {
                            Button { fullText = true } label: {
                                Text(d).font(.system(size: 24)).lineLimit(3).multilineTextAlignment(.leading).frame(maxWidth: 1000, alignment: .leading)
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.leading, 100)
                    .padding(.bottom, v.chapters.isEmpty && v.next.isEmpty ? 120 : 60)
                }
                if !v.chapters.isEmpty { chapters(v) }
                if !v.next.isEmpty { RowSection(section: TVSection(id: "next", type: "row", title: "À suivre", subtitle: v.channel, style: "landscape", items: v.next)) }
            }
            .padding(.bottom, 80)
        }
        .ignoresSafeArea(edges: .top)
        .sheet(isPresented: $fullText) {
            ScrollView { Text(v.description ?? "").font(.system(size: 28)).padding(80).frame(maxWidth: 1400) }
        }
    }

    private func meta(_ v: VideoDetail) -> String {
        var p: [String] = []
        if v.live { p.append("EN DIRECT") }
        if let d = v.duration, d > 0 { p.append(Format.duration(d)) }
        if let n = Format.count(v.views) { p.append("\(n) vues") }
        if let a = Format.ago(v.date) { p.append(a) }
        p.append("HD")
        return p.joined(separator: "  ·  ")
    }

    private func chapters(_ v: VideoDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Chapitres", subtitle: "\(v.chapters.count)")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(v.chapters) { c in
                        VStack(alignment: .leading, spacing: 12) {
                            Button { state.play(v.id, from: c.start) } label: {
                                FrameImage(frame: c.frame).frame(width: 340, height: 191)
                            }
                            .buttonStyle(.card)
                            Text(c.title).font(.system(size: 22, weight: .semibold)).lineLimit(1).frame(width: 340, alignment: .leading)
                            Text(Format.duration(c.start).isEmpty ? "0:00" : Format.duration(c.start)).font(.system(size: 19, weight: .bold)).foregroundStyle(state.accent)
                        }
                    }
                }
                .padding(.horizontal, 80).padding(.vertical, 30)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}

// ---------- chaîne
struct ChannelView: View {
    let id: String
    @State private var c: ChannelPage?
    @State private var error: String?

    var body: some View {
        Group {
            if let c {
                ScrollView {
                    VStack(alignment: .leading, spacing: 40) {
                        ZStack(alignment: .bottomLeading) {
                            RemoteImage(url: c.banner).frame(maxWidth: .infinity).frame(height: 420).clipped()
                            LinearGradient(colors: [.black, .black.opacity(0.2)], startPoint: .bottom, endPoint: .top)
                            HStack(spacing: 30) {
                                RemoteImage(url: c.image).frame(width: 150, height: 150).clipShape(Circle())
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(c.title ?? "").font(.system(size: 56, weight: .heavy))
                                    if let f = Format.count(c.followers) { Text("\(f) abonnés").font(.system(size: 24)).foregroundStyle(.secondary) }
                                }
                            }
                            .padding(.leading, 90).padding(.bottom, 30)
                        }
                        ForEach(c.sections) { s in SectionView(section: s) }
                    }
                    .padding(.bottom, 80)
                }
                .ignoresSafeArea(edges: .top)
            } else if let error {
                ErrorView(message: error) { Task { await load() } }
            } else {
                ProgressView().scaleEffect(1.5)
            }
        }
        .task { await load() }
    }
    private func load() async {
        do { c = try await API.get("/api/tv/channel/\(id)") } catch { self.error = error.localizedDescription }
    }
}

// ---------- recherche (clavier tvOS + dictée Siri, suggestions de YouTube)
struct SearchView: View {
    @State private var q = ""
    @State private var result: SearchResult?
    @State private var loading = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 40) {
                if loading && result == nil { ProgressView().frame(maxWidth: .infinity).padding(80) }
                ForEach(result?.sections ?? []) { s in SectionView(section: s) }
            }
            .padding(.bottom, 80)
        }
        .searchable(text: $q, prompt: "Vidéos, chaînes, directs")
        .searchSuggestions {
            ForEach(result?.suggestions ?? [], id: \.self) { s in Text(s).searchCompletion(s) }
        }
        .task(id: q) {
            try? await Task.sleep(nanoseconds: 350_000_000) // attendre la fin de la saisie
            guard !Task.isCancelled else { return }
            loading = true
            defer { loading = false }
            result = try? await API.get("/api/tv/search?q=\(API.q(q))")
        }
    }
}

// ---------- appairage : QR code à scanner avec l'iPhone, validation Lamas ID
struct PairView: View {
    @EnvironmentObject var state: AppState
    @State private var pair: PairStart?
    @State private var error: String?

    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(hex: "#3a0f1e"), .black], center: .init(x: 0.7, y: 0.3), startRadius: 50, endRadius: 1100).ignoresSafeArea()
            HStack(spacing: 110) {
                VStack(alignment: .leading, spacing: 28) {
                    RoundedRectangle(cornerRadius: 32)
                        .fill(LinearGradient(colors: [Color(hex: "#e5484d"), Color(hex: "#b4232c")], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 140, height: 140)
                        .overlay(Image(systemName: "tv").font(.system(size: 64, weight: .semibold)))
                        .shadow(color: Color(hex: "#e5484d").opacity(0.35), radius: 30, y: 20)
                    Text("Bienvenue dans Video").font(.system(size: 64, weight: .heavy))
                    Text("Connecte-toi avec ton iPhone : pas besoin de taper un mot de passe à la télécommande.")
                        .font(.system(size: 30)).foregroundStyle(.white.opacity(0.75)).frame(maxWidth: 900, alignment: .leading)
                    VStack(alignment: .leading, spacing: 14) {
                        Label("Scanne le code avec l'appareil photo", systemImage: "1.circle.fill")
                        Label("Valide avec Lamas ID", systemImage: "2.circle.fill")
                        Label("Video s'ouvre ici, avec ton compte", systemImage: "3.circle.fill")
                    }
                    .font(.system(size: 28)).foregroundStyle(.white.opacity(0.85))
                    if let p = pair { Text(p.code).font(.system(size: 54, weight: .heavy)).kerning(10).monospacedDigit().padding(.top, 10) }
                    if let error { Text(error).foregroundStyle(.red).font(.system(size: 24)) }
                }
                Group {
                    if let p = pair, let img = qr(p.url) {
                        Image(uiImage: img).interpolation(.none).resizable().scaledToFit().padding(30)
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: 440, height: 440)
                .background(.white, in: RoundedRectangle(cornerRadius: 34))
                .shadow(color: .black.opacity(0.6), radius: 50, y: 30)
            }
        }
        .task { await run() }
    }

    private func run() async {
        while !Task.isCancelled && !state.paired {
            do {
                let d = try await API.post("/api/tv/pair", ["name": "Apple TV"])
                let p = try JSONDecoder().decode(PairStart.self, from: d)
                pair = p
                error = nil
                let until = Date().addingTimeInterval(TimeInterval(p.expires - 10))
                while Date() < until && !Task.isCancelled {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    if let s = try? await API.get("/api/tv/pair/\(p.token)", as: PairStatus.self), s.status == "ok", let c = s.cookie {
                        API.store(cookie: c)
                        state.didPair()
                        return
                    }
                }
            } catch {
                self.error = "Serveur injoignable, nouvel essai…"
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func qr(_ s: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(s.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
