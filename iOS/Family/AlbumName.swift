import Foundation

enum AlbumName {
    static func display(title: String?, hasShare: Bool, zoneName: String) -> String {
        let suffix = String(zoneName.suffix(4))
        guard hasShare else { return "共有終了・" + suffix }
        guard let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "共有アルバム・" + suffix
        }
        return title
    }

    static func suggest(existing: [String], now: Date = .now) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
        let base = "\(parts.year ?? 0)年\(parts.month ?? 0)月\(parts.day ?? 0)日の写真"
        let names = Set(existing)
        var name = base
        var number = 2
        while names.contains(name) {
            name = "\(base)（\(number)）"
            number += 1
        }
        return name
    }

    static func valid(_ name: String) -> Bool {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...40).contains(value.count) && !value.contains(where: \.isNewline)
    }
}
