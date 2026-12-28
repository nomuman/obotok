import CloudKit
import Combine
import Foundation

enum AlbumIssue: LocalizedError {
    case unavailable, account, permission, changed, image, exists, invitation

    var errorDescription: String? {
        switch self {
        case .unavailable: return "このiPhoneではiCloudの共有アルバムを使えません。"
        case .account: return "iPhoneの「設定」でiCloudにサインインし、ObotokにiCloudの使用を許可してください。"
        case .permission: return "このアルバムでは操作を続けられません。共有設定を確認してください。"
        case .changed: return "アルバムの状態を確認できません。一覧を更新し、共有先を確認してください。"
        case .image: return "写真を読み込めませんでした。"
        case .exists: return "アルバムに変更がありました。一覧を更新して写真や設定を確認してください。"
        case .invitation: return "この招待は使えません。作成者にもう一度招待してもらってください。"
        }
    }

    static func explain(_ error: Error) -> String {
        if let issue = error as? Self { return issue.localizedDescription }
        guard let cloud = error as? CKError else { return "アルバムを操作できませんでした。一覧を更新して、もう一度試してください。" }
        switch cloud.code {
        case .notAuthenticated: return account.localizedDescription
        case .networkUnavailable, .networkFailure: return "iCloudに接続できません。インターネット接続を確認してください。"
        case .quotaExceeded: return "共有先のiCloudに空き容量がありません。"
        case .permissionFailure, .unknownItem, .zoneNotFound, .userDeletedZone:
            return changed.localizedDescription
        case .serverRecordChanged: return exists.localizedDescription
        default: return "iCloudでの操作が完了しませんでした。しばらく待ってから、もう一度試してください。"
        }
    }
}

struct FamilyGroup: Identifiable {
    let id: CKRecordZone.ID
    let account: CKRecord.ID
    let owned: Bool
    let share: CKShare?

    var name: String {
        AlbumName.display(title: share?[CKShare.SystemFieldKey.title] as? String,
                          hasShare: share != nil, zoneName: id.zoneName)
    }

    var participants: [CKShare.Participant] {
        share?.participants.filter {
            $0.role != .owner && ($0.acceptanceStatus == .accepted || $0.acceptanceStatus == .pending)
        } ?? []
    }

    var canSend: Bool {
        guard let share, share.publicPermission == .none else { return false }
        return owned || share.currentUserParticipant?.permission == .readWrite
    }

    var status: String {
        guard share != nil else { return "自分だけが見られます" }
        if owned && participants.isEmpty { return "自分のみ・招待できます" }
        let count = participants.filter { $0.acceptanceStatus == .accepted }.count + 1
        let waiting = participants.count + 1 - count
        return "\(count)人" + (waiting > 0 ? "・招待中\(waiting)人" : "") + (canSend ? "" : "・閲覧のみ")
    }
}

struct FamilyPost: Identifiable {
    let id: CKRecord.ID
    let date: Date
    let thumbnail: Data
    let mine: Bool
}

@MainActor
final class AlbumStore: ObservableObject {
    static let shared = AlbumStore()
    private static let zonePrefix = "ObotokFamily-"
    private static let recordType = "FamilyPhoto"
    @Published private(set) var invitation: CKShare.Metadata?
    @Published var presentFamily = false
    @Published private(set) var albums = [FamilyGroup]()
    @Published private(set) var loading = false
    @Published private(set) var failure: String?
    private var revision = UUID()
    private(set) var enabled = UserDefaults.standard.bool(forKey: "hasSharedAlbums")
    @Published private(set) var sending = false
    @Published private(set) var recentID: CKRecordZone.ID?

    func destinationName(_ group: FamilyGroup) -> String {
        let same = destinations.filter { $0.name == group.name }
        return same.count < 2 ? group.name : group.name + "・" + group.id.zoneName.suffix(4)
    }

    var favorites: [FamilyGroup] {
        guard let recentID, let recent = destinations.first(where: { $0.id == recentID }) else { return destinations }
        return [recent] + destinations.filter { $0.id != recentID }
    }

    func add(_ selection: FamilySelection, to group: FamilyGroup) async throws {
        guard !sending else { throw AlbumIssue.changed }
        sending = true
        defer { sending = false }
        let image: FamilyImage
        do { image = try await FamilyImage.albumCopy(from: selection.file) }
        catch { throw AlbumIssue.image }
        try Task.checkCancellation()
        try await send(image, id: selection.id, to: group)
        recentID = group.id
    }

    var destinations: [FamilyGroup] { albums.filter(\.canSend) }

    func refresh() async {
        let request = UUID()
        revision = request
        loading = true
        failure = nil
        defer { if revision == request { loading = false } }
        do {
            let result = try await groups()
            guard revision == request else { return }
            albums = result
            enabled = !result.isEmpty
            UserDefaults.standard.set(enabled, forKey: "hasSharedAlbums")
        } catch {
            guard revision == request else { return }
            albums = []
            failure = AlbumIssue.explain(error)
        }
    }

    @Published private(set) var version = UUID()

    private lazy var service: CKContainer? = {
        #if targetEnvironment(simulator)
        return nil
        #else
        guard let team = Bundle.main.object(forInfoDictionaryKey: "ObotokSigningTeam") as? String,
              !team.isEmpty, !team.hasPrefix("$"), let bundle = Bundle.main.bundleIdentifier else { return nil }
        return CKContainer(identifier: "iCloud." + bundle)
        #endif
    }()

    func container() throws -> CKContainer {
        guard let service else { throw AlbumIssue.unavailable }
        return service
    }

    func receive(_ metadata: CKShare.Metadata) {
        invitation = metadata.participantStatus == .accepted ? nil : metadata
        version = UUID()
        presentFamily = true
    }

    func decline() { invitation = nil }

    func join(_ metadata: CKShare.Metadata) async throws {
        let cloud = try container()
        guard metadata === invitation,
              metadata.containerIdentifier == cloud.containerIdentifier,
              metadata.share.recordID.zoneID.zoneName.hasPrefix(Self.zonePrefix),
              metadata.share.recordID.recordName == CKRecordNameZoneWideShare,
              metadata.participantStatus == .pending,
              metadata.share.publicPermission == .none else { throw AlbumIssue.invitation }
        _ = try await cloud.accept(metadata)
        if metadata === invitation { invitation = nil }
    }

    func resetAccount() {
        revision = UUID()
        albums = []
        loading = false
        failure = nil
        recentID = nil
        invitation = nil
        version = UUID()
    }

    private func database(_ group: FamilyGroup) async throws -> CKDatabase {
        let cloud = try container()
        guard try await cloud.userRecordID() == group.account else { throw AlbumIssue.changed }
        return group.owned ? cloud.privateCloudDatabase : cloud.sharedCloudDatabase
    }

    private func getShare(in zone: CKRecordZone, database: CKDatabase) async throws -> CKShare? {
        guard let reference = zone.share else { return nil }
        guard let share = try await database.record(for: reference.recordID) as? CKShare,
              share.publicPermission == .none else { throw AlbumIssue.permission }
        return share
    }

    private func groups() async throws -> [FamilyGroup] {
        let cloud = try container()
        guard try await cloud.accountStatus() == .available else { throw AlbumIssue.account }
        let account = try await cloud.userRecordID()
        var result: [FamilyGroup] = []
        for owned in [true, false] {
            let db = owned ? cloud.privateCloudDatabase : cloud.sharedCloudDatabase
            let zones = try await db.allRecordZones()
            for zone in zones where zone.zoneID.zoneName.hasPrefix(Self.zonePrefix) {
                let share = try await getShare(in: zone, database: db)
                if !owned && share == nil { continue }
                result.append(FamilyGroup(id: zone.zoneID, account: account, owned: owned, share: share))
            }
        }
        return result.sorted { ($0.share?.creationDate ?? .distantPast) > ($1.share?.creationDate ?? .distantPast) }
    }

    func createGroup() async throws -> FamilyGroup {
        let name = AlbumName.suggest(existing: albums.map(\.name))
        let cloud = try container()
        let account = try await cloud.userRecordID()
        let db = cloud.privateCloudDatabase
        let zone = try await db.save(CKRecordZone(zoneName: Self.zonePrefix + UUID().uuidString))
        let share = CKShare(recordZoneID: zone.zoneID)
        share.publicPermission = .none
        share[CKShare.SystemFieldKey.title] = name as NSString
        guard let saved = try await db.save(share) as? CKShare else { throw AlbumIssue.permission }
        return FamilyGroup(id: zone.zoneID, account: account, owned: true, share: saved)
    }

    func rename(_ group: FamilyGroup, to name: String) async throws {
        guard AlbumName.valid(name), group.owned, let tag = group.share?.recordChangeTag else { throw AlbumIssue.permission }
        let db = try await database(group)
        let zone = try await db.recordZone(for: group.id)
        guard let share = try await getShare(in: zone, database: db), share.recordChangeTag == tag
        else { throw AlbumIssue.changed }
        share[CKShare.SystemFieldKey.title] = name as NSString
        _ = try await db.save(share)
    }

    private func send(_ image: FamilyImage, id: UUID, to group: FamilyGroup) async throws {
        guard group.canSend, let expected = group.share?.recordChangeTag else { throw AlbumIssue.permission }
        let db = try await database(group)
        let zone = try await db.recordZone(for: group.id)
        guard let share = try await getShare(in: zone, database: db),
              share.recordChangeTag == expected else { throw AlbumIssue.changed }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try image.data.write(to: url, options: [.atomic, .completeFileProtection])
        let recordID = CKRecord.ID(recordName: id.uuidString, zoneID: group.id)
        let record = CKRecord(recordType: Self.recordType, recordID: recordID)
        record["photo"] = CKAsset(fileURL: url)
        record["thumbnail"] = image.thumbnail as NSData
        try Task.checkCancellation()
        _ = try await db.save(record)
    }

    func posts(in group: FamilyGroup) async throws -> [FamilyPost] {
        let db = try await database(group)
        var token: CKServerChangeToken?
        var byID: [CKRecord.ID: FamilyPost] = [:]
        repeat {
            try Task.checkCancellation()
            let page = try await db.recordZoneChanges(
                inZoneWith: group.id, since: token, desiredKeys: ["thumbnail"], resultsLimit: 60
            )
            for (id, result) in page.modificationResultsByID {
                let record = try result.get().record
                guard record.recordType == Self.recordType,
                      let data = record["thumbnail"] as? Data else { continue }
                let creator = record.creatorUserRecordID
                byID[id] = FamilyPost(
                    id: id, date: record.creationDate ?? .distantPast, thumbnail: data,
                    mine: creator == group.account || creator?.recordName == CKCurrentUserDefaultName
                )
            }
            for deletion in page.deletions { byID[deletion.recordID] = nil }
            token = page.moreComing ? page.changeToken : nil
        } while token != nil
        return byID.values.sorted { $0.date > $1.date }
    }

    func read(_ post: FamilyPost, in group: FamilyGroup) async throws -> Data {
        guard post.id.zoneID == group.id else { throw AlbumIssue.permission }
        let db = try await database(group)
        let record = try await db.record(for: post.id)
        guard record.recordType == Self.recordType,
              let url = (record["photo"] as? CKAsset)?.fileURL else { throw AlbumIssue.image }
        defer { withExtendedLifetime(record) {} }
        return try await Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }.value
    }

    func withdraw(_ post: FamilyPost, in group: FamilyGroup) async throws {
        guard post.id.zoneID == group.id, group.owned || (post.mine && group.canSend)
        else { throw AlbumIssue.permission }
        let db = try await database(group)
        _ = try await db.deleteRecord(withID: post.id)
    }

    func eraseRetiredGroup(_ group: FamilyGroup) async throws {
        guard group.owned, group.share == nil else { throw AlbumIssue.permission }
        let db = try await database(group)
        let current = try await db.recordZone(for: group.id)
        guard current.share == nil else { throw AlbumIssue.changed }
        _ = try await db.deleteRecordZone(withID: group.id)
    }
}
