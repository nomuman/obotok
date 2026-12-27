import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

struct DateCandidate: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let date: Date
    let source: String
    let label: String
    let explicitYear: Bool
    let confident: Bool

    static let deadlineLabels: Set<String> = [
        "賞味期限", "消費期限", "提出期限", "必着", "返送期限", "持参日", "消印有効", "締切", "期限"
    ]
    var isDeadline: Bool { Self.deadlineLabels.contains(label) }
}

struct CapturePage: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let recordID: UUID
    let format: String
    let createdAt: Date
    var text = ""
    var tags: [String] = []
    var dates: [DateCandidate] = []
    var pending = true
    var failed = false
    var regions: [TextRegion]?
}

enum Preparation: String, Codable, Sendable {
    case dry, freeze, reply, bring, bestBefore
    var label: String {
        switch self {
        case .dry: return "容器を洗って乾かす"
        case .freeze: return "保冷剤を凍らせる"
        case .reply: return "書類を返送する"
        case .bring: return "持ち物を用意する"
        case .bestBefore: return "賞味期限を確認する"
        }
    }
}

struct LeadTime: Codable, Equatable, Sendable {
    let days: Int
    let hour: Int
    let minute: Int
}

struct CaptureRecord: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let createdAt: Date
    var pages: [CapturePage]
    var alias = ""
    var categoryOverride: CaptureCategory?
    var isPinned = false
    var isCompleted = false
    var reminder: Date?
    var restoredCopy: Bool?
    var automatic = false
    var optedOut = false
    var rule: LeadTime?
    var superseded: Bool?
    var text: String { pages.map(\.text).joined(separator: "\n") }
    var isProcessing: Bool { pages.contains(where: \.pending) }
    var dates: [DateCandidate] { pages.flatMap(\.dates) }
    var title: String {
        if !alias.isEmpty { return alias }
        if let line = text.split(whereSeparator: \.isNewline).first { return String(line.prefix(48)) }
        return pages.compactMap { $0.tags.first }.first ?? (isProcessing ? "読み取り中" : "写真")
    }
    private var compact: String { text.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "ja_JP")).filter { !$0.isWhitespace } }
    var needsBack: Bool {
        pages.count == 1 && ArchiveText.contains(compact, ["裏面","裏側","裏も","つづく","次ページ"])
    }
    var category: CaptureCategory { categoryOverride ?? automaticCategory }
    var automaticCategory: CaptureCategory { CaptureCategory.documentType(in: pages) ?? sourceCategory }
    private var sourceCategory: CaptureCategory {
        let s = compact
        if ArchiveText.contains(s, ["賞味期限","消費期限","原材料名","栄養成分表示","内容量"]) { return .food }
        if ArchiveText.contains(s, ["型番","model","品番","製造番号","定格電圧"]) { return .object }
        if !dates.isEmpty || ArchiveText.contains(s, ["締切","提出","持ち物","持参","書類","お知らせ","ご案内","契約","請求","領収","おたより","申込","申請","必着","署名"]) { return .document }
        if pages.contains(where: { !$0.tags.isEmpty }) { return .object }
        return .other
    }
    private var soleDate: DateCandidate? {
        let found = dates
        guard found.count == 1, let only = found.first, !isProcessing,
              !needsBack, !pages.contains(where: \.failed) else { return nil }
        return only
    }
    // Dates on a receipt, a notice and an alarm describe different things.
    // Only a single, explicit, confidently read deadline contributes to the widget.
    var deadlineCandidate: DateCandidate? {
        guard let value = soleDate, !isRevision, superseded != true, value.isDeadline else { return nil }
        return value
    }
    var deadlineReference: (page: CapturePage, date: DateCandidate)? {
        for page in pages {
            if let date = page.dates.first(where: \.isDeadline) { return (page, date) }
        }
        for page in pages {
            if let date = ArchiveText.splitDeadline(in: page) { return (page, date) }
        }
        return nil
    }
    var widgetDeadline: Date? {
        guard !isCompleted, let value = deadlineCandidate, value.explicitYear, value.confident,
              !ArchiveText.contains(compact, ["未定", "仮日程", "延期", "中止", "取消", "変更"]) else { return nil }
        return value.date
    }

    var preparation: Preparation? {
        guard let candidate = soleDate else { return nil }
        let s = compact
        if sourceCategory == .food {
            return candidate.label == "賞味期限" && !ArchiveText.contains(s, ["消費期限","製造日"]) ? .bestBefore : nil
        }
        if !["提出期限", "必着", "消印有効", "持参日", "返送期限", "締切", "期限"].contains(candidate.label) { return nil }
        let dry = ArchiveText.contains(s, ["牛乳パック","空き容器","ペットボトル"]) && ArchiveText.contains(s, ["洗","乾"])
        let freeze = ArchiveText.contains(s, ["保冷剤","凍らせ","冷凍"])
        if dry && freeze { return nil }
        if dry { return .dry }
        if freeze { return .freeze }
        if ArchiveText.contains(s, ["返送","返信用封筒","郵送"]) { return .reply }
        if ArchiveText.contains(s, ["持参","持ち物","持ってき"]) { return .bring }
        return nil
    }
    // A revision can arrive before or after the original. Only compare notices
    // for an explicit class and activity, never unrelated families or products.
    var noticeKey: String? {
        let value = compact
        let source = sourceCategory
        guard source == .document || (source == .other && isRevision),
              let group = value.range(of: #"[ぁ-んァ-ヶ一-龥a-z0-9]{1,10}組"#, options: .regularExpression),
              let event = ["遠足", "水遊び", "運動会", "発表会", "工作", "お泊まり", "参観日"].first(where: { value.contains($0) })
        else { return nil }
        return String(value[group]) + event
    }
    func sameNoticePeriod(as other: CaptureRecord) -> Bool {
        let calendar = ArchiveText.calendar
        if let date = dates.first(where: \.explicitYear)?.date,
           let otherDate = other.dates.first(where: \.explicitYear)?.date {
            return calendar.component(.year, from: date) == calendar.component(.year, from: otherDate)
        }
        return abs(createdAt.timeIntervalSince(other.createdAt)) < 90 * 86_400
    }
    var isRevision: Bool {
        ArchiveText.contains(compact, ["変更","延期","中止","訂正","改訂","取り消し","取消"])
    }
    var taskLabel: String? { preparation?.label }
    var canLearn: Bool { preparation != nil }
    var learnedLeadDays: Int? { canLearn ? rule?.days : nil }
    func suggestion(now: Date, calendar: Calendar) -> Date? {
        guard !isCompleted, superseded != true, let candidate = soleDate,
              !ArchiveText.contains(compact, ["変更","延期","中止","訂正","未定","不要","予定","雨天","仮日程","改訂","取り消し","取消","場合","いずれか"]),
              candidate.isDeadline else { return nil }
        if sourceCategory == .food {
            guard ["賞味期限","消費期限"].contains(candidate.label),
                  !compact.contains("製造日"), !(compact.contains("消費期限") && compact.contains("賞味期限")) else { return nil }
        }
        let task = preparation
        let defaultDays = task == .dry ? 2 : (task == .reply || candidate.label == "必着" ? 4 : 1)
        let plan = (canLearn ? rule : nil) ?? LeadTime(days: defaultDays, hour: 19, minute: 0)
        guard (0...30).contains(plan.days), (0...23).contains(plan.hour), (0...59).contains(plan.minute),
              let day = calendar.date(byAdding: .day, value: -plan.days, to: candidate.date),
              let time = calendar.date(bySettingHour: plan.hour, minute: plan.minute, second: 0, of: day),
              time > now else { return nil }
        return time
    }
    var suggestedReminder: Date? { suggestion(now: Date(), calendar: ArchiveText.calendar) }
    func automaticDate(now: Date, calendar: Calendar) -> Date? {
        guard !optedOut, let candidate = soleDate, candidate.confident, candidate.explicitYear,
              candidate.label != "期限", candidate.label != "消費期限", candidate.label != "消印有効",
              compact.range(of: #"[0-9](時|:[0-9])"#, options: .regularExpression) == nil,
              let time = suggestion(now: now, calendar: calendar),
              let maxDate = calendar.date(byAdding: .year, value: 2, to: now), time < maxDate else { return nil }
        return time
    }
    func remember(_ date: Date, calendar: Calendar) -> LeadTime? {
        guard canLearn, let deadline = soleDate?.date,
              let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                                 to: calendar.startOfDay(for: deadline)).day,
              (0...30).contains(days) else { return nil }
        return LeadTime(days: days, hour: calendar.component(.hour, from: date),
                        minute: calendar.component(.minute, from: date))
    }
    func matchingPage(for query: String) -> (page: CapturePage, line: String?)? {
        let words = ArchiveText.words(query)
        guard !words.isEmpty else { return nil }
        var best: CapturePage?
        var score = 0
        for page in pages {
            let content = page.searchIndex
            let count = words.filter { content.contains($0) }.count
            guard count > score else { continue }
            score = count
            best = page
            if count == words.count { break }
        }
        guard let best else { return nil }
        let heading = ArchiveText.compact(title)
        let lines = best.text.split(whereSeparator: \.isNewline).map { (String($0), ArchiveText.compact(String($0))) }
        for word in words.reversed() {
            if let date = best.dates.first(where: { ArchiveText.stamp($0.date).contains(word) }) {
                return (best, date.source)
            }
            if let line = lines.first(where: { $0.1 != heading && $0.1.contains(word) }) {
                return (best, line.0)
            }
        }
        return (best, nil)
    }

    var searchIndex: RecordIndex { RecordIndex(self) }
}

struct RecordIndex: Sendable {
    private(set) var category: CaptureCategory
    let automaticCategory: CaptureCategory
    private let text: String
    private var labels = ""

    init(_ record: CaptureRecord) {
        automaticCategory = record.automaticCategory
        category = automaticCategory
        let fields = [ArchiveText.compact(record.taskLabel ?? ""), ArchiveText.stamp(record.createdAt)]
        text = (record.pages.map(\.searchIndex) + fields).joined(separator: " ")
        updateLabels(from: record)
    }

    mutating func updateLabels(from record: CaptureRecord) {
        category = record.categoryOverride ?? automaticCategory
        labels = [record.alias, category.label, category.isDocument ? "書類" : ""]
            .map(ArchiveText.compact).joined(separator: " ")
    }

    func contains(_ word: String) -> Bool { labels.contains(word) || text.contains(word) }

    func matches(_ words: [String], filter: ArchiveFilter?) -> Bool {
        if let filter, !filter.includes(category) { return false }
        return words.allSatisfy(contains)
    }
}

extension CapturePage {
    var searchIndex: String {
        let fields = ([text] + tags).map(ArchiveText.compact)
        return (fields + dates.map { ArchiveText.stamp($0.date) }).joined(separator: " ")
    }
}

struct DeadlineList {
    let upcoming: [CaptureRecord]
    let review: [CaptureRecord]
    let past: [CaptureRecord]

    init(_ records: [CaptureRecord], now: Date, calendar: Calendar) {
        var upcoming = [(date: Date, record: CaptureRecord)]()
        var review = [CaptureRecord]()
        var past = [(date: Date, record: CaptureRecord)]()
        for record in records where !record.isCompleted {
            let deadline = record.widgetDeadline.map { calendar.startOfDay(for: $0) }
            let alarm = record.reminder
            if let next = record.nextEvent(after: now, calendar: calendar) {
                upcoming.append((next, record))
            } else if deadline == nil && record.deadlineReference != nil {
                review.append(record)
            } else if let last = [deadline, alarm].compactMap({ $0 }).max() {
                past.append((last, record))
            }
        }
        self.upcoming = upcoming.sorted { $0.date < $1.date }.map(\.record)
        self.review = review
        self.past = past.sorted { $0.date > $1.date }.map(\.record)
    }

    var isEmpty: Bool { upcoming.isEmpty && review.isEmpty && past.isEmpty }
}

enum ArchiveText {
    static func stamp(_ date: Date) -> String {
        let cal = calendar
        let y = cal.component(.year, from: date), m = cal.component(.month, from: date), d = cal.component(.day, from: date)
        return String(format: "%04d%02d%02d %d年%d月%d日", y, m, d, y, m, d)
    }
    static var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        return cal
    }
    static func contains(_ s: String, _ words: [String]) -> Bool { words.contains { s.contains($0) } }
    static func compact(_ s: String) -> String {
        let folded = s.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "ja_JP"))
        let kana = folded.unicodeScalars.compactMap { u -> Unicode.Scalar? in
            if (0x3041...0x3096).contains(u.value) { return Unicode.Scalar(u.value + 0x60) }
            if u.properties.isWhitespace || CharacterSet.punctuationCharacters.contains(u) || u == "−" { return nil }
            return u
        }
        return String(String.UnicodeScalarView(kana))
    }
    static func words(_ s: String) -> [String] {
        s.split(whereSeparator: \.isWhitespace).map { part in
            let token = String(part).folding(options: .widthInsensitive, locale: Locale(identifier: "ja_JP"))
            let range = NSRange(token.startIndex..., in: token)
            guard token.contains("月") || token.contains("/") || token.count >= 8,
                  let match = datePattern.firstMatch(in: token, range: range), match.range == range,
                  let month = Int((token as NSString).substring(with: match.range(at: 2))),
                  let day = Int((token as NSString).substring(with: match.range(at: 4))),
                  (1...12).contains(month), (1...31).contains(day) else { return compact(token) }
            let year = match.range(at: 1)
            let value = year.location == NSNotFound ? "" : (token as NSString).substring(with: year)
            let prefix = (gregorianYear(value).map(String.init) ?? "") + "年"
            return "\(prefix)\(month)月\(day)日"
        }.filter { !$0.isEmpty }
    }
    private static func gregorianYear(_ text: String) -> Int? {
        guard text.hasPrefix("令和") else { return Int(text) }
        let era = String(text.dropFirst(2))
        guard let number = Int(era == "元" ? "1" : era), number > 0 else { return nil }
        return 2018 + number
    }
    private static let labels: [(String, [String])] = [
        ("賞味期限", ["賞味期限"]), ("消費期限", ["消費期限"]), ("製造日", ["製造日", "製造年月日"]),
        ("発行日", ["発行日", "発行年月日"]), ("必着", ["必着"]), ("消印有効", ["消印有効"]),
        ("提出期限", ["提出期限","提出締切","提出〆切","提出日"]), ("返送期限", ["返送期限","返送締切"]),
        ("持参日", ["持参日","持参","持ち物"]), ("締切", ["締切","締め切り","〆切","締め切"]),
        ("期限", ["期限"])
    ]
    private static let deadlineHeadings = Set(labels.filter { DateCandidate.deadlineLabels.contains($0.0) }
        .flatMap(\.1) + ["申請期限"])

    static func splitDeadline(in page: CapturePage) -> DateCandidate? {
        guard page.dates.contains(where: { $0.label == "日付" }) else { return nil }
        let lines = page.text.split(whereSeparator: \.isNewline)
        for (heading, line) in zip(lines, lines.dropFirst()) {
            let label = String(heading.filter { !$0.isWhitespace && $0 != ":" && $0 != "：" })
            guard deadlineHeadings.contains(label) else { continue }
            let value = line.drop(while: \.isWhitespace)
            guard value.first?.isNumber == true || value.hasPrefix("令和") else { continue }
            if let date = page.dates.first(where: { $0.label == "日付" && $0.source == line }) { return date }
        }
        return nil
    }

    // Capture a whole date, never a product code, partial year, or a span.
    private static let datePattern = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9./-])(?:(20[0-9]{2}|令和(?:元|[0-9]{1,2}))(?:年|[./-]))?([0-9]{1,2})(月|[./-])([0-9]{1,2})日?(?![A-Za-z0-9./-])"#
    )
    typealias Line = (text: String, confidence: Float, box: CGRect)
    static func recognizedDates(in lines: [Line], takenAt: Date, calendar: Calendar) -> [DateCandidate] {
        let headings = Set(labels.flatMap(\.1) + ["申請期限", "実施日", "交付予定日"])
        return lines.flatMap { line -> [DateCandidate] in
            let token = line.text.folding(options: .widthInsensitive, locale: Locale(identifier: "ja_JP"))
                .filter { !$0.isWhitespace }
            let range = NSRange(token.startIndex..., in: token)
            if datePattern.firstMatch(in: token, range: range)?.range == range, line.box.height > 0 {
                let row = lines.filter {
                    abs($0.box.midY - line.box.midY) < min($0.box.height, line.box.height) * 0.75
                }
                if row.count == 2, let left = row.first(where: { $0.box.maxX <= line.box.minX }),
                   line.box.minX - left.box.maxX <= 0.35,
                   headings.contains(left.text.filter { !$0.isWhitespace && $0 != ":" && $0 != "：" }) {
                    return candidates(line: left.text + " " + line.text, confidence: 0,
                                      takenAt: takenAt, calendar: calendar)
                }
            }
            return candidates(line: line.text, confidence: line.confidence, takenAt: takenAt, calendar: calendar)
        }
    }

    static func candidates(line: String, confidence: Float, takenAt: Date, calendar: Calendar) -> [DateCandidate] {
        let normal = line.folding(options: .widthInsensitive, locale: Locale(identifier: "ja_JP"))
            .filter { !$0.isWhitespace }
        let ns = normal as NSString
        let matches = datePattern.matches(in: normal, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }
        var remaining = normal
        var labelsFound = [String]()
        for (label, phrases) in labels {
            guard contains(remaining, phrases) else { continue }
            labelsFound.append(label)
            for phrase in phrases {
                remaining = remaining.replacingOccurrences(of: phrase, with: " ")
            }
        }
        let specific = labelsFound.filter { $0 != "期限" }
        let label = specific.count == 1 ? specific[0] : (labelsFound.count == 1 ? labelsFound[0] : "日付")
        return matches.compactMap { match in
            func part(_ i: Int) -> String {
                let range = match.range(at: i)
                return range.location == NSNotFound ? "" : ns.substring(with: range)
            }
            guard let month = Int(part(2)), let day = Int(part(4)) else { return nil }
            let yearText = part(1)
            let known = !yearText.isEmpty
            guard known || part(3) == "月" || (label != "日付" && part(3) == "/") else { return nil }
            var year = calendar.component(.year, from: takenAt)
            if known {
                guard let explicit = gregorianYear(yearText),
                      !yearText.hasPrefix("令和") || explicit != 2019 || month >= 5 else { return nil }
                year = explicit
            }
            if !known && calendar.component(.month, from: takenAt) == 12 && month == 1 { year += 1 }
            let parts = DateComponents(year: year, month: month, day: day, hour: 12)
            guard parts.isValidDate(in: calendar), let date = calendar.date(from: parts) else { return nil }
            let trustworthy = confidence >= 0.9 && matches.count == 1 && specific.count == 1 &&
                !contains(normal, ["〜","～","~","から","または","・","か月","翌日","以降"]) &&
                normal.range(of: #"[0-9]日(?:\([月火水木金土日祝]\))?[-−–—ー][0-9]"#, options: .regularExpression) == nil
            return DateCandidate(id: UUID(), date: date, source: line, label: label, explicitYear: known,
                                 confident: trustworthy)
        }
    }
}
