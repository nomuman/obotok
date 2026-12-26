import Foundation

enum CaptureCategory: String, CaseIterable, Codable, Sendable {
    case document, food, object, other
    var label: String {
        switch self {
        case .document: return "書類"
        case .food: return "食品"
        case .object: return "もの"
        case .other: return "その他"
        }
    }
}

struct DateCandidate: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let date: Date
    let source: String
    let label: String
    let explicitYear: Bool
    let confident: Bool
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
    var isPinned = false
    var isCompleted = false
    var reminder: Date?
    var restoredCopy: Bool?
    var automatic = false
    var optedOut = false
    var rule: LeadTime?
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
    var category: CaptureCategory {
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
        guard let value = soleDate, !isRevision,
              ["賞味期限","消費期限","提出期限","必着","返送期限","持参日","消印有効","締切","期限"].contains(value.label)
        else { return nil }
        return value
    }
    var widgetDeadline: Date? {
        guard !isCompleted, let value = deadlineCandidate, value.explicitYear, value.confident,
              !ArchiveText.contains(compact, ["未定", "仮日程", "延期", "中止", "取消", "変更"]) else { return nil }
        return value.date
    }

    var preparation: Preparation? {
        guard let candidate = soleDate else { return nil }
        let s = compact
        if category == .food {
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
        guard category == .document,
              let group = value.range(of: #"[ぁ-んァ-ヶ一-龥a-z0-9]{1,10}組"#, options: .regularExpression),
              let event = ["遠足", "水遊び", "運動会", "発表会", "工作", "お泊まり", "参観日"].first(where: { value.contains($0) })
        else { return nil }
        return String(value[group]) + event
    }
    var isRevision: Bool {
        ArchiveText.contains(compact, ["変更","延期","中止","訂正","改訂","取り消し","取消"])
    }
    var taskLabel: String? { preparation?.label }
    var canLearn: Bool { preparation != nil }
    var learnedLeadDays: Int? { canLearn ? rule?.days : nil }
    func suggestion(now: Date, calendar: Calendar) -> Date? {
        guard !isCompleted, let candidate = soleDate,
              !ArchiveText.contains(compact, ["変更","延期","中止","訂正","未定","不要","予定","雨天","仮日程","改訂","取り消し","取消","場合","いずれか"]),
              ["賞味期限","消費期限","提出期限","必着","返送期限","持参日","消印有効","締切","期限"].contains(candidate.label) else { return nil }
        if category == .food {
            guard ["賞味期限","消費期限"].contains(candidate.label),
                  !compact.contains("製造日"), !(compact.contains("消費期限") && compact.contains("賞味期限")) else { return nil }
        }
        let task = preparation
        let defaultDays = task == .dry ? 2 : (task == .reply || candidate.label == "必着" ? 4 : 1)
        let plan = (canLearn ? rule : nil) ?? LeadTime(days: defaultDays, hour: 19, minute: 0)
        guard let day = calendar.date(byAdding: .day, value: -plan.days, to: candidate.date),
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
    var searchIndex: String {
        let cal = ArchiveText.calendar
        let stamps = ([createdAt] + dates.map(\.date)).map { date -> String in
            let y = cal.component(.year, from: date), m = cal.component(.month, from: date), d = cal.component(.day, from: date)
            return String(format: "%04d%02d%02d %d年%d月%d日", y, m, d, y, m, d)
        }
        let fields = [text, alias, category.label, taskLabel ?? ""] + pages.flatMap(\.tags) + stamps
        return fields.map(ArchiveText.compact).joined(separator: " ")
    }
}

enum ArchiveText {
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
        s.split(whereSeparator: \.isWhitespace).map { compact(String($0)) }.filter { !$0.isEmpty }
    }
    private static let labels: [(String, [String])] = [
        ("賞味期限", ["賞味期限"]), ("消費期限", ["消費期限"]), ("製造日", ["製造日", "製造年月日"]),
        ("発行日", ["発行日", "発行年月日"]), ("必着", ["必着"]), ("消印有効", ["消印有効"]),
        ("提出期限", ["提出期限","提出締切","提出〆切","提出日"]), ("返送期限", ["返送期限","返送締切"]),
        ("持参日", ["持参日","持参","持ち物"]), ("締切", ["締切","締め切り","〆切","締め切"]),
        ("期限", ["期限"])
    ]
    // Capture a whole date, never a product code, partial year, or a span.
    private static let datePattern = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9./-])(?:(20[0-9]{2}|令和(?:元|[0-9]{1,2}))(?:年|[./-]))?([0-9]{1,2})(月|[./-])([0-9]{1,2})日?(?![A-Za-z0-9./-])"#
    )
    static func candidates(line: String, confidence: Float, takenAt: Date, calendar: Calendar) -> [DateCandidate] {
        let normal = line.folding(options: .widthInsensitive, locale: Locale(identifier: "ja_JP"))
            .filter { !$0.isWhitespace }
        let ns = normal as NSString
        let matches = datePattern.matches(in: normal, range: NSRange(location: 0, length: ns.length))
        let labelsFound = labels.filter { contains(normal, $0.1) }.map(\.0)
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
            if yearText.hasPrefix("令和") {
                let number = String(yearText.dropFirst(2))
                guard let era = Int(number == "元" ? "1" : number), era > 0 else { return nil }
                year = 2018 + era
                guard year != 2019 || month >= 5 else { return nil }
            } else if known, let explicit = Int(yearText) { year = explicit }
            if !known && calendar.component(.month, from: takenAt) == 12 && month == 1 { year += 1 }
            let parts = DateComponents(year: year, month: month, day: day, hour: 12)
            guard parts.isValidDate(in: calendar), let date = calendar.date(from: parts) else { return nil }
            let trustworthy = confidence >= 0.9 && matches.count == 1 && specific.count == 1 &&
                !contains(normal, ["〜","～","~","から","または","・","か月","翌日","以降"])
            return DateCandidate(id: UUID(), date: date, source: line, label: label, explicitYear: known,
                                 confident: trustworthy)
        }
    }
}
