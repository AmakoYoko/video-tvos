import Foundation

// Réponses de /api/tv/* (voir src/tv.ts côté serveur).

struct TVConfig: Decodable {
    let version: Int
    let accent: String?
    let tabs: [TVTab]
}
struct TVTab: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let icon: String
}
struct TVPage: Decodable {
    let sections: [TVSection]
}
struct TVSection: Decodable, Identifiable {
    let id: String
    let type: String          // hero | row | grid
    let title: String?
    let subtitle: String?
    let style: String?        // landscape | channel
    let items: [TVItem]
    var more: More? = nil     // défilement infini : suite à demander à /api/tv/feed
}
struct More: Decodable, Equatable {
    let source: String
    let page: Int
}
struct FeedPage: Decodable {
    let items: [TVItem]
    let more: More?
}
struct TVItem: Decodable, Identifiable, Hashable {
    let id: String
    let kind: String          // video | channel
    let title: String
    let subtitle: String?
    let image: String
    let imageHQ: String?
    let duration: Double?
    let progress: Double?
    let live: Bool?
    let date: String?
    let views: Double?
    let channelId: String?

    var isChannel: Bool { kind == "channel" }
    var isLive: Bool { live == true }
    /// « Chaîne · il y a 3 jours » ou « il reste 12 min »
    var caption: String {
        var parts: [String] = []
        if let s = subtitle, !s.isEmpty { parts.append(s) }
        if let p = progress, let d = duration, p > 0.02 { parts.append("il reste \(max(1, Int((d - p * d) / 60))) min") }
        else if let a = Format.ago(date) { parts.append(a) }
        return parts.joined(separator: " · ")
    }
}

struct VideoDetail: Decodable {
    let id: String
    let title: String
    let description: String?
    let channel: String?
    let channelId: String?
    let channelImage: String?
    let followers: Double?
    let views: Double?
    let likes: Double?
    let date: String?
    let duration: Double?
    let live: Bool
    let image: String
    let imageFallback: String
    let resume: Double
    let playback: Playback
    let storyboard: Storyboard?
    let chapters: [Chapter]
    let next: [TVItem]
}
/// Planches d'aperçus (vignettes pendant l'avance rapide)
struct Storyboard: Decodable {
    let pages: [String]
    let cols: Int
    let rows: Int
    let interval: Double
    let count: Int
    func frame(at t: Double) -> Frame {
        let n = min(max(0, count - 1), Int(t / max(interval, 0.1))), per = cols * rows, k = n % per
        let page = pages[min(pages.count - 1, n / per)]
        return Frame(url: page, crop: [Double(k % cols) / Double(cols), Double(k / cols) / Double(rows), 1 / Double(cols), 1 / Double(rows)])
    }
}
struct Playback: Decodable {
    let hls: String
}
struct Chapter: Decodable, Identifiable, Hashable {
    var id: Double { start }
    let title: String
    let start: Double
    let frame: Frame
}
/// Image d'un instant : planche d'aperçus + case à découper (x, y, largeur, hauteur en fractions de la planche).
struct Frame: Decodable, Hashable {
    let url: String
    let crop: [Double]?
}
struct ChannelPage: Decodable {
    let id: String
    let title: String?
    let image: String?
    let banner: String?
    let followers: Double?
    let description: String?
    let sections: [TVSection]
}
struct SearchResult: Decodable {
    let suggestions: [String]
    let sections: [TVSection]
}
struct PairStart: Decodable {
    let code: String
    let token: String
    let url: String
    let expires: Int
}
struct PairStatus: Decodable {
    let status: String
    let cookie: String?
}

enum Route: Hashable {
    case video(String)
    case channel(String)
}

enum Format {
    static func duration(_ s: Double?) -> String {
        guard let s, s.isFinite, s > 0 else { return "" }
        let t = Int(s.rounded()), h = t / 3600, m = (t % 3600) / 60, x = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, x) : String(format: "%d:%02d", m, x)
    }
    static func count(_ n: Double?) -> String? {
        guard let n else { return nil }
        let f = NumberFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.maximumFractionDigits = 1
        if n >= 1e9 { return "\(f.string(from: NSNumber(value: n / 1e9)) ?? "") Md" }
        if n >= 1e6 { return "\(f.string(from: NSNumber(value: n / 1e6)) ?? "") M" }
        if n >= 1e3 { return "\(f.string(from: NSNumber(value: n / 1e3)) ?? "") k" }
        return "\(Int(n))"
    }
    /// AAAAMMJJ → « il y a 3 jours »
    static func ago(_ d: String?) -> String? {
        guard let d, d.count == 8 else { return nil }
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        guard let date = f.date(from: d) else { return nil }
        let days = Int(Date().timeIntervalSince(date) / 86400)
        switch days {
        case ..<1: return "aujourd'hui"
        case 1: return "hier"
        case ..<7: return "il y a \(days) jours"
        case ..<30: let w = days / 7; return "il y a \(w) semaine\(w > 1 ? "s" : "")"
        case ..<365: return "il y a \(days / 30) mois"
        default: let y = days / 365; return "il y a \(y) an\(y > 1 ? "s" : "")"
        }
    }
}
