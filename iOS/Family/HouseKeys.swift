import CryptoKit
import Foundation
import Security

enum HouseError: LocalizedError, Equatable {
    case code, key, locked, invalid, access, expired, full, capacity, busy, changed, network
    case checkout, paid, purchase, transfer, missing, rotation, device, cancelled
    case recovery, confirmation, unavailable, image, save

    var errorDescription: String? {
        switch self {
        case .code: return "招待コードを読み取れません。先頭の「OF1」から最後までコピーして貼り付けてください。"
        case .key: return "家族の写真を開くための鍵を確認できません。「家族プラン」でメンバーを確認してください。"
        case .unavailable: return "このバージョンでは家族プランを利用できません。アプリの更新を確認してください。"
        case .image: return "写真を読み込めませんでした。Obotokで写真を開けるか確認してください。"
        case .save: return "このiPhoneに写真を保存できませんでした。空き容量を確認して、もう一度保存してください。"
        case .locked: return "キーチェーンを使えません。iPhoneのロックを解除してから、もう一度操作してください。"
        case .invalid: return "この招待は使えません。新しい招待コードを受け取ってください。"
        case .access: return "家族の情報を開けません。メンバーに入っているか、作成者に確認してください。"
        case .expired: return "この操作には有効な契約が必要です。「家族プラン」で契約状況を確認してください。"
        case .full: return "保存上限は合計2GB、最大5万枚です。「家族の写真」で枚数と使用量を確認してください。"
        case .capacity: return "サービスの受付上限に達しました。時間をおいてもう一度お試しください。"
        case .busy: return "操作が集中しています。1分ほど待ってから、もう一度操作してください。"
        case .changed: return "家族の情報が変わりました。再読み込みしてから、もう一度操作してください。"
        case .network: return "操作が完了したか分かりません。インターネット接続を確認して、再読み込みしてください。"
        case .checkout: return "家族の誰かが購入手続き中です。15分ほど待ってからお試しください。"
        case .paid: return "この家族は契約済みです。追加の購入は必要ありません。"
        case .purchase: return "購入を確認できません。買い直さずに「購入を復元」を押してください。"
        case .transfer: return "別の家族で使っている契約です。移すには「購入を復元」を選んでください。"
        case .missing: return "共有が終了したか、写真が削除されました。"
        case .rotation: return "メンバーがグループから抜けました。作成者が「家族プラン」を開くと、写真の追加を再開できます。"
        case .device: return "App Storeの情報を取得できません。Apple Accountとインターネット接続を確認してください。"
        case .cancelled: return "操作を中断しました。"
        case .recovery: return "この復帰コードは使えません。副管理者に新しいコードを発行してもらってください。"
        case .confirmation: return "確認番号が一致しません。新しい復帰コードを発行して、作成者本人とやり直してください。"
        }
    }

    static func explain(_ error: Error) -> String {
        (error as? HouseError ?? .network).localizedDescription
    }
}

struct HouseMember: Codable, Identifiable, Sendable {
    let id: String
    let publicKey: Data
    let tag: Data
    var label: String { String(id.prefix(8)).uppercased() }
}

struct HouseState: Decodable, Sendable {
    let owner: String
    let epoch: Int
    let revision: Int
    let rotate: Bool
    let members: [HouseMember]
    let box: Data
    let until: Int64
    let expires: Int64
    let payer: String?
    let invited: Bool
    var deputy: String?
    var recovery: HouseRecoveryStatus?

    var end: Date { Date(timeIntervalSince1970: Double(until) / 1000) }
    var removal: Date { Date(timeIntervalSince1970: Double(expires) / 1000) }
    var active: Bool { end > Date() }
    var exportAvailable: Bool { until > 0 && removal > Date() }
    var canInvite: Bool {
        !rotate && (active || until == 0) && members.count < 6 && epoch + members.count <= 1024 && removal > Date()
    }

    func canRecover(_ member: String?) -> Bool {
        member != nil && deputy == member && owner != member && epoch + members.count <= 1024 && removal > Date()
    }
}

struct HouseKeys: Codable, Sendable {
    let group: String
    let realm: String
    let member: String
    let auth: Data
    let secret: Data
    let anchor: Data
    var epoch = 1

    static func random() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }

    init(group: String = UUID().uuidString.lowercased(), realm: String, anchor: Data = HouseKeys.random(),
         member: String = UUID().uuidString.lowercased(), auth: Data = HouseKeys.random(),
         secret: Data = Curve25519.KeyAgreement.PrivateKey().rawRepresentation) {
        self.group = group
        self.realm = realm
        self.member = member
        self.auth = auth
        self.secret = secret
        self.anchor = anchor
    }

    private var scope: String { "Obotok/v1/\(realm)/\(group)/" }

    private func key(_ purpose: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: anchor),
                               info: Data((scope + purpose).utf8), outputByteCount: 32)
    }

    private func identity(_ id: String, _ publicKey: Data) -> Data {
        Data((scope + "member/" + id + "/").utf8) + publicKey
    }

    func myself() throws -> HouseMember {
        let privateKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: secret)
        let pub = privateKey.publicKey.rawRepresentation
        let tag = HMAC<SHA256>.authenticationCode(for: identity(member, pub), using: key("identity"))
        return HouseMember(id: member, publicKey: pub, tag: Data(tag))
    }

    func photoID(_ page: UUID) -> String {
        let input = Data((member + "/" + page.uuidString.lowercased()).utf8)
        var id = Array(HMAC<SHA256>.authenticationCode(for: input, using: key("photo-id")).prefix(16))
        id[6] = (id[6] & 15) | 64
        id[8] = (id[8] & 63) | 128
        return UUID(uuid: (id[0], id[1], id[2], id[3], id[4], id[5], id[6], id[7],
                           id[8], id[9], id[10], id[11], id[12], id[13], id[14], id[15])).uuidString.lowercased()
    }

    func check(_ person: HouseMember) throws {
        guard person.publicKey.count == 32, person.tag.count == 32,
              HMAC<SHA256>.isValidAuthenticationCode(person.tag, authenticating: identity(person.id, person.publicKey),
                                                      using: key("identity")) else { throw HouseError.key }
    }

    func wrap(_ keys: Data, for person: HouseMember) throws -> Data {
        try check(person)
        guard keys.count > 0, keys.count % 32 == 0 else { throw HouseError.key }
        let info = Data((scope + "keys/\(person.id)/\(keys.count / 32)").utf8)
        var sender = try HPKE.Sender(
            recipientKey: Curve25519.KeyAgreement.PublicKey(rawRepresentation: person.publicKey),
            ciphersuite: .Curve25519_SHA256_ChachaPoly, info: info,
            presharedKey: key("wrap"), presharedKeyIdentifier: Data(group.utf8)
        )
        return try sender.encapsulatedKey + sender.seal(keys)
    }

    func unwrap(_ state: HouseState) throws -> Data {
        guard (1...1024).contains(epoch), state.epoch >= epoch, state.epoch <= 1024, state.box.count == 48 + state.epoch * 32,
              (1...6).contains(state.members.count), Set(state.members.map(\.id)).count == state.members.count,
              state.members.contains(where: { $0.id == state.owner }),
              state.deputy != state.owner, state.deputy == nil || state.members.contains(where: { $0.id == state.deputy }),
              let me = state.members.first(where: { $0.id == member }),
              me.publicKey == (try myself()).publicKey else { throw HouseError.key }
        try check(me)
        let info = Data((scope + "keys/\(member)/\(state.epoch)").utf8)
        var receiver = try HPKE.Recipient(
            privateKey: Curve25519.KeyAgreement.PrivateKey(rawRepresentation: secret),
            ciphersuite: .Curve25519_SHA256_ChachaPoly, info: info,
            encapsulatedKey: Data(state.box.prefix(32)),
            presharedKey: key("wrap"), presharedKeyIdentifier: Data(group.utf8)
        )
        guard let keys = try? receiver.open(Data(state.box.dropFirst(32))), keys.count == state.epoch * 32 else {
            throw HouseError.key
        }
        return keys
    }

    private func dataKey(_ keys: Data, _ epoch: Int) throws -> SymmetricKey {
        guard epoch >= 1, epoch <= keys.count / 32 else { throw HouseError.key }
        return SymmetricKey(data: keys.dropFirst((epoch - 1) * 32).prefix(32))
    }

    private func context(_ id: String, _ by: String, _ epoch: Int, _ small: Bool) -> Data {
        Data((scope + "image/\(epoch)/\(by)/\(id)/" + (small ? "thumb" : "full")).utf8)
    }

    func seal(_ data: Data, id: String, small: Bool, keys: Data) throws -> Data {
        let epoch = keys.count / 32
        guard let box = try AES.GCM.seal(data, using: dataKey(keys, epoch),
                                         authenticating: context(id, member, epoch, small)).combined else {
            throw HouseError.key
        }
        return box
    }

    func open(_ box: Data, id: String, by: String, epoch: Int, small: Bool, keys: Data) throws -> Data {
        guard let data = try? AES.GCM.open(AES.GCM.SealedBox(combined: box), using: dataKey(keys, epoch),
                                           authenticating: context(id, by, epoch, small)) else { throw HouseError.key }
        return data
    }
}

struct HouseInvite: Sendable {
    let group: String
    let realm: String
    private let secret: Data
    let recovery: Bool

    init(_ keys: HouseKeys, recovery: Bool = false) {
        self.group = keys.group
        self.realm = keys.realm
        self.secret = HouseKeys.random()
        self.recovery = recovery
    }

    init(code: String, realm: String, recovery: Bool = false) throws {
        let parts = code.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ".")
        guard parts.count == 3, parts[0] == (recovery ? "OR1" : "OF1"), let id = UUID(uuidString: parts[1]),
              id.uuid.6 >> 4 == 4, id.uuid.8 >> 6 == 2, parts[2].utf8.count == 44,
              let value = Data(base64Encoded: parts[2]), value.count == 32, value.base64EncodedString() == parts[2]
        else { throw recovery ? HouseError.recovery : HouseError.code }
        self.group = id.uuidString.lowercased()
        self.realm = realm
        self.secret = value
        self.recovery = recovery
    }

    var code: String { (recovery ? "OR1." : "OF1.") + group + "." + secret.base64EncodedString() }
    private var scope: String { "Obotok/v1/\(realm)/\(group)/" + (recovery ? "recovery/" : "invite/") }

    private func key(_ purpose: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret),
                               info: Data((scope + purpose).utf8), outputByteCount: 32)
    }

    var proof: String { key("proof").withUnsafeBytes { Data($0).base64EncodedString() } }
    var hash: String { SHA256.hash(data: Data(proof.utf8)).map { String(format: "%02x", $0) }.joined() }

    func seal(anchor: Data, keys: Data) throws -> Data {
        guard !recovery else { throw HouseError.invalid }
        let aad = Data((scope + String(keys.count / 32)).utf8)
        guard let sealed = try AES.GCM.seal(anchor + keys, using: key("box"), authenticating: aad).combined else {
            throw HouseError.key
        }
        return sealed
    }

    func open(_ box: Data, epoch: Int) throws -> (HouseKeys, Data) {
        let aad = Data((scope + String(epoch)).utf8)
        guard !recovery, (1...1024).contains(epoch), box.count == 60 + epoch * 32,
              let value = try? AES.GCM.open(AES.GCM.SealedBox(combined: box), using: key("box"),
                                            authenticating: aad) else { throw HouseError.invalid }
        var keys = HouseKeys(group: group, realm: realm, anchor: Data(value.prefix(32)))
        keys.epoch = epoch
        return (keys, Data(value.dropFirst(32)))
    }
}

struct HouseCandidate: Codable, Sendable, Equatable {
    let publicKey: Data
    let authHash: String
}

struct HouseRecoveryStatus: Decodable, Sendable {
    let hash: String
    let end: Int64
    let candidate: HouseCandidate?
    let approved: Bool

    var deadline: Date { Date(timeIntervalSince1970: Double(end) / 1000) }
}

struct HouseRecoveryGrant: Decodable, Sendable {
    let owner: String
    let epoch: Int
    let revision: Int
    let members: [HouseMember]
    let box: Data
}

struct HouseRecoveryRequest: Sendable {
    let invite: HouseInvite
    let auth: Data
    private let secret: Data
    let candidate: HouseCandidate

    init(_ invite: HouseInvite) throws {
        guard invite.recovery else { throw HouseError.recovery }
        self.invite = invite
        let pair = Curve25519.KeyAgreement.PrivateKey()
        secret = pair.rawRepresentation
        auth = HouseKeys.random()
        let digest = SHA256.hash(data: Data(auth.base64EncodedString().utf8))
        candidate = HouseCandidate(publicKey: pair.publicKey.rawRepresentation,
                                   authHash: digest.map { String(format: "%02x", $0) }.joined())
    }

    var number: String { invite.number(for: candidate) }

    func restore(_ grant: HouseRecoveryGrant) throws -> (HouseKeys, [String: String]) {
        guard (2...6).contains(grant.members.count), (1...1023).contains(grant.epoch),
              grant.epoch + grant.members.count <= 1024,
              Set(grant.members.map(\.id)).count == grant.members.count,
              grant.members.contains(where: { $0.id == grant.owner }),
              grant.members.allSatisfy({ $0.publicKey != candidate.publicKey }),
              grant.box.count == 80 + grant.epoch * 32 else { throw HouseError.key }
        let data = try invite.openRecovery(grant, candidate: candidate, secret: secret)
        var keys = HouseKeys(group: invite.group, realm: invite.realm, anchor: Data(data.prefix(32)),
                             member: grant.owner, auth: auth, secret: secret)
        keys.epoch = grant.epoch + 1
        let ring = Data(data.dropFirst(32)) + HouseKeys.random()
        var boxes = [String: String]()
        for member in grant.members {
            try keys.check(member)
            let recipient = member.id == grant.owner ? try keys.myself() : member
            boxes[member.id] = try keys.wrap(ring, for: recipient).base64EncodedString()
        }
        return (keys, boxes)
    }
}

extension HouseInvite {
    fileprivate func number(for candidate: HouseCandidate) -> String {
        let message = candidate.publicKey + Data(candidate.authHash.utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: key("confirmation"))
        let value = mac.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return String(format: "%08d", Int(value % 100_000_000))
    }

    private func recoveryInfo(_ candidate: HouseCandidate, _ owner: String, _ epoch: Int, _ members: [HouseMember]) -> Data {
        var info = Data((scope + "restore/\(owner)/\(epoch)/" + candidate.authHash).utf8) + candidate.publicKey
        for member in members.sorted(by: { $0.id < $1.id }) {
            info += Data(member.id.utf8) + member.publicKey + member.tag
        }
        return info
    }

    func approve(_ person: HouseCandidate, number: String, deputy: HouseKeys,
                 state: HouseState, ring: Data) throws -> Data {
        guard recovery, deputy.realm == realm, deputy.group == group, state.canRecover(deputy.member),
              let pending = state.recovery, pending.hash == hash, pending.candidate == person, !pending.approved,
              pending.deadline > Date(), person.publicKey.count == 32, person.authHash.utf8.count == 64,
              state.epoch == deputy.epoch, ring.count == state.epoch * 32,
              state.members.allSatisfy({ $0.publicKey != person.publicKey }) else { throw HouseError.changed }
        guard number == self.number(for: person) else { throw HouseError.confirmation }
        try state.members.forEach(deputy.check)
        var sender = try HPKE.Sender(
            recipientKey: Curve25519.KeyAgreement.PublicKey(rawRepresentation: person.publicKey),
            ciphersuite: .Curve25519_SHA256_ChachaPoly,
            info: recoveryInfo(person, state.owner, state.epoch, state.members),
            presharedKey: key("grant"), presharedKeyIdentifier: Data(hash.utf8)
        )
        return try sender.encapsulatedKey + sender.seal(deputy.anchor + ring)
    }

    fileprivate func openRecovery(_ grant: HouseRecoveryGrant, candidate: HouseCandidate, secret: Data) throws -> Data {
        var receiver = try HPKE.Recipient(
            privateKey: Curve25519.KeyAgreement.PrivateKey(rawRepresentation: secret),
            ciphersuite: .Curve25519_SHA256_ChachaPoly,
            info: recoveryInfo(candidate, grant.owner, grant.epoch, grant.members),
            encapsulatedKey: Data(grant.box.prefix(32)),
            presharedKey: key("grant"), presharedKeyIdentifier: Data(hash.utf8)
        )
        guard let data = try? receiver.open(Data(grant.box.dropFirst(32))), data.count == 32 + grant.epoch * 32
        else { throw HouseError.key }
        return data
    }
}

enum HouseKeychain {
    private static func query(_ realm: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "jp.nomuman.obotok.family.v1",
         kSecAttrAccount as String: realm,
         kSecAttrSynchronizable as String: true]
    }

    static func load(_ realm: String) throws -> HouseKeys? {
        var request = query(realm)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let result = SecItemCopyMatching(request as CFDictionary, &item)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = item as? Data,
              let keys = try? JSONDecoder().decode(HouseKeys.self, from: data), keys.realm == realm,
              (1...1024).contains(keys.epoch), keys.auth.count == 32, keys.anchor.count == 32,
              keys.secret.count == 32 else { throw HouseError.locked }
        return keys
    }

    static func save(_ keys: HouseKeys, updating: Bool = false) throws {
        let match = query(keys.realm)
        let values: [String: Any] = [kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked,
                                     kSecValueData as String: try JSONEncoder().encode(keys)]
        let status: OSStatus
        if updating {
            guard let stored = try load(keys.realm), stored.member == keys.member, stored.auth == keys.auth,
                  stored.epoch <= keys.epoch else { throw HouseError.changed }
            status = SecItemUpdate(match as CFDictionary, values as CFDictionary)
        } else {
            status = SecItemAdd(match.merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw HouseError.locked }
    }

    static func remove(_ keys: HouseKeys) throws {
        guard let stored = try load(keys.realm) else { return }
        guard stored.member == keys.member, stored.auth == keys.auth else { throw HouseError.changed }
        let status = SecItemDelete(query(keys.realm) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw HouseError.locked }
    }
}
