import Foundation

struct QRCode: Hashable, Codable, Sendable {
    let text: String

    init?(_ payload: String) {
        let value = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        text = value
    }

    var webURL: URL? {
        guard !text.contains("\\"),
              text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = parts.encodedHost, !host.isEmpty, !host.contains("%"), host != ".",
              parts.user == nil, parts.password == nil,
              parts.rangeOfPort == nil || (1...65535).contains(parts.port ?? 0) else { return nil }
        return parts.url
    }
}
