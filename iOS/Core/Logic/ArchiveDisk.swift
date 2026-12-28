import Foundation

enum ArchiveError: LocalizedError {
    case unsupportedImage, missing, notReady, invalidLead, past, permissions, full
    var errorDescription: String? {
        switch self {
        case .unsupportedImage: return "写真を開けませんでした。もう一度撮るか、別の画像を選んでください。"
        case .missing: return "元の記録が見つかりません。"
        case .notReady: return "記録を開けません。iPhoneのロックを解除し、Obotokを開き直してください。"
        case .invalidLead: return "次回の通知に使うには、日付が1つだけの記録で、期限の30日前から当日までの日時を選んでください。"
        case .past: return "通知する日時は今より後にしてください。"
        case .permissions: return "通知がオフです。iPhoneの「設定」でObotokの通知を許可してください。"
        case .full: return "これ以上通知を予約できません。不要な通知を取り消してください。"
        }
    }
}

enum RecordEdit: Sendable {
    case alias(String), category(CaptureCategory?), pinned(Bool), completed(Bool)
    case tools(UUID, PhotoTools)

    func apply(to record: inout CaptureRecord) {
        switch self {
        case .alias(let name):
            record.alias = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        case .category(let value):
            record.categoryOverride = value
        case .pinned(let value):
            record.isPinned = value
        case .tools(let id, let value):
            if let index = record.pages.firstIndex(where: { $0.id == id }) {
                record.pages[index].tools = value
            }
        case .completed(let value):
            record.isCompleted = value
            if value {
                record.reminder = nil
                record.optedOut = true
                for index in record.pages.indices {
                    record.pages[index].tools?.timer = nil
                    if record.pages[index].tools?.reply?.answer == .waiting {
                        record.pages[index].tools?.reply = nil
                    }
                }
            }
        }
    }
}

struct ArchiveOptions: Codable, Sendable {
    var autoSince: Date?
    var rules = [String: LeadTime]()
}

struct ArchiveSnapshot: Sendable {
    let version: Int
    let records: [CaptureRecord]
    let index: [UUID: RecordIndex]
    let options: ArchiveOptions
    let unreadableCount: Int
    let unavailable: Set<UUID>
    let settingsRecovered: Bool

    var widgetDeadlines: [Date] {
        records.compactMap { $0.widgetDeadline(using: index[$0.id]) }
    }
}

struct PageReading: Sendable {
    var text: String
    var tags: [String]
    var dates: [DateCandidate]
    var regions: [TextRegion]?
    var qrCodes: [QRCode]?
}

// Only this actor writes the archive. A page is identified by a stable UUID, never a row index.
// Each record has its own small atomic manifest. Its images are immutable.
actor ArchiveDisk {
    private let root: URL
    private var settingsURL: URL { root.appendingPathComponent("settings.json") }
    private var records = [UUID: CaptureRecord]()
    private var index = [UUID: RecordIndex]()
    private var tasks = [UUID: Preparation]()
    private var notices = [UUID: String]()
    private var unreadable = Set<UUID>()
    private var options = ArchiveOptions()
    private var recoveredSettings = false
    private var version = 0
    private let files = FileManager.default
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    static let formats = ["jpg", "heic", "heif", "png", "webp", "tiff", "gif", "avif", "image"]

    init(root: URL) { self.root = root }

    nonisolated static func url(_ page: CapturePage, in root: URL) -> URL {
        let ext = formats.contains(page.format) ? page.format : "image"
        return root.appendingPathComponent(page.recordID.uuidString, isDirectory: true)
            .appendingPathComponent(page.id.uuidString).appendingPathExtension(ext)
    }

    nonisolated func url(for page: CapturePage) -> URL { Self.url(page, in: root) }

    private func folder(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func write(_ bytes: Data, to url: URL) throws {
        #if os(iOS)
        try bytes.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try bytes.write(to: url, options: .atomic)
        #endif
    }

    private func prepare(_ url: URL) throws {
        #if os(iOS)
        try files.createDirectory(at: url, withIntermediateDirectories: true,
                                  attributes: [.protectionKey: FileProtectionType.complete])
        var dir = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        #else
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        #endif
    }

    private func snapshot() -> ArchiveSnapshot {
        var list = Array(records.values)
        let revisions = Dictionary(grouping: notices.keys.compactMap { records[$0] }.filter(\.isRevision)) {
            notices[$0.id]
        }
        for i in list.indices {
            let item = list[i]
            list[i].rule = tasks[item.id].flatMap { options.rules[$0.rawValue] }
            if let key = notices[item.id], let matches = revisions[key],
               matches.contains(where: { $0.id != item.id && item.sameNoticePeriod(as: $0) }) {
                list[i].superseded = true
                if item.automatic { list[i].reminder = nil }
            }
        }
        list.sort { lhs, rhs in
            if lhs.createdAt == rhs.createdAt { return lhs.id.uuidString > rhs.id.uuidString }
            return lhs.createdAt > rhs.createdAt
        }
        return ArchiveSnapshot(version: version, records: list, index: index, options: options, unreadableCount: unreadable.count,
                               unavailable: unreadable, settingsRecovered: recoveredSettings)
    }

    func load() throws -> ArchiveSnapshot {
        if version > 0 && unreadable.isEmpty { return snapshot() }
        try prepare(root)
        let urls = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        if urls.contains(where: { $0.lastPathComponent == settingsURL.lastPathComponent }) {
            let bytes = try Data(contentsOf: settingsURL)
            do {
                options = try decoder.decode(ArchiveOptions.self, from: bytes)
            } catch is DecodingError {
                // Preserve a damaged preference file, never block the camera or
                // silently opt anybody in. Individual photo records are independent.
                try files.moveItem(at: settingsURL, to: root.appendingPathComponent(".settings-" + UUID().uuidString))
                options = ArchiveOptions()
                recoveredSettings = true
            }
        }
        for url in urls {
            let name = url.lastPathComponent
            if name.hasPrefix(".deleted-") ||
                (name.hasPrefix(".restore-") && UUID(uuidString: String(name.dropFirst(9))) != nil) {
                try? files.removeItem(at: url)
                continue
            }
            guard let id = UUID(uuidString: name), records[id] == nil else { continue }
            do {
                let members = try files.contentsOfDirectory(at: url, includingPropertiesForKeys: [.creationDateKey])
                let manifest = url.appendingPathComponent("record.json")
                let hasManifest = members.contains { $0.lastPathComponent == "record.json" }
                var record: CaptureRecord
                if hasManifest {
                    record = try decoder.decode(CaptureRecord.self, from: Data(contentsOf: manifest))
                    guard record.id == id, !record.pages.isEmpty,
                          record.pages.allSatisfy({ $0.recordID == id && Self.formats.contains($0.format) })
                    else { throw ArchiveError.missing }
                } else {
                    record = CaptureRecord(id: id, createdAt: Date(), pages: [])
                }
                // A force-quit between the image write and manifest write must not hide that page.
                let known = Set(record.pages.map(\.id))
                let recovered = members.compactMap { file -> CapturePage? in
                    guard Self.formats.contains(file.pathExtension),
                          let pageID = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                          !known.contains(pageID) else { return nil }
                    let stamp = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate
                    return CapturePage(id: pageID, recordID: id, format: file.pathExtension, createdAt: stamp ?? Date())
                }.sorted { $0.createdAt < $1.createdAt }
                if !recovered.isEmpty {
                    if !hasManifest {
                        record = CaptureRecord(id: id, createdAt: recovered[0].createdAt, pages: recovered)
                    } else {
                        record.pages += recovered
                        if record.automatic { record.reminder = nil }
                    }
                    try write(encoder.encode(record), to: manifest)
                }
                record.discardInvalidAutomaticReminder()
                if !record.pages.isEmpty { updateIndex(record) }
                unreadable.remove(id)
            } catch {
                // A single damaged record cannot invalidate its neighbors or be overwritten.
                unreadable.insert(id)
            }
        }
        version += 1
        return snapshot()
    }

    private func updateIndex(_ record: CaptureRecord) {
        records[record.id] = record
        index[record.id] = record.searchIndex
        tasks[record.id] = record.preparation
        notices[record.id] = record.restoredCopy == true ? nil : record.noticeKey
    }

    private func save(_ record: CaptureRecord, pagesChanged: Bool = true) throws {
        try write(encoder.encode(record), to: folder(record.id).appendingPathComponent("record.json"))
        if pagesChanged {
            updateIndex(record)
        } else {
            records[record.id] = record
            index[record.id]?.updateLabels(from: record)
        }
        version += 1
    }

    private func saveSettings(_ value: ArchiveOptions) throws {
        try write(encoder.encode(value), to: settingsURL)
        options = value
        version += 1
    }

    func insert(_ bytes: Data, format: String, addingTo target: UUID?, sourceID: UUID?,
                at date: Date) throws -> (UUID, ArchiveSnapshot) {
        guard version > 0 else { throw ArchiveError.notReady }
        guard !bytes.isEmpty, Self.formats.contains(format) else { throw ArchiveError.unsupportedImage }
        let id = target ?? sourceID ?? UUID()
        let pageID = sourceID ?? UUID()
        guard !unreadable.contains(id) else { throw ArchiveError.notReady }
        if let sourceID, let existing = records[id], let page = existing.pages.first(where: { $0.id == sourceID }) {
            let saved = try Data(contentsOf: Self.url(page, in: root), options: .mappedIfSafe)
            guard saved == bytes else { throw ArchiveError.notReady }
            return (id, snapshot())
        }
        if target != nil && records[id] == nil { throw ArchiveError.missing }
        if target == nil && records[id] != nil { throw ArchiveError.missing }
        var record = records[id] ?? CaptureRecord(id: id, createdAt: date, pages: [])
        let page = CapturePage(id: pageID, recordID: id, format: format, createdAt: date)
        let url = Self.url(page, in: root)
        if records[id] == nil { try prepare(folder(id)) }
        if files.fileExists(atPath: url.path) { throw ArchiveError.notReady }
        try write(bytes, to: url)
        record.pages.append(page)
        if record.automatic { record.reminder = nil }
        do { try save(record) }
        catch {
            // Never acknowledge a failing save. On a process crash, load() recovers a committed image.
            try? files.removeItem(at: url)
            throw error
        }
        return (id, snapshot())
    }

    func restore(_ photos: [(data: Data, format: String)], at date: Date) throws -> (UUID, ArchiveSnapshot) {
        guard version > 0 else { throw ArchiveError.notReady }
        guard BackupPages.countRange.contains(photos.count) else { throw BackupIssue.size }
        let id = UUID()
        let staging = root.appendingPathComponent(".restore-" + id.uuidString, isDirectory: true)
        try prepare(staging)
        defer { if files.fileExists(atPath: staging.path) { try? files.removeItem(at: staging) } }
        var record = CaptureRecord(id: id, createdAt: date, pages: [], restoredCopy: true, optedOut: true)
        let pageLimit = photos.count == 1 ? BackupPages.maxSingle : BackupPages.maxPage
        var remaining = photos.count == 1 ? BackupPages.maxSingle : BackupPages.maxTotal
        for (data, format) in photos {
            try Task.checkCancellation()
            guard !data.isEmpty, Self.formats.contains(format) else { throw ArchiveError.unsupportedImage }
            guard data.count <= min(remaining, pageLimit) else { throw BackupIssue.size }
            remaining -= data.count
            let page = CapturePage(id: UUID(), recordID: id, format: format, createdAt: date)
            try write(data, to: staging.appendingPathComponent(page.id.uuidString).appendingPathExtension(format))
            record.pages.append(page)
        }
        try write(encoder.encode(record), to: staging.appendingPathComponent("record.json"))
        try Task.checkCancellation()
        try files.moveItem(at: staging, to: folder(id))
        updateIndex(record)
        version += 1
        return (id, snapshot())
    }

    func finish(_ page: CapturePage, reading: PageReading?, now: Date = Date()) throws -> ArchiveSnapshot {
        guard var record = records[page.recordID],
              let i = record.pages.firstIndex(where: { $0.id == page.id && $0.pending }) else { return snapshot() }
        record.pages[i].text = reading?.text ?? ""
        record.pages[i].tags = reading?.tags ?? []
        record.pages[i].regions = reading?.regions
        if let codes = reading?.qrCodes { record.pages[i].qrCodes = codes }
        record.pages[i].dates = reading?.dates ?? []
        record.pages[i].pending = false
        record.pages[i].failed = reading == nil
        if record.restoredCopy != true, let key = record.noticeKey {
            let matches = notices.filter { $0.key != record.id && $0.value == key }.keys
            for otherID in matches {
                guard var sibling = records[otherID], !sibling.isCompleted, record.sameNoticePeriod(as: sibling),
                      record.isRevision || sibling.isRevision else { continue }
                if sibling.automatic {
                    sibling.reminder = nil
                    sibling.automatic = false
                    sibling.optedOut = true
                    try save(sibling)
                }
                record.optedOut = true
            }
        }
        if let since = options.autoSince, record.createdAt >= since, record.reminder == nil {
            record.rule = record.preparation.flatMap { options.rules[$0.rawValue] }
            if let alarm = record.automaticDate(now: now, calendar: ArchiveText.calendar) {
                record.automatic = true
                record.reminder = alarm
            }
            record.rule = nil
        }
        try save(record)
        return snapshot()
    }

    enum Change: Sendable {
        case edit(RecordEdit), retry, reminder(Date?, remember: Bool), forget, delete
    }

    func change(_ id: UUID, _ edit: Change, now: Date = Date()) throws -> ArchiveSnapshot {
        guard var record = records[id] else { throw ArchiveError.missing }
        switch edit {
        case .edit(let change):
            change.apply(to: &record)
            try save(record, pagesChanged: false)
            return snapshot()
        case .retry:
            for i in record.pages.indices where record.pages[i].failed || record.pages[i].text.isEmpty {
                record.pages[i].pending = true
                record.pages[i].failed = false
            }
            if record.automatic { record.reminder = nil }
        case .reminder(let date, let remember):
            if let date, date <= now { throw ArchiveError.past }
            if date != nil, (record.reminder ?? .distantPast) <= now,
               records.values.filter({ ($0.reminder ?? .distantPast) > now }).count >= 60 { throw ArchiveError.full }
            record.reminder = date
            if date != nil { record.isCompleted = false }
            record.automatic = false
            record.optedOut = true
            if remember, let date {
                guard let task = record.preparation,
                      let lead = record.remember(date, calendar: ArchiveText.calendar) else { throw ArchiveError.invalidLead }
                var next = options
                next.rules[task.rawValue] = lead
                try save(record)
                try saveSettings(next)
                return snapshot()
            }
        case .forget:
            if let task = record.preparation {
                var next = options
                next.rules[task.rawValue] = nil
                try saveSettings(next)
            }
            return snapshot()
        case .delete:
            let retired = root.appendingPathComponent(".deleted-" + id.uuidString, isDirectory: true)
            try files.moveItem(at: folder(id), to: retired)
            records[id] = nil
            index[id] = nil
            tasks[id] = nil
            notices[id] = nil
            version += 1
            try files.removeItem(at: retired)
            return snapshot()
        }
        try save(record)
        return snapshot()
    }

    func setAuto(_ enabled: Bool, now: Date = Date()) throws -> ArchiveSnapshot {
        guard version > 0 else { throw ArchiveError.notReady }
        var next = options
        next.autoSince = enabled ? now : nil
        if !enabled {
            for var record in Array(records.values) where record.automatic && record.reminder != nil {
                record.reminder = nil
                record.automatic = false
                record.optedOut = true
                try save(record)
            }
        }
        try saveSettings(next)
        return snapshot()
    }

    func data(_ page: CapturePage) throws -> Data {
        try Data(contentsOf: Self.url(page, in: root))
    }
}
