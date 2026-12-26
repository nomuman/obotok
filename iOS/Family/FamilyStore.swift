import CloudKit
import Combine
import Foundation

enum FamilyIssue: LocalizedError {
    case unavailable, account, permission, changed, image, exists, invitation

    var errorDescription: String? {
        switch self {
        case .unavailable: return "この環境ではiCloud共有を利用できません。"
        case .account: return "設定でiCloudにサインインし、Obotokの利用を許可してください。"
        case .permission: return "この家族には追加できません。共有の設定を確認してください。"
        case .changed: return "共有の設定が変わりました。更新して送り先を確かめてください。"
        case .image: return "写真を読み込めませんでした。"
        case .exists: return "この写真はすでに共有されています。"
        case .invitation: return "この招待は使えません。新しい招待を受け取ってください。"
        }
    }

    static func explain(_ error: Error) -> String {
        if let issue = error as? Self { return issue.localizedDescription }
        guard let cloud = error as? CKError else { return "処理できませんでした。もう一度試してください。" }
        switch cloud.code {
        case .notAuthenticated: return account.localizedDescription
        case .networkUnavailable, .networkFailure: return "通信できません。接続を確認してください。"
        case .quotaExceeded: return "共有先のiCloudに空き容量がありません。"
        case .permissionFailure, .unknownItem, .zoneNotFound, .userDeletedZone:
            return changed.localizedDescription
        case .serverRecordChanged: return exists.localizedDescription
        default: return "iCloudに接続できませんでした。時間をおいて試してください。"
        }
    }
}

struct FamilyGroup: Identifiable {
    let id: CKRecordZone.ID
    let account: CKRecord.ID
    let owned: Bool
    let share: CKShare?

    var name: String {
        let suffix = String(id.zoneName.suffix(4))
        let owner = share?.owner.userIdentity.nameComponents?.givenName
        if owned { return share == nil ? "共有終了・\(suffix)" : "自分の家族・\(suffix)" }
        return (owner.map { "\($0)さんの家族" } ?? "招待された家族") + "・" + suffix
    }

    var participants: [CKShare.Participant] {
        share?.participants.filter {
            $0.role != .owner && ($0.acceptanceStatus == .accepted || $0.acceptanceStatus == .pending)
        } ?? []
    }

    var canSend: Bool {
        guard let share, share.publicPermission == .none else { return false }
        return owned ? !participants.isEmpty : share.currentUserParticipant?.permission == .readWrite
    }

    var status: String {
        guard share != nil else { return "自分だけが見られます" }
        if owned && participants.isEmpty { return "招待する" }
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
final class FamilyStore: ObservableObject {
    static let shared = FamilyStore()
    private static let zonePrefix = "ObotokFamily-"
    private static let recordType = "FamilyPhoto"
    @Published private(set) var invitation: CKShare.Metadata?
    @Published var presentFamily = false
    @Published private(set) var version = UUID()

    // The app can always take pictures, even on a device without iCloud.
    // Instantiate the container only after an explicit visit or invitation.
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
        guard let service else { throw FamilyIssue.unavailable }
        return service
    }

    func receive(_ metadata: CKShare.Metadata) {
        // Do not reveal the user's identity to the inviter just by opening a URL.
        // Only an explicit tap inside the app can accept a pending invitation.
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
              metadata.share.publicPermission == .none else { throw FamilyIssue.invitation }
        _ = try await cloud.accept(metadata)
        if metadata === invitation { invitation = nil }
    }

    func resetAccount() {
        invitation = nil
        version = UUID()
    }

    private func database(_ group: FamilyGroup) async throws -> CKDatabase {
        let cloud = try container()
        guard try await cloud.userRecordID() == group.account else { throw FamilyIssue.changed }
        return group.owned ? cloud.privateCloudDatabase : cloud.sharedCloudDatabase
    }

    private func getShare(in zone: CKRecordZone, database: CKDatabase) async throws -> CKShare? {
        guard let reference = zone.share else { return nil }
        guard let share = try await database.record(for: reference.recordID) as? CKShare,
              share.publicPermission == .none else { throw FamilyIssue.permission }
        return share
    }

    func groups() async throws -> [FamilyGroup] {
        let cloud = try container()
        guard try await cloud.accountStatus() == .available else { throw FamilyIssue.account }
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
        return result.sorted { $0.name < $1.name }
    }

    /// A new random zone is used for each household. Re-inviting after stopping a
    /// share must never expose a previous household's photos.
    func createGroup() async throws -> FamilyGroup {
        let cloud = try container()
        let account = try await cloud.userRecordID()
        let db = cloud.privateCloudDatabase
        let zone = try await db.save(CKRecordZone(zoneName: Self.zonePrefix + UUID().uuidString))
        let share = CKShare(recordZoneID: zone.zoneID)
        share.publicPermission = .none
        share[CKShare.SystemFieldKey.title] = ("Obotok・家族 " + String(zone.zoneID.zoneName.suffix(4))) as NSString
        guard let saved = try await db.save(share) as? CKShare else { throw FamilyIssue.permission }
        return FamilyGroup(id: zone.zoneID, account: account, owned: true, share: saved)
    }

    func send(_ image: FamilyImage, id: UUID, to group: FamilyGroup) async throws {
        guard group.canSend, let expected = group.share?.recordChangeTag else { throw FamilyIssue.permission }
        let db = try await database(group)
        let zone = try await db.recordZone(for: group.id)
        guard let share = try await getShare(in: zone, database: db),
              share.recordChangeTag == expected else { throw FamilyIssue.changed }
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

    // Read only previews while browsing. No query index, mirror database or
    // persistent copies on the receiver. Reload from nil to reflect withdrawals.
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
        guard post.id.zoneID == group.id else { throw FamilyIssue.permission }
        let db = try await database(group)
        let record = try await db.record(for: post.id)
        guard record.recordType == Self.recordType,
              let url = (record["photo"] as? CKAsset)?.fileURL else { throw FamilyIssue.image }
        defer { withExtendedLifetime(record) {} }
        return try await Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }.value
    }

    func withdraw(_ post: FamilyPost, in group: FamilyGroup) async throws {
        guard post.id.zoneID == group.id, group.owned || (post.mine && group.canSend)
        else { throw FamilyIssue.permission }
        let db = try await database(group)
        _ = try await db.deleteRecord(withID: post.id)
    }

    func eraseRetiredGroup(_ group: FamilyGroup) async throws {
        guard group.owned, group.share == nil else { throw FamilyIssue.permission }
        let db = try await database(group)
        let current = try await db.recordZone(for: group.id)
        guard current.share == nil else { throw FamilyIssue.changed }
        _ = try await db.deleteRecordZone(withID: group.id)
    }
}
