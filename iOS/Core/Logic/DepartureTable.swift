import Foundation

struct DepartureTable: Equatable, Sendable, Identifiable {
    let title: String
    let minutes: [Int]
    var id: String { title }
    var text: String { minutes.map(Self.clock).joined(separator: "　") }

    struct Departure: Equatable {
        let minute: Int
        let wait: Int
        var time: String { DepartureTable.clock(minute) }
        var interval: String {
            guard wait > 0 else { return "発車時刻" }
            if wait < 60 { return "あと\(wait)分" }
            return "あと\(wait / 60)時間" + (wait % 60 == 0 ? "" : "\(wait % 60)分")
        }
    }

    func next(at now: Date, calendar: Calendar = ArchiveText.calendar) -> [Departure] {
        let current = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        return minutes.filter { $0 >= current }.prefix(2).map { Departure(minute: $0, wait: $0 - current) }
    }

    static func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    static func read(_ page: CapturePage) -> [DepartureTable] {
        if let replacement = page.tools?.timetable {
            return [DepartureTable(title: "入力した時刻", minutes: times(in: replacement))]
        }
        let value = ArchiveText.foldedLine(page.text)
        let expected = ArchiveText.contains(value, ["時刻表", "発車", "出発時刻", "バス", "行き", "方面", "平日", "土日", "電車", "のりば", "乗り場"])
        let lines = rows(page)
        var order = [String]()
        var tables = [String: Set<Int>]()
        var title = "写真の時刻表"
        var hourly = 0
        for line in lines {
            let heading = ArchiveText.foldedLine(line)
            let labels = ["平日", "土日祝", "土曜日", "日曜・祝日", "日曜", "休日", "土日", "祝日"]
            let matches = labels.filter { heading.contains($0) }.filter { label in
                !labels.contains { $0 != label && $0.contains(label) && heading.contains($0) }
            }
            if matches.count > 1 { return [] }
            if let day = matches.first { title = day }
            let values = times(in: line)
            if !values.isEmpty && !order.contains(title) { order.append(title) }
            if values.count > 1 && !heading.contains(":") { hourly += 1 }
            tables[title, default: []].formUnion(values)
        }
        guard expected || hourly > 1 else { return [] }
        return order.compactMap { title in
            guard let minutes = tables[title], minutes.count >= 2 else { return nil }
            return Self(title: title, minutes: minutes.sorted())
        }
    }

    static func times(in line: String) -> [Int] {
        let text = line.folding(options: .widthInsensitive, locale: Locale(identifier: "ja_JP"))
        let tokens = text.matches(ofPattern: #"(?<![0-9])([01]?[0-9]|2[0-3])\s*:\s*([0-5][0-9])(?![0-9])"#)
        if !tokens.isEmpty {
            let values = tokens.compactMap { fields -> Int? in
                guard let hour = Int(fields[1]), let minute = Int(fields[2]) else { return nil }
                return 60 * hour + minute
            }
            return Set(values).sorted()
        }
        guard let row = text.matches(ofPattern: #"^\s*([01]?[0-9]|2[0-3])(?:\s*[時|｜]\s*|\s+)((?:[0-5][0-9]分?[\s、,・]*)+)$"#).first,
              let hour = Int(row[1]) else { return [] }
        return row[2].matches(ofPattern: #"[0-5][0-9]"#).compactMap { Int($0[0]).map { hour * 60 + $0 } }
    }

    private static func rows(_ page: CapturePage) -> [String] {
        let lines = page.text.components(separatedBy: "\n")
        guard let regions = page.regions, lines.count == regions.count else { return lines }
        let parts = zip(lines, regions).sorted { $0.1.bounds.midY < $1.1.bounds.midY }
        var rows = [[(String, TextRegion)]]()
        for pair in parts {
            if let last = rows.last?.first?.1.bounds,
               abs(last.midY - pair.1.bounds.midY) < min(last.height, pair.1.bounds.height) * 0.6 {
                rows[rows.count - 1].append(pair)
            } else { rows.append([pair]) }
        }
        return rows.map { row in
            row.sorted { $0.1.bounds.midX < $1.1.bounds.midX }.map(\.0).joined(separator: " ")
        }
    }
}
