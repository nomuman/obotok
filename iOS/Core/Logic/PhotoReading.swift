import Foundation

extension String {
    func matches(ofPattern pattern: String) -> [[String]] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let text = self as NSString
        return expression.matches(in: self, range: NSRange(location: 0, length: text.length)).map { match in
            (0..<match.numberOfRanges).map {
                let range = match.range(at: $0)
                return range.location == NSNotFound ? "" : text.substring(with: range)
            }
        }
    }
}

struct PhotoHints: Sendable {
    struct Step: Equatable, Sendable {
        let seconds: Int
        let source: String
        let next: String?
        var label: String { RecipeTimer.duration(seconds) }
    }

    let pageID: UUID
    let event: String?
    let steps: [Step]
    let items: [String]
    let departures: [DepartureTable]
    let parking: Bool
    let reference: String?
    let seat: SeatNumber?
    let reply: String?
    let contact: String?
    let plan: PagePlan?

    init(page: CapturePage, alias: String = "") {
        pageID = page.id
        let lines = page.text.split(whereSeparator: \.isNewline).map(String.init)
        let text = alias + "\n" + page.text
        let compact = ArchiveText.foldedLine(text)
        event = ReturnNote.event(in: text)
        steps = Self.steps(in: lines)
        items = Self.packing(in: lines)
        departures = DepartureTable.read(page)
        parking = ArchiveText.contains(compact, ["駐車場", "駐輪場", "パーキング", "parking", "車を停め", "車を止め", "駐車位置"])
        reference = lines.first {
            ArchiveText.contains(ArchiveText.foldedLine($0), ["別紙", "別添", "別図", "添付の地図", "地図参照"])
        }
        seat = SeatNumber.read(lines)
        reply = lines.first {
            ArchiveText.contains(ArchiveText.foldedLine($0), ["当落", "抽選結果", "選考結果", "合否", "結果通知",
                                                        "結果をお知らせ", "結果をメール", "返信予定", "回答予定", "連絡がない場合"])
        }
        contact = lines.first {
            ArchiveText.contains(ArchiveText.foldedLine($0), ["問い合わせ", "問合せ", "問合わせ", "連絡先", "電話", "tel:", "受付窓口"])
        }
        plan = Self.plan(page, text: compact)
    }

    func choices(for page: CapturePage, previous: Bool, hasRoute: Bool) -> [PhotoTool] {
        let tools = page.tools ?? PhotoTools()
        var result = [PhotoTool]()
        if tools.timer != nil { result.append(.timer) }
        if tools.reply != nil { result.append(.reply) }
        if hasRoute { result.append(.route) }
        if previous || tools.note != nil { result.append(.note) }
        if seat != nil || tools.seat != nil { result.append(.seat) }
        if reference != nil || tools.reference != nil { result.append(.reference) }
        if !steps.isEmpty { result.append(.timer) }
        if !departures.isEmpty || tools.timetable != nil { result.append(.timetable) }
        if reply != nil { result.append(.reply) }
        if plan != nil || tools.pace != nil { result.append(.pace) }
        if !items.isEmpty || tools.packing != nil { result.append(.packing) }
        if parking { result.append(.route) }
        if event != nil { result.append(.note) }
        if let preferred = tools.preferred { result.insert(preferred, at: 0) }
        var seen = Set<PhotoTool>()
        return result.filter { seen.insert($0).inserted }
    }

    private static func steps(in lines: [String]) -> [Step] {
        var result = [Step]()
        for (index, line) in lines.enumerated() {
            let value = ArchiveText.foldedLine(line)
            guard value.contains("分") || value.contains("秒") else { continue }
            let verbs = ["ゆで", "茹で", "茹る", "煮", "焼", "加熱", "レンジ", "蒸", "炊", "炒", "いため", "揚げ",
                         "休ませ", "寝かせ", "冷や", "温め", "沸騰", "湯を", "熱湯", "オーブン", "混ぜ", "解凍", "漬け", "煎る"]
            let context = index > 0 && value.count < 10 ? ArchiveText.foldedLine(lines[index - 1]) + value : value
            guard ArchiveText.contains(context, verbs),
                  !ArchiveText.contains(value, ["〜", "～", "~", "以上", "以下", "以内", "未満", "分後", "分前", "秒後", "秒前"]),
                  value.range(of: #"[0-9](?:時間|(?:分|秒)?(?:から|[-−–—ー.])[0-9])"#, options: .regularExpression) == nil else { continue }
            let matches = value.matches(ofPattern: #"(?<![0-9.:時])(?:([0-9]{1,3})分(?:([0-9]{1,2})秒|半)?|([0-9]{1,3})秒)(?!の[0-9])"#)
            for match in matches {
                let minutes = Int(match[1]) ?? 0
                let extra = Int(match[2]) ?? 0
                let seconds = minutes * 60 + extra + (Int(match[3]) ?? 0) + (match[0].hasSuffix("半") ? 30 : 0)
                guard extra < 60, (1...21_600).contains(seconds) else { continue }
                let next = index + 1 < lines.count ? lines[index + 1] : nil
                result.append(Step(seconds: seconds, source: line, next: next))
            }
        }
        return result
    }

    private static func packing(in lines: [String]) -> [String] {
        let headings = ["持ち物", "もちもの", "持参品", "持ってくるもの", "用意するもの", "持っていくもの"]
        var result = [String]()
        var collecting = false
        var seen = Set<String>()
        for line in lines {
            var content = ArchiveText.foldedLine(line)
            if let heading = headings.first(where: { content.contains($0) }), let range = content.range(of: heading) {
                collecting = true
                if let original = line.range(of: heading) {
                    content = String(line[original.upperBound...])
                } else { content = String(content[range.upperBound...]) }
                if content.hasPrefix("は") { content.removeFirst() }
                if ArchiveText.contains(content, ["不要", "いりません", "ありません"]) { collecting = false; continue }
            } else if collecting {
                if ArchiveText.contains(content, ["日時", "提出", "時間", "場所", "集合", "問い合わせ", "連絡先", "注意", "費用", "日程", "締切", "※", "。", ":", "【", "ください"]) ||
                    content.range(of: #"\d+(?:月|日|時|円)"#, options: .regularExpression) != nil { break }
                content = line
            }
            guard collecting else { continue }
            let parts = content.components(separatedBy: CharacterSet(charactersIn: "、,，・●□☐■／/：:\t　 "))
            for part in parts {
                let word = part.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "【】[]•-〇○")))
                guard (1...24).contains(word.count), !ArchiveText.contains(word, ["不要", "いりません", "禁止", "なし", "ください", "名前", "記入", "場合", "ません"]),
                      !word.allSatisfy(\.isNumber), !ArchiveText.compact(word).isEmpty,
                      seen.insert(ArchiveText.compact(word)).inserted else { continue }
                result.append(word)
            }
            if result.count >= 24 { break }
        }
        return Array(result.prefix(24))
    }

    private static func plan(_ page: CapturePage, text: String) -> PagePlan? {
        guard ArchiveText.contains(text, ["ドリル", "宿題", "ワーク", "課題", "問題集", "夏休み", "冬休み", "ページまで完了"]) else { return nil }
        let fraction = text.matches(ofPattern: #"(?<![0-9/])([0-9]{1,5})/([0-9]{1,5})ページ"#).first
        let finished = text.matches(ofPattern: #"([0-9]{1,5})ページ(?:まで)?(?:完了|終了|済|終わ)"#).first
        let target = text.matches(ofPattern: #"(?:全部で|全|合計|目標|総ページ数:?)([0-9]{1,5})ページ"#).first
        let done = Int(fraction?[1] ?? finished?[1] ?? "0") ?? 0
        guard let total = Int(fraction?[2] ?? target?[1] ?? ""), total > 0, done <= total,
              let date = page.dates.last(where: { $0.isDeadline || ArchiveText.contains($0.source, ["まで", "提出", "目標"]) })
                ?? (page.dates.count == 1 ? page.dates.first : nil) else { return nil }
        return PagePlan(done: done, total: total, deadline: date.date)
    }

    func checkDate(on page: CapturePage, now: Date, calendar: Calendar = ArchiveText.calendar) -> Date {
        let date = page.dates.first(where: { $0.source == reply }) ?? (page.dates.count == 1 ? page.dates.first : nil)
        let base = date?.date ?? now
        let text = ArchiveText.foldedLine(date?.source ?? "")
        let hour = text.matches(ofPattern: #"(?<![0-9])([0-9]{1,2})(?:時|:)"#).first.flatMap { Int($0[1]) } ?? 0
        let evening = calendar.date(bySettingHour: min(23, max(19, hour + 2)), minute: 0, second: 0, of: base)
        if let evening, evening > now { return evening }
        return calendar.date(byAdding: .hour, value: 1, to: now) ?? now
    }
}

struct SeatNumber: Equatable, Sendable {
    let row: String
    let number: String
    let source: String
    var label: String { "\(row)列 \(number)番" }

    static func read(_ lines: [String]) -> Self? {
        var seats = [Self]()
        for line in lines {
            let value = ArchiveText.foldedLine(line)
            for parts in value.matches(ofPattern: #"(?<![a-z0-9])([a-z]{1,2}|[0-9]{1,3})列[-ー]?([0-9]{1,4})番"#) {
                seats.append(Self(row: parts[1].uppercased(), number: parts[2], source: line))
            }
        }
        return seats.count == 1 ? seats.first : nil
    }

    func location(in page: CapturePage) -> CGPoint? {
        let lines = page.text.components(separatedBy: "\n")
        guard let regions = page.regions, lines.count == regions.count else { return nil }
        var exact = [CGRect](), rows = [CGRect](), columns = [CGRect]()
        for (line, region) in zip(lines, regions) where !region.bounds.isEmpty {
            let value = ArchiveText.foldedLine(line).uppercased()
            if value == "\(row)列\(number)番" || value == "\(row)-\(number)" {
                exact.append(region.bounds)
                continue
            }
            let label = line.folding(options: .widthInsensitive, locale: Locale(identifier: "ja_JP")).uppercased()
            let first = label.split(whereSeparator: \.isWhitespace).first.map(String.init)
            for part in region.numbers where part.start >= 0 && part.length > 0 && !part.bounds.isEmpty {
                let digits = String(line.dropFirst(part.start).prefix(part.length))
                if ArchiveText.foldedLine(digits) == number && value != number + "番" {
                    if first == row || first == row + "列" { exact.append(part.bounds) }
                    else { columns.append(part.bounds) }
                }
            }
            if value == row || value == row + "列" { rows.append(region.bounds) }
            if value == number || value == number + "番" { columns.append(region.bounds) }
        }
        let point: CGPoint
        if exact.count == 1 {
            point = CGPoint(x: exact[0].midX, y: exact[0].midY)
        } else if rows.count == 1, columns.count == 1, rows[0] != columns[0] {
            point = CGPoint(x: columns[0].midX, y: rows[0].midY)
        } else { return nil }
        return CGRect(x: 0, y: 0, width: 1, height: 1).contains(point) ? point : nil
    }
}

extension CapturePage {
    func relatedPages(in records: [CaptureRecord], seating: Bool) -> [CapturePage] {
        let calendar = ArchiveText.calendar
        let days = Set(dates.map { calendar.startOfDay(for: $0.date) })
        let event = ReturnNote.event(in: text)
        let ignored = seating ? [] : (tools?.rejected ?? [])
        var candidates = [(page: CapturePage, score: Int)]()
        for record in records {
            for other in record.pages where other.id != id && !ignored.contains(other.id) {
                let sameRecord = other.recordID == recordID
                let commonDay = other.dates.contains { days.contains(calendar.startOfDay(for: $0.date)) }
                let words = ArchiveText.foldedLine(record.alias + other.text)
                let seatMap = ArchiveText.contains(words, ["座席表", "座席図", "客席図", "ステージ", "舞台"])
                let related = commonDay && (ArchiveText.contains(words, ["地図", "案内図", "集合", "入口", "東門", "西門", "会場", "別紙"])
                    || (event != nil && ReturnNote.event(in: words) == event))
                guard sameRecord || (seating ? seatMap : related) else { continue }
                let score = (sameRecord ? 4 : 0) + (commonDay ? 2 : 0) + (seatMap == seating ? 1 : 0)
                candidates.append((other, score))
            }
        }
        return candidates.sorted {
            $0.score != $1.score ? $0.score > $1.score : $0.page.createdAt > $1.page.createdAt
        }.map(\.page)
    }
}
