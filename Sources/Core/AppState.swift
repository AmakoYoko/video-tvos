import SwiftUI

/// État global : appairage, configuration envoyée par le serveur (onglets, couleur), lecture en cours.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var paired = API.isPaired
    @Published var config: TVConfig?
    @Published var configError: String?
    /// Vidéo affichée en plein écran (lecteur)
    @Published var playing: PlayRequest?
    /// Onglet affiché, et page à ouvrir dedans (appui long sur une vignette : fiche, chaîne)
    @Published var tab = "home"
    @Published var pendingRoute: Route?

    struct PlayRequest: Identifiable, Equatable {
        let id: String
        var start: Double? = nil
        let uid = UUID()
        static func == (a: Self, b: Self) -> Bool { a.uid == b.uid }
    }

    var accent: Color { Color(hex: config?.accent ?? "#ff375f") }

    func loadConfig() async {
        do {
            config = try await API.get("/api/tv/config")
            configError = nil
        } catch {
            configError = error.localizedDescription
        }
    }
    func didPair() {
        paired = true
        Task { await loadConfig() }
        Live.shared.connect()
    }
    func unpair() {
        guard paired else { return }
        API.logout()
        paired = false
        playing = nil
        Live.shared.disconnect()
    }
    func open(_ r: Route) { pendingRoute = r }
    func play(_ id: String, from start: Double? = nil) {
        playing = PlayRequest(id: id, start: start)
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}
