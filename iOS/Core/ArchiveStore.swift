import Foundation
import Combine
import UIKit
import UserNotifications

@MainActor
final class ArchiveStore: ObservableObject {
    @Published private(set) var records: [CaptureRecord] = []
    @Published private(set) var autoReminders = false
    @Published private(set) var ready = false
    @Published var errorMessage: String?
    private var version = 0
    private var searchIndex = [UUID: String]()
    private var reading = false
    private let disk = ArchiveDisk(root: ArchiveStore.root)
    private let alarms = LocalAlarms()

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
    /// Neither Vision nor iCloud is on this path. Importers retire their source after success.
    @discardableResult
    func capture(_ data: Data, addingTo id: UUID? = nil, sourceID: UUID? = nil,
                 capturedAt: Date = .now, isRestored: Bool = false) async throws -> UUID {
        if !ready { await start() }
        guard ready else { throw ArchiveError.notReady }
        let format = try await PageReader.format(of: data)
        let (saved, state) = try await disk.insert(data, format: format, addingTo: id,
                                                   sourceID: sourceID, at: capturedAt, isRestored: isRestored)
        apply(state)
        return saved
    }

    func record(_ id: UUID) -> CaptureRecord? { records.first { $0.id == id } }
    func data(for page: CapturePage) async throws -> Data { try await disk.data(page) }
    func thumbnail(for page: CapturePage) async -> UIImage? {
        await PageReader.thumbnail(Self.fileURL(for: page))
    }

    func search(_ query: String) -> [CaptureRecord] {
        let words = ArchiveText.words(query)
        if words.isEmpty { return records }
        return records.filter { record in
            guard let entry = searchIndex[record.id] else { return false }
            return words.allSatisfy { entry.contains($0) }
        }
    }

    func setAlias(_ alias: String, for id: UUID) async { await edit(id, .alias(alias)) }
    func togglePin(_ id: UUID) async { await edit(id, .pin) }
    func toggleCompleted(_ id: UUID) async { await edit(id, .complete) }
    func delete(_ id: UUID) async { await edit(id, .delete) }
    func retry(_ id: UUID) async { await edit(id, .retry) }
    func forgetRule(for id: UUID) async { await edit(id, .forget) }

    func setReminder(_ date: Date?, for id: UUID, remember: Bool = false) async {
        if date != nil {
            do { try await alarms.authorize() }
            catch { errorMessage = error.localizedDescription; return }
        }
        await edit(id, .reminder(date, remember: remember))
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

    private func edit(_ id: UUID, _ action: ArchiveDisk.Change) async {
        do { apply(try await disk.change(id, action)) }
        catch {
            if let current = try? await disk.load() { apply(current) }
            errorMessage = error.localizedDescription
        }
    }

    // A slower caller may resume with a snapshot superseded by another write.
    private func apply(_ state: ArchiveSnapshot, refresh: Bool = false) {
        guard state.version > version || (refresh && state.version == version) else { return }
        version = state.version
        records = state.records
        searchIndex = state.index
        autoReminders = state.options.autoSince != nil
        ready = true
        alarms.reconcile(records, force: refresh) { [weak self] message in self?.errorMessage = message }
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
                errorMessage = "写真は保存済みです。読み取り結果を保存できませんでした。"
                return // retry after the next foreground activation, never spin on a full disk
            }
        }
    }
}

@MainActor
private final class LocalAlarms {
    private let center = UNUserNotificationCenter.current()
    private var target = [String: Date]()
    private var revision = 0
    private var updating = false

    func authorize() async throws {
        guard try await center.requestAuthorization(options: [.alert, .sound]) else {
            throw ArchiveError.permissions
        }
    }

    // Only opaque IDs enter the notification queue. No extracted text, document name or photo.
    func reconcile(_ records: [CaptureRecord], force: Bool, report: @escaping (String) -> Void) {
        var desired = [String: Date]()
        let now = Date()
        for record in records where !record.isCompleted {
            if let time = record.reminder, time > now { desired["obotok." + record.id.uuidString] = time }
        }
        guard force || desired != target else { return }
        let removed = target.keys.filter { desired[$0] == nil }
        if !removed.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: removed)
            center.removeDeliveredNotifications(withIdentifiers: removed)
        }
        target = desired
        revision += 1
        guard !updating else { return }
        updating = true
        Task {
            defer { updating = false }
            while true {
                let current = revision
                do { try await sync(current) }
                catch { if current == revision { report(error.localizedDescription) } }
                if current == revision { return }
            }
        }
    }

    private func sync(_ current: Int) async throws {
        let pending = await center.pendingNotificationRequests()
        guard current == revision else { return }
        let ours = pending.filter { $0.identifier.hasPrefix("obotok.") }
        let unused = ours.map(\.identifier).filter { target[$0] == nil }
        if !unused.isEmpty { center.removePendingNotificationRequests(withIdentifiers: unused) }
        guard !target.isEmpty else { return }
        let settings = await center.notificationSettings()
        guard current == revision else { return }
        guard settings.authorizationStatus != .denied else { throw ArchiveError.permissions }
        let byID = Dictionary(uniqueKeysWithValues: ours.map { ($0.identifier, $0) })
        for (identifier, date) in target.sorted(by: { $0.value < $1.value }).prefix(60) {
            guard current == revision else { return }
            if let old = byID[identifier]?.trigger as? UNCalendarNotificationTrigger,
               let next = old.nextTriggerDate(), abs(next.timeIntervalSince(date)) < 1 { continue }
            if date <= Date() { continue }
            let content = UNMutableNotificationContent()
            content.title = "Obotok"
            content.body = "撮っておいたものを確認する時間です。"
            content.sound = .default
            content.userInfo = ["id": String(identifier.dropFirst("obotok.".count))]
            var when = ArchiveText.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            when.calendar = ArchiveText.calendar
            when.timeZone = .current
            let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
            try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        }
        if target.count > 60 { throw ArchiveError.full }
    }
}
