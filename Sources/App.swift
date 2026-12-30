import SwiftUI

@main
struct VideoTVApp: App {
    @StateObject private var state = AppState.shared
    @Environment(\.scenePhase) private var phase

    init() { API.restore() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .preferredColorScheme(.dark)
                .tint(state.accent)
                .task {
                    guard state.paired else { return }
                    await state.loadConfig()
                    Live.shared.connect()
                }
                .onChange(of: phase) { _, p in
                    if p == .active, state.paired { Live.shared.connect() }
                }
        }
    }
}

/// Appairage si besoin, sinon les onglets envoyés par le serveur ; le lecteur s'ouvre par-dessus, en plein écran.
struct RootView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Group {
            if !state.paired {
                PairView()
            } else if let cfg = state.config {
                TabView(selection: $state.tab) {
                    ForEach(cfg.tabs) { tab in
                        TabContent(tab: tab)
                            .tabItem { Label(tab.title, systemImage: tab.icon) }
                            .tag(tab.id)
                    }
                }
            } else if let err = state.configError {
                ErrorView(message: err) { Task { await state.loadConfig() } }
            } else {
                ProgressView().scaleEffect(1.5)
            }
        }
        .fullScreenCover(item: $state.playing) { req in
            PlayerScreen(request: req).ignoresSafeArea()
        }
    }
}

struct TabContent: View {
    let tab: TVTab
    @EnvironmentObject var state: AppState
    @State private var path = NavigationPath()
    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if tab.id == "search" { SearchView() } else { PageView(name: tab.id) }
            }
            .navigationDestination(for: Route.self) { r in
                switch r {
                case .video(let id): DetailView(id: id)
                case .channel(let id): ChannelView(id: id)
                }
            }
        }
        .onChange(of: state.pendingRoute) { _, r in
            guard let r, state.tab == tab.id else { return }
            path.append(r)
            state.pendingRoute = nil
        }
    }
}

struct ErrorView: View {
    let message: String
    var retry: () -> Void
    var body: some View {
        VStack(spacing: 30) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 80)).foregroundStyle(.secondary)
            Text(message).font(.title3).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Réessayer", action: retry)
        }
        .padding(80)
    }
}
