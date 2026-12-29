import Foundation

/// Accès au serveur video.lamas.one. Tout le contenu et la mise en page viennent de là (interface pilotée par le serveur).
/// La session est le cookie signé `video_sess`, obtenu par l'appairage (QR code validé sur l'iPhone).
enum API {
    static let base = URL(string: "https://video.lamas.one")!
    private static let cookieKey = "video.cookie"

    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpCookieStorage = .shared
        c.httpShouldSetCookies = true
        c.timeoutIntervalForRequest = 40
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    static var cookies: [HTTPCookie] { HTTPCookieStorage.shared.cookies(for: base) ?? [] }
    static var isPaired: Bool { cookies.contains { $0.name == "video_sess" } }

    /// Enregistre « video_sess=valeur » (et le garde aussi dans les réglages : tvOS peut vider le stockage des cookies).
    static func store(cookie raw: String) {
        let parts = raw.split(separator: "=", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        let props: [HTTPCookiePropertyKey: Any] = [
            .domain: base.host!, .path: "/", .name: parts[0], .value: parts[1], .secure: "TRUE",
            .expires: Date().addingTimeInterval(10 * 365 * 86400),
        ]
        if let c = HTTPCookie(properties: props) { HTTPCookieStorage.shared.setCookie(c) }
        UserDefaults.standard.set(raw, forKey: cookieKey)
    }
    static func restore() {
        if !isPaired, let raw = UserDefaults.standard.string(forKey: cookieKey) { store(cookie: raw) }
    }
    static func logout() {
        cookies.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
        UserDefaults.standard.removeObject(forKey: cookieKey)
    }

    static func url(_ path: String) -> URL {
        if path.hasPrefix("http") { return URL(string: path)! }
        return URL(string: path, relativeTo: base)!.absoluteURL
    }
    static func q(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?"))) ?? s }

    static func get<T: Decodable>(_ path: String, as: T.Type = T.self) async throws -> T {
        var r = URLRequest(url: url(path))
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        let (d, resp) = try await session.data(for: r)
        try check(resp, d)
        return try JSONDecoder().decode(T.self, from: d)
    }
    @discardableResult
    static func post(_ path: String, _ body: [String: Any]) async throws -> Data {
        var r = URLRequest(url: url(path))
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await session.data(for: r)
        try check(resp, d)
        return d
    }
    private static func check(_ resp: URLResponse, _ d: Data) throws {
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 {
            Task { @MainActor in AppState.shared.unpair() }
            throw APIError(message: "Connexion requise")
        }
        guard (200..<300).contains(code) else {
            let msg = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["error"] as? String
            throw APIError(message: msg ?? "Erreur \(code)")
        }
    }
}

struct APIError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
