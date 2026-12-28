import Foundation

struct TextRegion: Codable, Equatable, Sendable {
    struct Number: Codable, Equatable, Sendable {
        let start: Int
        let length: Int
        let bounds: CGRect
    }

    let bounds: CGRect
    var numbers: [Number] = []

    func highlight(in line: String, query: String) -> CGRect {
        let words = ArchiveText.words(query)
        for number in numbers where number.start >= 0 && number.length > 0 && number.start < line.count {
            let digits = String(line.dropFirst(number.start).prefix(number.length))
            if words.contains(ArchiveText.compact(digits)), !number.bounds.isEmpty {
                return number.bounds
            }
        }
        return bounds
    }
}

struct LocatedLine: Equatable, Sendable {
    let row: CGRect
    let mark: CGRect

    static func find(_ line: String, query: String, text: String, regions: [TextRegion]) -> Self? {
        let lines = text.components(separatedBy: "\n")
        guard lines.count == regions.count, !line.isEmpty,
              let index = lines.firstIndex(of: line) else { return nil }
        let region = regions[index]
        let frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        let box = region.bounds.intersection(frame)
        guard !box.isNull, !box.isEmpty else { return nil }
        let target = region.highlight(in: line, query: query).intersection(frame)
        var row = box
        for next in regions.map(\.bounds) where abs(next.midY - box.midY) < min(next.height, box.height) * 0.7 {
            row = row.union(next)
        }
        return Self(row: row.intersection(frame), mark: target.intersects(box) ? target : box)
    }
}

extension CapturePage {
    func location(of line: String, query: String) -> LocatedLine? {
        guard let regions else { return nil }
        return .find(line, query: query, text: text, regions: regions)
    }

    func matchingLine(_ query: String) -> String? {
        let lines = text.split(whereSeparator: \.isNewline)
        for word in ArchiveText.words(query).reversed() {
            if let line = lines.first(where: { ArchiveText.compact(String($0)).contains(word) }) {
                return String(line)
            }
        }
        return nil
    }
}

enum ReminderStatus: String {
    case unbooked = "未予約"
    case checking = "予約を確認中"
    case scheduled = "予約済み"
    case unconfirmed = "予約未確認"
    case elapsed = "通知時刻を過ぎました"

    var summary: String {
        switch self {
        case .unbooked: return "通知の候補・未予約"
        case .scheduled: return "通知を予約済み"
        default: return rawValue
        }
    }
}

extension CaptureRecord {
    func reminderStatus(now: Date, confirmed: Bool, hasIssue: Bool) -> ReminderStatus {
        guard let reminder else { return .unbooked }
        if reminder <= now { return .elapsed }
        if confirmed { return .scheduled }
        return hasIssue ? .unconfirmed : .checking
    }

    var reminderPage: CapturePage? {
        widgetDeadline == nil ? nil : deadlineReference?.page
    }

    func pagePosition(_ page: CapturePage) -> String {
        guard pages.count > 1, let index = pages.firstIndex(where: { $0.id == page.id }) else { return "" }
        return "\(pages.count)枚中\(index + 1)枚目"
    }

    var notificationProposal: Date? {
        guard let date = deadlineCandidate, date.explicitYear, date.confident else { return nil }
        return suggestedReminder
    }

    var preparationLine: String? {
        guard widgetDeadline != nil, let preparation else { return nil }
        let words: [String]
        switch preparation {
        case .dry: words = ["乾", "洗"]
        case .freeze: words = ["凍らせ", "冷凍"]
        case .reply: words = ["返送", "郵送", "返信用"]
        case .bring: words = ["持ち物", "持ってき", "持参"]
        case .bestBefore: return nil
        }
        guard let page = deadlineReference?.page else { return nil }
        let sources = page.dates.map(\.source)
        return page.text.components(separatedBy: "\n").first { line in
            !sources.contains(line) && ArchiveText.contains(line, words)
        }
    }

    var preparationTitle: String? {
        guard widgetDeadline != nil else { return nil }
        if let line = preparationLine { return line }
        return notificationProposal != nil ? taskLabel : nil
    }

    var bringTitle: String? {
        guard deadlineCandidate?.label == "持参日", preparation == .dry, let line = preparationLine,
              !ArchiveText.contains(text, ["不要", "場合", "いりません", "持参しない", "持ってこない", "持って来ない"]),
              line.contains("乾か"),
              let item = ["牛乳パック", "空き容器", "ペットボトル"].first(where: {
                  line.hasPrefix($0 + "を洗って") || line.hasPrefix($0 + "をよく洗って")
              }) else { return nil }
        return item + "を持っていく"
    }

    var reviewMessage: String? {
        if superseded == true { return "変更のお知らせあり" }
        if needsBack { return "裏面を確認" }
        if isCompleted { return "完了" }
        if isProcessing { return "読み取り中" }
        if dates.count > 1 { return "日付が\(dates.count)件あります。写真で確認してください。" }
        if widgetDeadline == nil && deadlineReference != nil { return "日付は写真で確認" }
        return nil
    }

    func nextEvent(after now: Date, calendar: Calendar, index: RecordIndex? = nil) -> Date? {
        guard !isCompleted else { return nil }
        let today = calendar.startOfDay(for: now)
        let due = widgetDeadline(using: index).flatMap { $0 >= today ? calendar.startOfDay(for: $0) : nil }
        let alarm = reminder.flatMap { $0 > now ? $0 : nil }
        return [due, alarm].compactMap { $0 }.min()
    }

    static func featured(in records: [Self], now: Date, calendar: Calendar, index: [UUID: RecordIndex] = [:]) -> Self? {
        if let pinned = records.first(where: { $0.isPinned && !$0.isCompleted }) { return pinned }
        var first: (date: Date, record: Self)?
        for record in records where record.reminder != nil || !record.dates.isEmpty {
            guard let date = record.nextEvent(after: now, calendar: calendar, index: index[record.id]) else { continue }
            if let first, date >= first.date { continue }
            first = (date, record)
        }
        return first?.record ?? records.first
    }
}
