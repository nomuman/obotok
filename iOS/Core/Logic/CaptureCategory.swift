import Foundation

enum CaptureCategory: String, CaseIterable, Codable, Sendable {
    case school, billing, manual, health, civic, contract, document, food, object, other

    var label: String {
        switch self {
        case .school: return "学校・園"
        case .billing: return "領収書・請求書"
        case .manual: return "保証書・取扱説明書"
        case .health: return "医療・健康"
        case .civic: return "行政・手続き"
        case .contract: return "契約・保険"
        case .document: return "その他の書類"
        case .food: return "食品"
        case .object: return "もの"
        case .other: return "その他"
        }
    }

    var isDocument: Bool {
        switch self {
        case .food, .object, .other: return false
        default: return true
        }
    }

    private struct Rule {
        let category: CaptureCategory
        let terms: [String]
        let context: [String]

        init(_ category: CaptureCategory, _ terms: [String], _ context: [String] = []) {
            self.category = category
            self.terms = terms.map(ArchiveText.compact)
            self.context = context.map(ArchiveText.compact)
        }

        func matches(_ text: String) -> Bool {
            ArchiveText.contains(text, terms) && (context.isEmpty || ArchiveText.contains(text, context))
        }
    }

    private static let headings = [
        Rule(.contract, ["保険金請求書", "保険証券", "契約書", "契約申込書", "契約内容確認書", "約款", "保険料控除証明書"]),
        Rule(.billing, ["領収書", "領収証", "レシート", "請求書", "請求明細書", "納品書", "利用明細書", "invoice", "receipt"]),
        Rule(.manual, ["保証書", "保証書付", "保証書付き", "保証書別添", "保証書在中", "取扱説明書", "取扱い説明書",
                       "取り扱い説明書", "取説", "ユーザーズガイド", "ユーザーマニュアル"]),
        Rule(.health, ["処方箋", "処方せん", "お薬手帳", "おくすり手帳", "診察券", "診断書", "診療明細書", "調剤明細書",
                       "予診票", "検査結果", "検査結果報告書", "診療予約票", "薬剤情報提供書"]),
        Rule(.civic, ["住民票", "戸籍謄本", "納税通知書", "課税証明書", "印鑑登録証明書", "転入届", "転出届", "転居届", "交付申請書"])
    ]

    private static let rules = [
        Rule(.billing, ["合計"], ["お預り", "お預かり", "お釣り", "おつり", "消費税", "内税", "外税"]),
        Rule(.billing, ["請求金額", "請求額"], ["振込先", "振込口座", "支払期限", "振込期限"]),
        Rule(.manual, ["保証期間"], ["お買い上げ日", "お買上げ日", "購入日", "販売店", "無償修理"]),
        Rule(.school, ["学校", "幼稚園", "保育園", "保育所", "こども園", "学園"],
                      ["行事予定", "おたより", "だより", "お知らせ", "出欠", "保護者", "給食", "持ち物", "登園", "登校"]),
        Rule(.civic, ["市役所", "区役所", "町役場", "村役場", "税務署", "受付窓口", "交付予定日", "本人確認書類"],
                     ["申請", "手続き", "手続の", "届出", "交付", "納付", "からのお知らせ"]),
        Rule(.school, ["学年だより", "学級だより", "給食だより", "学級通信", "遠足", "授業参観", "保護者の皆",
                       "保護者各位", "保護者会", "校外学習", "修学旅行", "運動会", "入学式", "卒業式", "入園式", "卒園式"]),
        Rule(.health, ["健康診断", "健康診査", "健診結果", "がん検診", "予防接種", "診療明細", "お薬の説明", "お薬情報", "診察予約"]),
        Rule(.contract, ["契約更新", "契約期間", "契約内容", "ご契約者", "更新契約", "賃貸借契約", "保険期間", "保険契約",
                         "保険証券", "共済証書", "火災保険", "自動車保険", "生命保険"]),
        Rule(.civic, ["住民票の写し", "住民税", "市民税", "固定資産税", "納税通知", "確定申告", "児童手当",
                      "マイナンバーカード", "国民年金", "交付通知書"])
    ]

    private static func heading(_ line: String) -> Self? {
        if line.hasPrefix("園ダヨリ") { return .school }
        for rule in headings {
            for title in rule.terms {
                guard let range = line.range(of: title, options: .backwards) else { continue }
                let rest = line[range.upperBound...]
                if rest.isEmpty || rest.first?.isNumber == true || rest.hasPrefix("no") ||
                    rest.hasPrefix("番号") || rest.hasPrefix("合計") || rest.hasPrefix("金額") || rest == "再発行" {
                    return rule.category
                }
            }
        }
        return nil
    }

    static func documentType(in pages: [CapturePage]) -> Self? {
        for page in pages {
            for line in page.text.split(whereSeparator: \.isNewline).prefix(6) {
                if let category = heading(ArchiveText.compact(String(line))) { return category }
            }
            let text = ArchiveText.compact(page.text)
            if text.isEmpty { continue }
            if ArchiveText.contains(text, ["原材料名", "栄養成分表示", "内容量"]) { continue }
            if let match = rules.first(where: { $0.matches(text) }) { return match.category }
        }
        return nil
    }
}

enum ArchiveFilter: Hashable, Sendable {
    case documents
    case category(CaptureCategory)

    var label: String {
        switch self {
        case .documents: return "すべての書類"
        case .category(let category): return category.label
        }
    }

    func includes(_ value: CaptureCategory) -> Bool {
        switch self {
        case .documents: return value.isDocument
        case .category(let category): return category == value
        }
    }
}
