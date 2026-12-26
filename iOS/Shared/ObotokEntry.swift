import Foundation

extension Notification.Name {
    static let obotokRoute = Notification.Name("Obotok.destination")
}

/// A URL received before the first window appears is consumed once by the app.
/// No search terms, images or destinations are persisted to a shared suite.
@MainActor
enum ObotokEntry {
    private static var pending: URL?

    static func request(_ destination: String) {
        pending = URL(string: "obotok://" + destination)
        NotificationCenter.default.post(name: .obotokRoute, object: nil)
    }

    static func takeURL() -> URL? {
        defer { pending = nil }
        return pending
    }
}
