import Foundation

enum PhotoTool: String, CaseIterable, Codable, Identifiable, Sendable {
    case note, timer, packing, timetable, route, reference, seat, reply, pace
    var id: Self { self }

    var title: String {
        switch self {
        case .note: return "次回の自分に付箋を残す"
        case .timer: return "レシピタイマー"
        case .packing: return "絵で見る持ち物"
        case .timetable: return "次の出発を調べる"
        case .route: return "帰り道をたどる"
        case .reference: return "別紙とつなぐ"
        case .seat: return "座席表で見る"
        case .reply: return "返事が届いたか確認する"
        case .pace: return "宿題のペースを決める"
        }
    }
}

struct PhotoTools: Codable, Equatable, Sendable {
    var preferred: PhotoTool?
    var hidden: Bool?
    var note: ReturnNote?
    var hiddenNote: UUID?
    var timer: RecipeTimer?
    var packing: [PackingItem]?
    var timetable: String?
    var route: PhotoRoute?
    var reference: UUID?
    var rejected: Set<UUID>?
    var seat: SeatLink?
    var reply: ReplyCheck?
    var pace: PagePlan?
}

struct ReturnNote: Codable, Equatable, Sendable {
    let topic: String
    let message: String

    static func normalize(_ text: String) -> String {
        ArchiveText.compact(text)
            .replacingOccurrences(of: "ウンドウカイ", with: "運動会")
            .replacingOccurrences(of: "ウンドウ会", with: "運動会")
    }

    static func event(in text: String) -> String? {
        let value = normalize(text)
        let events = ["運動会", "遠足", "発表会", "お泊まり会", "参観日", "水遊び", "保護者会", "授業参観",
                      "文化祭", "夏祭り", "体育祭", "キャンプ", "旅行", "検診", "入学式", "卒園式"]
        let found = events.filter { value.contains(normalize($0)) }
        return found.count == 1 ? found.first : nil
    }

    func matches(_ source: CapturePage, to page: CapturePage, title: String) -> Bool {
        guard source.recordID != page.recordID, source.createdAt < page.createdAt else { return false }
        let target = title + "\n" + page.text
        let words = topic.split(whereSeparator: \.isWhitespace).map { Self.normalize(String($0)) }
        let normalized = Self.normalize(target)
        guard !words.isEmpty, words.allSatisfy({ !$0.isEmpty && normalized.contains($0) }) else { return false }
        for pattern in [#"[ぁ-んァ-ヶ一-龥a-z]{1,16}(?:幼稚園|保育園|こども園|小学校|中学校|(?<!公)園(?!庭|児|内|外|長|バス))"#,
                        #"[ぁ-んァ-ヶ一-龥a-z0-9]{1,8}組(?!み|む|合|織)"#] {
            func identities(_ text: String) -> Set<String> {
                Set(ArchiveText.foldedLine(text.replacingOccurrences(of: "\n", with: "/"))
                    .matches(ofPattern: pattern).map { Self.normalize($0[0]) })
            }
            let original = identities(source.text)
            if !original.isEmpty && original != identities(page.text) { return false }
        }
        if let event = Self.event(in: topic) {
            for season in ["春", "夏", "秋", "冬"] where Self.normalize(source.text).contains(season + "ノ" + Self.normalize(event)) {
                if !normalized.contains(season + "ノ" + Self.normalize(event)) { return false }
            }
        }
        return true
    }
}

struct RecipeTimer: Codable, Equatable, Sendable {
    let id: UUID
    let seconds: Int
    let step: String
    let next: String?
    var end: Date?
    private var paused: Int

    init(seconds: Int, step: String, next: String?, now: Date) {
        id = UUID()
        self.seconds = seconds
        self.step = step
        self.next = next
        end = now.addingTimeInterval(Double(seconds))
        paused = 0
    }

    func remaining(at now: Date) -> Int {
        guard let end else { return paused }
        return Int(max(0, min(Double(seconds), end.timeIntervalSince(now).rounded(.up))))
    }

    mutating func toggle(at now: Date) {
        let left = remaining(at: now)
        guard left > 0 else { return }
        if end != nil {
            paused = left
            end = nil
        } else {
            end = now.addingTimeInterval(Double(paused))
        }
    }

    static func duration(_ seconds: Int) -> String {
        (seconds >= 60 ? "\(seconds / 60)分" : "") + (seconds % 60 == 0 ? "" : "\(seconds % 60)秒")
    }
}

struct PackingItem: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var nickname = ""
    var photo: UUID?
    var checked = false

    var label: String { nickname.isEmpty ? name : nickname }

    static func suggested(_ names: [String], from pages: [CapturePage]) -> [PackingItem] {
        var previous: [String: PackingItem] = [:]
        let lists = pages.filter { $0.tools?.packing != nil }.sorted { $0.createdAt > $1.createdAt }
        for page in lists {
            for item in page.tools?.packing ?? [] {
                let word = ArchiveText.compact(item.name)
                if previous[word] == nil { previous[word] = item }
            }
        }
        return names.map { name in
            let match = previous[ArchiveText.compact(name)]
            return PackingItem(name: name, nickname: match?.nickname ?? "", photo: match?.photo)
        }
    }
}

struct PhotoRoute: Codable, Equatable, Sendable {
    var page: UUID
    var arrived = false

    func position(in pages: [CapturePage]) -> Int {
        pages.firstIndex(where: { $0.id == page }).map { pages.count - 1 - $0 } ?? 0
    }
}

struct SeatLink: Codable, Equatable, Sendable {
    let code: String
    let page: UUID
    var mark: CGPoint?
}

struct ReplyCheck: Codable, Equatable, Sendable {
    enum Answer: String, Codable, Sendable { case waiting, missing, received }
    var id = UUID()
    let due: Date
    var answer: Answer = .waiting
}

struct PagePlan: Codable, Equatable, Sendable {
    var done: Int
    var total: Int
    var deadline: Date
    var rest = 0
    var remaining: Int { max(0, total - done) }

    func schedule(from today: Date, calendar: Calendar = ArchiveText.calendar) -> Schedule? {
        guard (1...99_999).contains(total), (0...total).contains(done),
              let distance = calendar.dateComponents([.day], from: calendar.startOfDay(for: today),
                                                      to: calendar.startOfDay(for: deadline)).day,
              distance >= 0 else { return nil }
        let days = distance + 1
        return Schedule(pages: remaining, days: days, rest: min(max(rest, 0), distance))
    }

    struct Schedule: Equatable {
        let pages: Int
        let days: Int
        let rest: Int
        var active: Int { days - rest }
        var minimum: Int { pages / active }
        var maximum: Int { minimum + (pages % active > 0 ? 1 : 0) }
        var rate: String { minimum == maximum ? "\(minimum)" : "\(minimum)〜\(maximum)" }

        func count(on index: Int) -> Int? {
            guard (rest..<days).contains(index) else { return nil }
            return minimum + (index - rest < pages % active ? 1 : 0)
        }
    }
}

extension CapturePage {
    var toolSummary: String? {
        guard let tools, tools.hidden != true else { return nil }
        if let timer = tools.timer {
            if timer.end == nil { return "タイマーを一時停止中" }
            return timer.remaining(at: .now) > 0 ? "タイマー計測中" : (timer.next ?? "タイマー終了")
        }
        if let reply = tools.reply {
            switch reply.answer {
            case .received: return "返事を確認済み"
            case .missing: return "問い合わせ先を確認"
            case .waiting: return reply.due > .now ? "返事を待っています" : "返事は届いた？"
            }
        }
        if let list = tools.packing, !list.isEmpty {
            let count = list.filter(\.checked).count
            return count == list.count ? "ぜんぶそろった！" : "持ち物　\(count) / \(list.count)"
        }
        if let route = tools.route { return route.arrived ? "到着しました" : "帰り道をたどる" }
        if let plan = tools.pace { return plan.remaining == 0 ? "宿題おわり！" : "残り\(plan.remaining)ページ" }
        if let note = tools.note { return "次の\(note.topic)にメモあり" }
        if let seat = tools.seat { return seat.code + "の座席表" }
        if tools.reference != nil { return "別紙あり" }
        return tools.preferred?.title
    }
}
