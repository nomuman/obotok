import Foundation
import WidgetKit

/// Eight overlapping seven-day views, including a week of offline rollover.
/// Only the start of today's calendar day and counts cross the process boundary.
struct ObotokWidgetSnapshot: Codable, Equatable, Sendable {
    static let kind = "Obotok.DueCounts"
    private let start: Date
    private var buckets: [Int]

    private init(dates: [Date], now: Date) {
        let calendar = Calendar.current
        start = calendar.startOfDay(for: now)
        buckets = Array(repeating: 0, count: 14)
        for date in dates {
            let day = calendar.startOfDay(for: date)
            if let index = calendar.dateComponents([.day], from: start, to: day).day,
               buckets.indices.contains(index) {
                buckets[index] += 1
            }
        }
    }

    func week(on date: Date) -> [Int]? {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        guard calendar.startOfDay(for: start) == start, buckets.count == 14,
              let offset = calendar.dateComponents([.day], from: start, to: day).day,
              (0...7).contains(offset) else { return nil }
        return Array(buckets[offset..<(offset + 7)])
    }

    private static var file: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "ObotokGroup") as? String,
              let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        return root.appendingPathComponent("ObotokCounts", isDirectory: true)
            .appendingPathComponent("week.plist")
    }

    static func read() -> Self? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? PropertyListDecoder().decode(Self.self, from: data)
    }

    #if OBOTOK_APP
    @MainActor private static var updateTask: Task<Void, Never>?

    @MainActor
    static func update(_ dates: [Date]) {
        updateTask?.cancel()
        updateTask = Task {
            do {
                // Never create the aggregate for an action-only widget.
                let active = try await WidgetCenter.shared.currentConfigurations()
                guard !Task.isCancelled, let file else { return }
                guard active.contains(where: { $0.kind == kind }) else {
                    try? FileManager.default.removeItem(at: file)
                    return
                }
                let next = Self(dates: dates, now: Date())
                guard next != read() else { return }
                var directory = file.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                         attributes: [.protectionKey: FileProtectionType.complete])
                var attributes = URLResourceValues()
                attributes.isExcludedFromBackup = true
                try directory.setResourceValues(attributes)
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                try encoder.encode(next).write(to: file, options: [.atomic, .completeFileProtection])
                WidgetCenter.shared.reloadTimelines(ofKind: kind)
            } catch {
                // A widget refresh must never block saving a photo. Retry at the next update.
            }
        }
    }
    #endif
}
