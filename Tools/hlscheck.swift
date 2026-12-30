// Diagnostic : fait lire une liste HLS du serveur par AVPlayer (même moteur que l Apple TV) et affiche ses erreurs.
import AVFoundation
let args = CommandLine.arguments
let url = URL(string: args[1])!
let cookie = ProcessInfo.processInfo.environment["VIDEO_CI_COOKIE"] ?? ""
let parts = cookie.split(separator: "=", maxSplits: 1).map(String.init)
var cookies: [HTTPCookie] = []
if parts.count == 2, let c = HTTPCookie(properties: [.domain: url.host!, .path: "/", .name: parts[0], .value: parts[1], .secure: "TRUE"]) { cookies = [c] }
let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: cookies])
let item = AVPlayerItem(asset: asset)
let player = AVPlayer(playerItem: item)
player.isMuted = true
player.play()
for i in 1...25 {
  RunLoop.main.run(until: Date().addingTimeInterval(1))
  print("t+\(i)s status=\(item.status.rawValue) time=\(String(format: "%.1f", item.currentTime().seconds)) rate=\(player.rate) err=\(item.error.map { "\($0)" } ?? "-")")
  if item.status == .failed || item.currentTime().seconds > 8 { break }
}
for e in item.errorLog()?.events ?? [] { print("ERRLOG", e.errorStatusCode, e.errorDomain, e.errorComment ?? "", e.uri ?? "") }
for e in item.accessLog()?.events ?? [] { print("ACCESS", e.indicatedBitrate, e.uri ?? "", "segments", e.numberOfMediaRequests) }
if let ue = (item.error as NSError?)?.userInfo[NSUnderlyingErrorKey] as? NSError { print("UNDERLYING", ue) }
