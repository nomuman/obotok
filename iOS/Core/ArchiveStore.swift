import Foundation
import Combine
import UIKit
import UserNotifications

enum ReminderIssue {
    case notAllowed, unconfirmed, limit(Int)

    var message: String {
        switch self {
        case .notAllowed: return ArchiveError.permissions.localizedDescription
        case .unconfirmed: return "予約を確認できない通知があります。Obotokを開き直して、予約状況を確認してください。"
        case .limit(0): return ArchiveError.full.localizedDescription
        case .limit(let count): return "通知は日時が近い順に\(count)件まで予約します。次にObotokを開いたとき、空きがあれば残りを順に予約します。"
        }
    }
}

@MainActor
final class ArchiveStore: ObservableObject {
    enum Confirmation { case pinned, completed, restored }
    let confirmations = PassthroughSubject<Confirmation, Never>()
    @Published private(set) var records: [CaptureRecord] = []
    @Published private(set) var autoReminders = false
    @Published private(set) var ready = false
    @Published private(set) var settingsRecovered = false
    @Published private(set) var scheduled: Set<UUID> = []
    @Published private(set) var schedulingIssue: ReminderIssue?
    @Published var errorMessage: String?
    private var saved: ArchiveSnapshot?
    private var pending: [(id: UUID, edit: RecordEdit)] = []
    private var writer: Task<Void, Never>?
    var savedRecords: [CaptureRecord] { saved?.records ?? [] }
    var savedWidgetDeadlines: [Date] { saved?.widgetDeadlines ?? [] }
    private var searchIndex = [UUID: RecordIndex]()
    private var thumbnails = ArchiveStore.makeThumbnailCache()
    private var reading = false
    private let disk: ArchiveDisk
    private let alarms: LocalAlarms
    private var reminderRequests = [UUID: UUID]()

    convenience init() {
        self.init(disk: ArchiveDisk(root: Self.root), center: DeviceReminderCenter())
    }

    init(disk: ArchiveDisk, center: any ReminderCenter) {
        self.disk = disk
        self.alarms = LocalAlarms(center: center)
    }

    private nonisolated static var root: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Obotok", isDirectory: true)
    }

    nonisolated static func fileURL(for page: CapturePage) -> URL { ArchiveDisk.url(page, in: root) }

    func start() async {
        do {
            let state = try await disk.load()
            apply(state, refresh: true)
            if state.unreadableCount > 0 {
                errorMessage = "一部の記録を開けません。元のファイルは残っています。"
            }
        } catch { errorMessage = ArchiveError.notReady.localizedDescription }
    }

    /// Return only after the private image and its manifest have both been written.
    @discardableResult
    func capture(_ data: Data, addingTo id: UUID? = nil, sourceID: UUID? = nil,
                 capturedAt: Date = .now) async throws -> UUID {
        if !ready { await start() }
        guard ready else { throw ArchiveError.notReady }
        let format = try await PageReader.format(of: data)
        let (saved, state) = try await disk.insert(data, format: format, addingTo: id,
                                                   sourceID: sourceID, at: capturedAt)
        apply(state)
        return saved
    }

    func restore(_ pages: [Data]) async throws {
        if !ready { await start() }
        var photos = [(Data, String)]()
        for data in pages {
            photos.append((data, try await PageReader.format(of: data)))
        }
        let (_, state) = try await disk.restore(photos, at: .now)
        apply(state)
        confirmations.send(.restored)
    }

    func record(_ id: UUID) -> CaptureRecord? { records.first { $0.id == id } }

    var featuredRecord: CaptureRecord? {
        CaptureRecord.featured(in: records, now: .now, calendar: ArchiveText.calendar, index: searchIndex)
    }

    func reminderStatus(for record: CaptureRecord) -> ReminderStatus {
        record.reminderStatus(now: .now, confirmed: scheduled.contains(record.id), hasIssue: schedulingIssue != nil)
    }

    func data(for page: CapturePage) async throws -> Data { try await disk.data(page) }

    func originalPhoto(for page: CapturePage) async -> UIImage? {
        guard let data = try? await self.data(for: page), let image = UIImage(data: data) else { return nil }
        return await image.byPreparingForDisplay() ?? image
    }

    private static func makeThumbnailCache() -> NSCache<NSString, UIImage> {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 48
        cache.totalCostLimit = 20 * 1024 * 1024
        return cache
    }

    func discardThumbnails() { thumbnails = Self.makeThumbnailCache() }

    private func thumbnailKey(_ page: CapturePage, pixels: Int) -> NSString {
        "\(page.recordID)/\(page.id)/\(pixels)" as NSString
    }

    func cachedThumbnail(for page: CapturePage, pixels: Int = 420) -> UIImage? {
        thumbnails.object(forKey: thumbnailKey(page, pixels: pixels))
    }

    func thumbnail(for page: CapturePage, pixels: Int = 420) async -> UIImage? {
        let cache = thumbnails
        let key = thumbnailKey(page, pixels: pixels)
        if let existing = cache.object(forKey: key) { return existing }
        let image = await PageReader.thumbnail(disk.url(for: page), pixels: pixels)
        guard !Task.isCancelled else { return nil }
        if cache === thumbnails, let image, let bitmap = image.cgImage {
            cache.setObject(image, forKey: key, cost: bitmap.bytesPerRow * bitmap.height)
        }
        return image
    }

    func automaticCategory(for record: CaptureRecord) -> CaptureCategory {
        searchIndex[record.id]?.automaticCategory ?? record.automaticCategory
    }

    func category(for record: CaptureRecord) -> CaptureCategory {
        searchIndex[record.id]?.category ?? record.category
    }

    func search(_ query: String, filter: ArchiveFilter? = nil) -> [CaptureRecord] {
        let words = ArchiveText.words(query)
        if words.isEmpty && filter == nil { return records }
        return records.filter { record in
            searchIndex[record.id]?.matches(words, filter: filter) == true
        }
    }

    func setAlias(_ alias: String, for id: UUID) { enqueue(id, .alias(alias)) }
    func setCategory(_ category: CaptureCategory?, for id: UUID) { enqueue(id, .category(category)) }

    func page(_ id: UUID?) -> CapturePage? {
        guard let id else { return nil }
        return records.lazy.flatMap(\.pages).first { $0.id == id }
    }

    func updateTools(_ page: CapturePage, notify: Bool = false, _ change: (inout PhotoTools) -> Void) {
        guard let record = record(page.recordID),
              let current = record.pages.first(where: { $0.id == page.id }) else { return }
        if notify && record.isCompleted {
            errorMessage = "完了した記録には通知を設定できません。「未完了に戻す」を押してください。"
            return
        }
        var tools = current.tools ?? PhotoTools()
        change(&tools)
        guard tools != current.tools else { return }
        enqueue(page.recordID, .tools(page.id, tools))
        if notify {
            Task {
                try? await alarms.authorize()
                await finishEdits()
                alarms.refresh(alarmReport)
            }
        }
    }

    func togglePin(_ id: UUID) {
        if let record = record(id) { enqueue(id, .pinned(!record.isPinned)) }
    }

    func toggleCompleted(_ id: UUID) {
        guard let record = record(id) else { return }
        reminderRequests[id] = nil
        enqueue(id, .completed(!record.isCompleted))
    }

    func delete(_ id: UUID) async {
        guard let original = record(id) else { return }
        reminderRequests[id] = nil
        await edit(id, .delete)
        if record(id) == nil {
            discardThumbnails()
            alarms.removeDelivered(for: original)
        }
    }
    func retry(_ id: UUID) async { await edit(id, .retry) }
    func forgetRule(for id: UUID) async { await edit(id, .forget) }

    func setReminder(_ date: Date?, for id: UUID, remember: Bool = false) async {
        guard record(id) != nil else { return }
        let request = UUID()
        reminderRequests[id] = request
        defer {
            if reminderRequests[id] == request { reminderRequests[id] = nil }
        }
        if date != nil {
            do { try await alarms.authorize() }
            catch {
                if reminderRequests[id] == request && !Task.isCancelled { errorMessage = error.localizedDescription }
                return
            }
        }
        let sameTime = date != nil && record(id)?.reminder == date
        await edit(id, .reminder(date, remember: remember), request: request)
        if sameTime && reminderRequests[id] == request && !Task.isCancelled { retryReminder(for: id) }
    }

    func retryReminder(for id: UUID) {
        guard case .unconfirmed = schedulingIssue, !scheduled.contains(id),
              let time = record(id)?.reminder, time > Date() else { return }
        alarms.refresh(alarmReport)
    }

    func setAutoReminders(_ enabled: Bool) async {
        do {
            if enabled { try await alarms.authorize() }
            apply(try await disk.setAuto(enabled))
        } catch {
            if let current = try? await disk.load() { apply(current) }
            errorMessage = error.localizedDescription
        }
    }

    private func enqueue(_ id: UUID, _ edit: RecordEdit) {
        pending.append((id, edit))
        publishRecords()
        if writer == nil { writer = Task { await saveEdits() } }
    }

    func finishEdits() async { await writer?.value }

    private func saveEdits() async {
        defer { writer = nil }
        while let next = pending.first {
            do {
                let state = try await disk.change(next.id, .edit(next.edit))
                pending.removeFirst()
                apply(state)
                switch next.edit {
                case .pinned(true) where record(next.id)?.isPinned == true: confirmations.send(.pinned)
                case .completed(true) where record(next.id)?.isCompleted == true: confirmations.send(.completed)
                default: break
                }
            } catch {
                pending.removeFirst()
                publishRecords()
                errorMessage = "変更を保存できませんでした。iPhoneのロックを解除し、空き容量を確認してからもう一度お試しください。"
            }
        }
    }

    private func publishRecords() {
        guard let saved else { return }
        var visible = saved.records
        searchIndex = saved.index
        for (id, edit) in pending {
            guard let i = visible.firstIndex(where: { $0.id == id }) else { continue }
            edit.apply(to: &visible[i])
            switch edit {
            case .alias, .category: searchIndex[id]?.updateLabels(from: visible[i])
            case .pinned, .completed, .tools: break
            }
        }
        records = visible
    }

    private func edit(_ id: UUID, _ action: ArchiveDisk.Change, request: UUID? = nil) async {
        await finishEdits()
        if let request, reminderRequests[id] != request || Task.isCancelled { return }
        do { apply(try await disk.change(id, action)) }
        catch {
            if let current = try? await disk.load() { apply(current) }
            if let request, reminderRequests[id] != request || Task.isCancelled { return }
            errorMessage = error.localizedDescription
        }
    }

    private var alarmReport: LocalAlarms.Report {
        { [weak self] ids, issue in
            self?.scheduled = ids
            self?.schedulingIssue = issue
        }
    }

    // A slower caller may resume with a snapshot superseded by another write.
    private func apply(_ state: ArchiveSnapshot, refresh: Bool = false) {
        let version = saved?.version ?? 0
        guard state.version > version || (refresh && state.version == version) else {
            publishRecords()
            return
        }
        saved = state
        publishRecords()
        autoReminders = state.options.autoSince != nil
        settingsRecovered = state.settingsRecovered
        ready = true
        alarms.reconcile(state.records, unavailable: state.unavailable, force: refresh, report: alarmReport)
        if !reading && records.contains(where: \.isProcessing) {
            reading = true
            Task { await drain() }
        }
    }

    private func drain() async {
        defer { reading = false }
        while let page = records.lazy.flatMap({ $0.pages }).first(where: \.pending) {
            let result = try? await PageReader.read(page, at: Self.fileURL(for: page))
            do {
                // The actor rechecks membership: deleting a record during OCR cannot revive it.
                apply(try await disk.finish(page, reading: result))
            } catch {
                errorMessage = "読み取った文字を保存できませんでした。写真は保存済みです。次にObotokを開くと、もう一度読み取ります。"
                return // retry after the next foreground activation, never spin on a full disk
            }
        }
    }
}

@MainActor
protocol ReminderCenter {
    func requestAccess() async throws -> Bool
    func authorization() async -> UNAuthorizationStatus
    func pending() async -> [UNNotificationRequest]
    func add(_ request: UNNotificationRequest) async throws
    func removePending(_ identifiers: [String])
    func removeDelivered(_ identifiers: [String])
}

@MainActor
private struct DeviceReminderCenter: ReminderCenter {
    private let center = UNUserNotificationCenter.current()

    func requestAccess() async throws -> Bool { try await center.requestAuthorization(options: [.alert, .sound]) }
    func authorization() async -> UNAuthorizationStatus { await center.notificationSettings().authorizationStatus }
    func pending() async -> [UNNotificationRequest] { await center.pendingNotificationRequests() }
    func add(_ request: UNNotificationRequest) async throws { try await center.add(request) }
    func removePending(_ identifiers: [String]) { center.removePendingNotificationRequests(withIdentifiers: identifiers) }
    func removeDelivered(_ identifiers: [String]) { center.removeDeliveredNotifications(withIdentifiers: identifiers) }
}

@MainActor
private final class LocalAlarms {
    private let center: any ReminderCenter
    private struct Destination: Equatable {
        let record: UUID
        let page: UUID?
        let message: String
    }

    private var target = [String: Date]()
    private var destinations = [String: Destination]()
    private var verified = Set<UUID>()
    private var reserved = Set<String>()
    private var revision = 0
    private var updating = false
    private var wake: Task<Void, Never>?
    private let prefix = "obotok."
    private let capacity = 60
    typealias Report = @MainActor (Set<UUID>, ReminderIssue?) -> Void

    init(center: any ReminderCenter) {
        self.center = center
    }

    func removeDelivered(for record: CaptureRecord) {
        let key = prefix + record.id.uuidString
        let ids = record.pages.flatMap { [$0.tools?.timer?.id, $0.tools?.reply?.id].compactMap { $0 } }
        center.removeDelivered([key] + ids.map { key + "." + $0.uuidString })
    }

    private func eventID(_ key: String) -> UUID? {
        key.split(separator: ".").last.flatMap { UUID(uuidString: String($0)) }
    }

    private func isReserved(_ key: String) -> Bool {
        guard key.hasPrefix(prefix) else { return false }
        return reserved.contains(prefix + key.dropFirst(prefix.count).prefix(while: { $0 != "." }))
    }

    func authorize() async throws {
        guard try await center.requestAccess() else {
            throw ArchiveError.permissions
        }
    }

    // Calendar notifications have one-second resolution. Round up once, before
    // comparing, so an upcoming fractional second can never be truncated into the past.
    func reconcile(_ records: [CaptureRecord], unavailable: Set<UUID>, force: Bool, report: @escaping Report) {
        let now = Date()
        var desired = [String: Date]()
        var routes = [String: Destination]()
        for record in records where !record.isCompleted {
            func schedule(_ time: Date?, _ message: String, page: UUID? = nil, event: UUID? = nil) {
                guard let time, time > now else { return }
                let key = prefix + record.id.uuidString + (event.map { "." + $0.uuidString } ?? "")
                desired[key] = Date(timeIntervalSince1970: time.timeIntervalSince1970.rounded(.up))
                routes[key] = Destination(record: record.id, page: page, message: message)
            }
            schedule(record.reminder, "予約した時刻です。写真を確認してください。")
            for page in record.pages where page.tools != nil {
                if let timer = page.tools?.timer {
                    schedule(timer.end, "タイマーが終了しました。", page: page.id, event: timer.id)
                }
                if let reply = page.tools?.reply, reply.answer == .waiting {
                    schedule(reply.due, "返事が届いたか確認する時間です。", page: page.id, event: reply.id)
                }
            }
        }
        let preserve = Set(unavailable.map { prefix + $0.uuidString })
        guard force || desired != target || routes != destinations || reserved != preserve else { return }
        reserved = preserve
        // Invalidate a previous time immediately, even before the async OS check.
        verified = Set(desired.keys.compactMap { key in
            guard !force, desired[key] == target[key], routes[key] == destinations[key],
                  let id = eventID(key), verified.contains(id) else { return nil }
            return id
        })
        let removed = target.keys.filter { !isReserved($0) && desired[$0] == nil && (target[$0] ?? .distantPast) > now }
        if !removed.isEmpty {
            center.removePending(removed)
            center.removeDelivered(removed)
        }
        target = desired
        destinations = routes
        refresh(report)
    }

    func refresh(_ report: @escaping Report) {
        wake?.cancel()
        revision += 1
        report(verified, nil)
        guard !updating else { return }
        updating = true
        Task { [self] in
            defer { updating = false }
            while true {
                let current = revision
                await sync(current, report: report)
                if current == revision { break }
            }
            // While the app stays open, retire elapsed alarms and admit the next
            // one in order. Foreground activation also reconciles after suspension.
            guard let next = target.values.min() else { return }
            wake = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow) + 0.25)) }
                catch { return }
                guard let self else { return }
                let now = Date()
                self.target = self.target.filter { $0.value > now }
                self.verified.formIntersection(self.target.keys.compactMap { self.eventID($0) })
                self.refresh(report)
            }
        }
    }

    private func matches(_ request: UNNotificationRequest, at expected: Date) -> Bool {
        guard let trigger = request.trigger as? UNCalendarNotificationTrigger, !trigger.repeats,
              let actual = trigger.nextTriggerDate(),
              let route = destinations[request.identifier],
              request.content.userInfo["id"] as? String == route.record.uuidString,
              request.content.userInfo["page"] as? String == route.page?.uuidString else { return false }
        return abs(actual.timeIntervalSince(expected)) < 0.01
    }

    private func sync(_ current: Int, report: Report) async {
        let pending = await center.pending()
        guard current == revision else { return }
        let now = Date()
        let ordered = target.filter { $0.value > now }.sorted {
            if $0.value == $1.value { return $0.key < $1.key }
            return $0.value < $1.value
        }
        // A locked or damaged manifest is not evidence of a deletion. Preserve
        // its pending alarm and reserve its slot until the record can be read.
        let held = pending.filter { isReserved($0.identifier) }.count
        let available = max(capacity - held, 0)
        let selected = ordered.prefix(available)
        var wanted = [String: Date]()
        for (key, date) in selected { wanted[key] = date }
        let ours = pending.filter { $0.identifier.hasPrefix(prefix) && !isReserved($0.identifier) }
        // Remove superseded overflow requests too, even when they are still in the archive.
        let unused = ours.map(\.identifier).filter { wanted[$0] == nil }
        if !unused.isEmpty { center.removePending(unused) }
        guard !wanted.isEmpty else {
            verified = []
            report([], ordered.isEmpty ? nil : .limit(0))
            return
        }
        let status = await center.authorization()
        guard current == revision else { return }
        guard status == .authorized || status == .provisional else {
            let ids = ours.map(\.identifier)
            if !ids.isEmpty { center.removePending(ids) }
            verified = []
            report([], .notAllowed)
            return
        }

        for (key, date) in selected {
            guard current == revision else { return }
            if date <= Date() || ours.contains(where: { $0.identifier == key && matches($0, at: date) }) { continue }
            // Adding the same identifier replaces the old request. Never race the
            // replacement by issuing a separate remove for the same identifier.
            let content = UNMutableNotificationContent()
            content.title = "Obotok"
            guard let route = destinations[key] else { continue }
            content.body = route.message
            content.sound = .default
            content.userInfo = ["id": route.record.uuidString]
            if let page = route.page { content.userInfo["page"] = page.uuidString }
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone.gmt
            var when = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            when.calendar = utc
            when.timeZone = utc.timeZone
            let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
            do { try await center.add(UNNotificationRequest(identifier: key, content: content, trigger: trigger)) }
            catch { continue } // Check every request independently against the actual queue below.
            if current != revision {
                if target[key] == nil && !isReserved(key) {
                    center.removePending([key])
                    if date > Date() { center.removeDelivered([key]) }
                }
                return
            }
        }

        let confirmed = await center.pending()
        guard current == revision else { return }
        var valid = Set<UUID>()
        var stale = [String]()
        for request in confirmed where request.identifier.hasPrefix(prefix) && !isReserved(request.identifier) {
            let key = request.identifier
            guard let date = wanted[key], let id = eventID(key),
                  matches(request, at: date) else {
                stale.append(key)
                continue
            }
            valid.insert(id)
        }
        if !stale.isEmpty { center.removePending(stale) }
        verified = valid
        let remaining = wanted.values.filter { $0 > Date() }.count
        if valid.count < remaining {
            report(valid, .unconfirmed)
        } else if ordered.count > available {
            report(valid, .limit(available))
        } else {
            report(valid, nil)
        }
    }
}
