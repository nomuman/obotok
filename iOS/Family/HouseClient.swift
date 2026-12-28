import Foundation
import ImageIO
import UniformTypeIdentifiers

struct HousePhoto: Decodable, Identifiable, Sendable {
    let id: String
    let author: String
    let epoch: Int
    let seq: Int
    let created: Int64
    var date: Date { Date(timeIntervalSince1970: Double(created) / 1000) }
}

struct HousePage: Decodable {
    let items: [HousePhoto]
    let used: Int
    let count: Int
}

private final class NoHouseRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct HouseClient {
    struct Empty: Decodable {}
    struct Checkout: Decodable { let token: UUID }
    struct Recovery: Decodable { let end: Int64; let grant: HouseRecoveryGrant? }
    private struct Envelope: Decodable { let box: Data }
    private struct Invitation: Decodable { let box: Data; let epoch: Int }
    private struct Failure: Decodable { let error: String }

    static var origin: URL? {
        #if os(macOS)
        let configured = ProcessInfo.processInfo.environment["OBOTOK_SHARE_HOST"]
        #else
        let configured = Bundle.main.object(forInfoDictionaryKey: "ObotokShareHost") as? String
        #endif
        guard let configured, configured.hasPrefix("obotok."), configured.hasSuffix(".workers.dev"),
              configured.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") })
        else { return nil }
        return URL(string: "https://obotok-family." + configured.dropFirst("obotok.".count))
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 50
        config.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: config, delegate: NoHouseRedirect(), delegateQueue: nil)
    }()

    let keys: HouseKeys

    private static func request<T: Decodable>(_ action: String, body: [String: Any]) async throws -> T {
        guard let origin else { throw HouseError.unavailable }
        var request = URLRequest(url: origin.appendingPathComponent("v2/" + action))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, data.count <= 550_000 else { throw HouseError.network }
        let decoder = JSONDecoder()
        guard http.statusCode == 200 else {
            let failure = (try? decoder.decode(Failure.self, from: data))?.error
            if action == "requestRecovery" || action == "completeRecovery",
               failure == "denied" || failure == "gone" { throw HouseError.recovery }
            switch failure {
            case "denied": throw action == "join" || action == "peek" ? HouseError.invalid : HouseError.access
            case "gone": throw action == "join" || action == "peek" ? HouseError.invalid : HouseError.missing
            case "expired": throw HouseError.expired
            case "capacity": throw HouseError.capacity
            case "full": throw HouseError.full
            case "busy": throw HouseError.busy
            case "checkout": throw HouseError.checkout
            case "paid": throw HouseError.paid
            case "changed": throw HouseError.changed
            case "purchase": throw HouseError.purchase
            case "transfer": throw HouseError.transfer
            default: throw HouseError.network
            }
        }
        return try decoder.decode(T.self, from: data)
    }

    func send<T: Decodable>(_ action: String, _ input: [String: Any] = [:]) async throws -> T {
        var body = input
        body["group"] = keys.group
        body["realm"] = keys.realm
        body["member"] = keys.member
        body["auth"] = keys.auth.base64EncodedString()
        return try await Self.request(action, body: body)
    }

    func perform(_ action: String, _ input: [String: Any] = [:]) async throws {
        let _: Empty = try await send(action, input)
    }

    static func peek(_ invite: HouseInvite) async throws -> (HouseKeys, Data) {
        guard !invite.recovery else { throw HouseError.invalid }
        let reply: Invitation = try await request("peek", body: ["group": invite.group, "realm": invite.realm,
                                                                "proof": invite.proof])
        return try invite.open(reply.box, epoch: reply.epoch)
    }

    func enroll(ring: Data, invite: HouseInvite?) async throws -> HouseState {
        guard invite?.recovery != true else { throw HouseError.invalid }
        let me = try keys.myself()
        var body: [String: Any] = [
            "publicKey": me.publicKey.base64EncodedString(), "tag": me.tag.base64EncodedString(),
            "box": try keys.wrap(ring, for: me).base64EncodedString(), "epoch": keys.epoch
        ]
        body["proof"] = invite?.proof
        return try await send(invite == nil ? "create" : "join", body)
    }

    func appoint(_ deputy: String?, revision: Int) async throws -> HouseState {
        var body: [String: Any] = ["revision": revision, "deputy": NSNull()]
        if let deputy { body["deputy"] = deputy }
        return try await send("deputy", body)
    }

    func beginRecovery(_ invite: HouseInvite, state: HouseState) async throws -> HouseState {
        guard invite.recovery, state.canRecover(keys.member) else { throw HouseError.access }
        return try await send("beginRecovery", ["hash": invite.hash, "revision": state.revision])
    }

    static func requestRecovery(_ pending: HouseRecoveryRequest) async throws -> Recovery {
        let invite = pending.invite
        return try await request("requestRecovery", body: [
            "group": invite.group, "realm": invite.realm, "proof": invite.proof,
            "auth": pending.auth.base64EncodedString(), "publicKey": pending.candidate.publicKey.base64EncodedString()
        ])
    }

    func approveRecovery(_ invite: HouseInvite, state: HouseState, ring: Data, number: String) async throws -> HouseState {
        guard let candidate = state.recovery?.candidate else { throw HouseError.changed }
        let box = try invite.approve(candidate, number: number, deputy: keys, state: state, ring: ring)
        return try await send("approveRecovery", [
            "hash": invite.hash, "revision": state.revision, "authHash": candidate.authHash,
            "publicKey": candidate.publicKey.base64EncodedString(), "box": box.base64EncodedString()
        ])
    }

    func completeRecovery(_ invite: HouseInvite, grant: HouseRecoveryGrant, boxes: [String: String]) async throws -> HouseState {
        let me = try keys.myself()
        return try await send("completeRecovery", [
            "proof": invite.proof, "revision": grant.revision, "boxes": boxes,
            "publicKey": me.publicKey.base64EncodedString(), "tag": me.tag.base64EncodedString()
        ])
    }

    func rotate(_ state: HouseState, removing: String?) async throws -> HouseState {
        guard state.owner == keys.member else { throw HouseError.access }
        let next = try keys.unwrap(state) + HouseKeys.random()
        var boxes = [String: String]()
        for member in state.members where member.id != removing {
            boxes[member.id] = try keys.wrap(next, for: member).base64EncodedString()
        }
        var body: [String: Any] = ["boxes": boxes, "revision": state.revision]
        body["remove"] = removing
        return try await send("rotate", body)
    }

    func upload(_ photo: FamilyImage, page: UUID, ring: Data) async throws {
        let id = keys.photoID(page)
        let image = try keys.seal(photo.data, id: id, small: false, keys: ring)
        let thumb = try keys.seal(photo.thumbnail, id: id, small: true, keys: ring)
        try await perform("put", ["photo": id, "epoch": ring.count / 32, "image": image.base64EncodedString(),
                                  "thumb": thumb.base64EncodedString()])
    }

    func read(_ item: HousePhoto, small: Bool, ring: Data) async throws -> Data {
        let envelope: Envelope = try await send("get", ["photo": item.id, "small": small])
        let bytes = try keys.open(envelope.box, id: item.id, by: item.author, epoch: item.epoch, small: small, keys: ring)
        let edge = small ? 240 : 1600
        guard bytes.count <= (small ? 65_536 : 300_000),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil), CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source) as String?, [UTType.heic.identifier, UTType.jpeg.identifier].contains(type),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
              (1...edge).contains(w), (1...edge).contains(h) else { throw HouseError.image }
        return bytes
    }
}
