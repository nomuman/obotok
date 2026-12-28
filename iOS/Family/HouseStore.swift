import Combine
import Foundation
import StoreKit

@MainActor
final class HouseStore: ObservableObject {
    static let shared = HouseStore()
    static let monthly = "jp.nomuman.obotok.family.monthly"
    static let yearly = "jp.nomuman.obotok.family.yearly"
    static let products = [monthly, yearly]

    @Published private(set) var state: HouseState?
    @Published private(set) var member: String?
    @Published private(set) var busy = false
    @Published private(set) var loadingProducts = false
    @Published private(set) var offers = [Product]()
    @Published private(set) var inaccessible = false
    @Published private(set) var invite: String?
    @Published private(set) var recoveryInvite: HouseInvite?
    @Published private(set) var sending = false
    @Published private(set) var untrusted = Set<String>()
    @Published var message: String?
    @Published var transfer = false

    private var client: HouseClient?
    private var ring: Data?
    private var realm: String?
    private var lastChecked = Date.distantPast
    private var purchaseToMove: VerificationResult<StoreKit.Transaction>?
    private var pendingUpdates = [VerificationResult<StoreKit.Transaction>]()
    private var processing = false
    private var expiryTask: Task<Void, Never>?

    var owner: Bool { member != nil && state?.owner == member }
    private var current: Bool { lastChecked > Date().addingTimeInterval(-86_400) }
    var paid: Bool { state?.active == true && current }
    var canExport: Bool { state?.exportAvailable == true && current }
    var canPost: Bool { paid && state?.rotate == false && ring != nil && untrusted.isEmpty }

    private func resolveRealm() async throws -> String {
        if let realm { return realm }
        #if OBOTOK_PURCHASE_TESTS
        let value = "Sandbox"
        #else
        guard case .verified(let app) = try await AppTransaction.shared else { throw HouseError.device }
        let value = app.environment == .production ? "Production" : "Sandbox"
        #endif
        realm = value
        return value
    }

    func loadProducts() async {
        guard !loadingProducts, offers.count != Self.products.count else { return }
        loadingProducts = true
        defer { loadingProducts = false }
        do {
            let found = try await Product.products(for: Self.products)
            offers = Self.products.compactMap { id in found.first { $0.id == id && $0.type == .autoRenewable } }
        } catch { offers = [] }
    }

    func observe() async {
        let updates = StoreKit.Transaction.updates
        await refresh()
        for await update in updates {
            guard !Task.isCancelled else { return }
            guard Self.products.contains(update.unsafePayloadValue.productID) else { continue }
            guard case .verified = update else { message = HouseError.purchase.localizedDescription; continue }
            pendingUpdates.append(update)
            drainUpdates()
        }
    }

    private func drainUpdates() {
        guard !processing, !busy, !sending, !pendingUpdates.isEmpty else { return }
        processing = true
        Task {
            defer { processing = false }
            while !busy && !sending && !pendingUpdates.isEmpty {
                let update = pendingUpdates.removeFirst()
                guard let client else { continue }
                await run {
                    try await self.apply(update, with: client)
                    try await self.reload(client)
                }
            }
        }
    }

    private func clear() {
        expiryTask?.cancel()
        state = nil
        member = nil
        ring = nil
        client = nil
        invite = nil
        recoveryInvite = nil
        inaccessible = false
        untrusted = []
        transfer = false
        purchaseToMove = nil
        lastChecked = .distantPast
    }

    func run(_ work: @escaping @MainActor () async throws -> Void) async {
        guard !busy, !sending else { return }
        busy = true
        message = nil
        defer {
            busy = false
            drainUpdates()
        }
        do { try await work() }
        catch is CancellationError {}
        catch StoreKitError.userCancelled {}
        catch { message = HouseError.explain(error) }
    }

    func refresh() async {
        guard !busy, !sending else { return }
        await run {
            guard try HouseKeychain.load("Production") != nil || HouseKeychain.load("Sandbox") != nil else {
                self.clear()
                return
            }
            let realm = try await self.resolveRealm()
            guard let keys = try HouseKeychain.load(realm) else { self.clear(); return }
            if self.client?.keys.auth != keys.auth || self.member != keys.member { self.clear() }
            let client = HouseClient(keys: keys)
            self.client = client
            self.member = keys.member
            try await self.reload(client)
            if !self.paid || self.state?.payer == keys.member {
                try await self.checkPurchases(userInitiated: false)
            }
        }
    }

    private func reload(_ client: HouseClient) async throws {
        do {
            let state: HouseState = try await client.send("status")
            try await receive(state, from: client)
        } catch let error as HouseError where error == .missing || error == .access {
            self.state = nil
            self.ring = nil
            self.invite = nil
            self.recoveryInvite = nil
            self.inaccessible = true
            throw error
        }
    }

    private func receive(_ value: HouseState, from current: HouseClient) async throws {
        var verified = false
        defer {
            if !verified {
                state = nil
                invite = nil
                recoveryInvite = nil
            }
        }
        var status = value
        var content = try current.keys.unwrap(status)
        if let previous = ring, !content.starts(with: previous) { throw HouseError.key }
        let invalid = Set(status.members.compactMap { person -> String? in
            do { try current.keys.check(person); return nil }
            catch { return person.id }
        })
        if status.rotate && status.owner == current.keys.member && invalid.isEmpty {
            status = try await current.rotate(status, removing: nil)
            let rotated = try current.keys.unwrap(status)
            guard rotated.count == content.count + 32, rotated.starts(with: content) else { throw HouseError.key }
            content = rotated
            try status.members.forEach(current.keys.check)
        }
        var keys = current.keys
        if status.epoch != keys.epoch {
            keys.epoch = status.epoch
            try HouseKeychain.save(keys, updating: true)
        }
        client = HouseClient(keys: keys)
        member = keys.member
        ring = content
        untrusted = invalid
        verified = true
        state = status
        lastChecked = Date()
        inaccessible = false
        if !status.invited { invite = nil }
        if status.deputy != keys.member || status.recovery?.hash != recoveryInvite?.hash ||
            status.recovery?.approved == true { recoveryInvite = nil }
        expiryTask?.cancel()
        var deadline = status.active ? status.end : status.removal
        if let recovery = status.recovery, recovery.deadline > Date() {
            deadline = min(deadline, recovery.deadline)
        }
        if deadline > Date() {
            expiryTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(min(86_400, max(1, deadline.timeIntervalSinceNow + 1)))) }
                catch { return }
                self?.objectWillChange.send()
                await self?.refresh()
            }
        }
    }

    func start(code: String? = nil) async throws {
        guard HouseClient.origin != nil else { throw HouseError.unavailable }
        let realm = try await resolveRealm()
        guard client == nil, try HouseKeychain.load(realm) == nil else { throw HouseError.changed }
        let invite = try code.map { try HouseInvite(code: $0, realm: realm) }
        let keys: HouseKeys
        let content: Data
        if let invite {
            (keys,content) = try await HouseClient.peek(invite)
        } else {
            keys = HouseKeys(realm: realm)
            content = HouseKeys.random()
        }
        try HouseKeychain.save(keys)
        let client = HouseClient(keys: keys)
        self.client = client
        member = keys.member
        do {
            let state = try await client.enroll(ring: content, invite: invite)
            try await receive(state, from: client)
        } catch {
            do { try await reload(client) }
            catch let check as HouseError where check == .access || check == .missing {
                try HouseKeychain.remove(keys)
                clear()
                throw error
            }
        }
    }

    func makeInvite() async throws {
        guard let client, let state, let ring, owner, state.canInvite, untrusted.isEmpty else { throw HouseError.changed }
        let code = HouseInvite(client.keys)
        let box = try code.seal(anchor: client.keys.anchor, keys: ring)
        let updated: HouseState = try await client.send("invite", ["box": box.base64EncodedString(),
                                                                   "epoch": state.epoch, "hash": code.hash])
        try await receive(updated, from: client)
        invite = code.code
    }

    func appoint(_ person: HouseMember?, revision: Int) async throws {
        guard let client, let state, owner, state.revision == revision else { throw HouseError.changed }
        if let person {
            guard untrusted.isEmpty, person.id != state.owner,
                  state.members.contains(where: { $0.id == person.id && $0.publicKey == person.publicKey })
            else { throw HouseError.changed }
        }
        let updated = try await client.appoint(person?.id, revision: revision)
        try await receive(updated, from: client)
    }

    func beginRecovery() async throws {
        guard let client, let state, state.canRecover(member), state.recovery == nil,
              untrusted.isEmpty else { throw HouseError.changed }
        let code = HouseInvite(client.keys, recovery: true)
        let updated = try await client.beginRecovery(code, state: state)
        try await receive(updated, from: client)
        guard updated.recovery?.hash == code.hash else { throw HouseError.changed }
        recoveryInvite = code
    }

    func cancelRecovery(_ hash: String) async throws {
        guard let client, state?.recovery?.hash == hash else { throw HouseError.changed }
        let updated: HouseState = try await client.send("cancelRecovery", ["hash": hash])
        try await receive(updated, from: client)
    }

    func approveRecovery(_ number: String, hash: String) async throws {
        guard let client, let state, let code = recoveryInvite, code.hash == hash,
              let ring, untrusted.isEmpty else { throw HouseError.changed }
        do {
            let updated = try await client.approveRecovery(code, state: state, ring: ring, number: number)
            try await receive(updated, from: client)
        } catch HouseError.confirmation {
            recoveryInvite = nil
            try? await cancelRecovery(hash)
            throw HouseError.confirmation
        }
    }

    func requestRecovery(_ code: String) async throws -> HouseRecoveryRequest {
        let realm = try await resolveRealm()
        guard client == nil, try HouseKeychain.load(realm) == nil else { throw HouseError.changed }
        let request = try HouseRecoveryRequest(HouseInvite(code: code, realm: realm, recovery: true))
        _ = try await HouseClient.requestRecovery(request)
        return request
    }

    func finishRecovery(_ pending: HouseRecoveryRequest) async throws -> Bool {
        let realm = try await resolveRealm()
        guard realm == pending.invite.realm, client == nil, try HouseKeychain.load(realm) == nil
        else { throw HouseError.changed }
        guard let grant = try await HouseClient.requestRecovery(pending).grant else {
            message = "副管理者の承認待ちです。承認されたら、もう一度「復帰を完了」を押してください。"
            return false
        }
        let (keys, boxes) = try pending.restore(grant)
        try HouseKeychain.save(keys)
        let current = HouseClient(keys: keys)
        client = current
        member = keys.member
        do {
            let updated = try await current.completeRecovery(pending.invite, grant: grant, boxes: boxes)
            try await receive(updated, from: current)
        } catch {
            do { try await reload(current) }
            catch let check as HouseError where check == .access || check == .missing {
                try HouseKeychain.remove(keys)
                clear()
                throw error
            }
        }
        guard owner else { throw HouseError.changed }
        message = "作成者として復帰しました。必要なら副管理者をもう一度指定してください。"
        return true
    }

    func withdraw() async throws {
        guard let client else { throw HouseError.access }
        try await receive(client.send("withdraw"), from: client)
        invite = nil
    }

    func remove(_ member: HouseMember) async throws {
        guard let client, let state, owner else { throw HouseError.access }
        try await receive(client.rotate(state, removing: member.id), from: client)
    }

    func exit() async throws {
        guard let client else { throw HouseError.access }
        if !inaccessible {
            guard state != nil else { throw HouseError.changed }
            try await client.perform(owner ? "close" : "leave")
        }
        try HouseKeychain.remove(client.keys)
        clear()
    }

    func book(_ offer: Product) async throws {
        guard Self.products.contains(offer.id), !paid, let client else { throw HouseError.changed }
        try await checkPurchases(userInitiated: false, beforeBuying: true)
        if paid { throw HouseError.paid }
        let reservation: HouseClient.Checkout = try await client.send("checkout")
        let result: Product.PurchaseResult
        do {
            result = try await offer.purchase(options: [.appAccountToken(reservation.token)])
        } catch {
            if case StoreKitError.userCancelled = error {
                try? await client.perform("cancel")
                return
            }
            throw HouseError.purchase
        }
        switch result {
        case .success(let verified):
            try await apply(verified, with: client)
            try await reload(client)
        case .userCancelled: try? await client.perform("cancel")
        case .pending: message = "購入は承認待ちです。買い直さずに、承認されたら「家族プラン」を開いてください。"
        @unknown default: throw HouseError.purchase
        }
    }

    private func apply(_ result: VerificationResult<StoreKit.Transaction>, with client: HouseClient,
                       moving: Bool = false) async throws {
        guard case .verified(let tx) = result, Self.products.contains(tx.productID),
              tx.productType == .autoRenewable, tx.appAccountToken != nil else { throw HouseError.purchase }
        try await client.perform("claim", ["receipt": result.jwsRepresentation, "transfer": moving])
        await tx.finish()
    }

    func restore() async throws {
        try await AppStore.sync()
        if client == nil {
            let realm = try await resolveRealm()
            if let existing = try HouseKeychain.load(realm) {
                try await reload(HouseClient(keys: existing))
            } else {
                var active = false
                for await value in StoreKit.Transaction.currentEntitlements {
                    if case .verified(let tx) = value, Self.products.contains(tx.productID),
                       tx.revocationDate == nil, !tx.isUpgraded, (tx.expirationDate ?? .distantPast) > Date() {
                        active = true
                    }
                }
                guard active else {
                    message = "このApple Accountに有効な家族プランはありません。"
                    return
                }
                try await start()
            }
        }
        try await checkPurchases(userInitiated: true)
    }

    private func checkPurchases(userInitiated: Bool, beforeBuying: Bool = false) async throws {
        guard let client else { throw HouseError.access }
        var failed = false
        for await result in StoreKit.Transaction.currentEntitlements {
            guard Self.products.contains(result.unsafePayloadValue.productID) else { continue }
            guard case .verified(let tx) = result, tx.revocationDate == nil, !tx.isUpgraded,
                  let expiry = tx.expirationDate, expiry > Date() else { failed = true; continue }
            if !userInitiated, paid, let state, state.end >= expiry.addingTimeInterval(-1) { return }
            do {
                try await apply(result, with: client)
                try await reload(client)
                if userInitiated { message = "家族プランの契約を復元しました。" }
            } catch HouseError.transfer where userInitiated {
                purchaseToMove = result
                transfer = true
            }
            return
        }
        if failed && (userInitiated || beforeBuying) { throw HouseError.purchase }
        if userInitiated { message = "このApple Accountに有効な家族プランはありません。" }
    }

    func movePurchase() async throws {
        guard let client, let purchaseToMove else { throw HouseError.purchase }
        defer { self.purchaseToMove = nil }
        try await apply(purchaseToMove, with: client, moving: true)
        try await reload(client)
    }

    func identifier(_ id: UUID) -> String? { client?.keys.photoID(id) }

    func add(_ item: FamilySelection) async throws {
        guard !busy, !sending, let client, let ring else { throw HouseError.busy }
        guard untrusted.isEmpty else { throw HouseError.key }
        guard canPost else { throw state?.rotate == true ? HouseError.rotation : HouseError.expired }
        sending = true
        defer { sending = false; drainUpdates() }
        guard let image = try? await FamilyImage.albumCopy(from: item.file) else { throw HouseError.image }
        try Task.checkCancellation()
        try await client.upload(image, page: item.id, ring: ring)
    }

    func page(before: Int?) async throws -> HousePage {
        guard let client, state != nil else { throw HouseError.access }
        var params = [String: Any]()
        params["before"] = before
        return try await client.send("list", params)
    }

    func photo(_ item: HousePhoto, small: Bool = false) async throws -> Data {
        guard let client, let ring else { throw HouseError.access }
        let image = try await client.read(item, small: small, ring: ring)
        guard client.keys.member == member, state != nil else { throw HouseError.access }
        return image
    }

    func erase(_ item: HousePhoto) async throws {
        guard let client else { throw HouseError.access }
        try await client.perform("erase", ["photo": item.id])
    }
}
