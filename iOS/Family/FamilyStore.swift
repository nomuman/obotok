import Combine
import CryptoKit
import Foundation
import ImageIO

enum FamilyIssue: LocalizedError {
    case image, invalid, unavailable, busy, network, unconfirmed, expired, clock

    var errorDescription: String? {
        switch self {
        case .image: return "写真を開けませんでした。もう一度読み込んでください。"
        case .invalid: return "共有コードを読み取れません。先頭の「OB1」から最後までコピーして貼り付けてください。"
        case .unavailable: return "写真が見つかりません。コードを作った直後なら、1分ほど待ってからもう一度確認してください。作成から24時間を過ぎた場合は新しいコードが必要です。"
        case .busy: return "今は写真を確認できません。しばらく待ってから、もう一度確認してください。"
        case .unconfirmed: return "送信結果を確認できませんでした。暗号化した写真が最長24時間残る場合があります。"
        case .clock: return "送信できません。iPhoneの日付と時刻を確認して、もう一度お試しください。"
        case .expired: return "共有コードの有効期限が切れました。新しいコードを作ってください。"
        case .network: return "通信できません。インターネット接続を確認してください。"
        }
    }
}

struct FamilyCode: Sendable {
    let id: UUID
    let key: SymmetricKey

    init(id: UUID, key: SymmetricKey) {
        self.id = id
        self.key = key
    }

    static func version4ID(_ string: String) -> UUID? {
        guard string.utf8.count == 36, let id = UUID(uuidString: string),
              id.uuid.6 >> 4 == 4, id.uuid.8 >> 6 == 2 else { return nil }
        return id
    }

    init(_ string: String) throws {
        let parts = string.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ".")
        guard parts.count == 3, parts[0] == "OB1", let id = Self.version4ID(parts[1]),
              parts[2].utf8.count == 44, let data = Data(base64Encoded: parts[2]), data.count == 32 else {
            throw FamilyIssue.invalid
        }
        self.init(id: id, key: SymmetricKey(data: data))
    }

    var value: String {
        let secret = key.withUnsafeBytes { Data($0).base64EncodedString() }
        return "OB1." + id.uuidString.lowercased() + "." + secret
    }
}

enum FamilyStore {
    private static var endpoint: URL? {
        #if os(macOS)
        let host = ProcessInfo.processInfo.environment["OBOTOK_SHARE_HOST"]
        #else
        let host = Bundle.main.object(forInfoDictionaryKey: "ObotokShareHost") as? String
        #endif
        guard let host, host.hasPrefix("obotok."), host.hasSuffix(".workers.dev"),
              host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }) else { return nil }
        return URL(string: "https://" + host)
    }
    static let maxBytes = 800_000
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 45
        return URLSession(configuration: config)
    }()

    static func expiration(from start: Date) -> Date {
        Date(timeIntervalSince1970: start.timeIntervalSince1970.rounded(.down) + 86_400)
    }

    static func recoveryID(request: String, sealed: Data, expires: String? = nil) -> UUID {
        let prefix = expires.map { "ttl:" + request + ":" + $0 } ?? request
        var bytes = Array(SHA256.hash(data: Data(prefix.utf8) + sealed).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x40
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    static func send(_ image: Data, expires: Date = FamilyStore.expiration(from: Date()),
                     onUnconfirmed: @MainActor (FamilyCode) -> Void = { _ in }) async throws -> FamilyCode {
        let key = SymmetricKey(size: .bits256)
        guard let sealed = try AES.GCM.seal(image, using: key).combined,
              sealed.count <= maxBytes else { throw FamilyIssue.image }
        let request = UUID().uuidString.lowercased()
        let deadline = String(Int64(expires.timeIntervalSince1970))
        do {
            let response = try await post("send", sealed, upload: (request, deadline))
            guard let id = FamilyCode.version4ID(String(decoding: response, as: UTF8.self)) else {
                throw FamilyIssue.network
            }
            return FamilyCode(id: id, key: key)
        } catch let issue as FamilyIssue where issue == .busy || issue == .clock {
            throw issue
        } catch let error as URLError where error.code == .notConnectedToInternet {
            throw error
        } catch {
            await onUnconfirmed(FamilyCode(id: recoveryID(request: request, sealed: sealed, expires: deadline), key: key))
            throw FamilyIssue.unconfirmed
        }
    }

    static func receive(_ value: String) async throws -> Data {
        try await receive(FamilyCode(value))
    }

    static func receive(_ code: FamilyCode) async throws -> Data {
        let bytes = try await post("receive", Data(code.id.uuidString.lowercased().utf8))
        guard bytes.count <= maxBytes,
              let box = try? AES.GCM.SealedBox(combined: bytes),
              let data = try? AES.GCM.open(box, using: code.key),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.jpeg",
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...2560).contains(width), (1...2560).contains(height) else { throw FamilyIssue.invalid }
        return data
    }

    private static func post(_ action: String, _ payload: Data,
                             upload: (request: String, expires: String)? = nil) async throws -> Data {
        guard let endpoint else { throw FamilyIssue.busy }
        var request = URLRequest(url: endpoint.appendingPathComponent("v1/" + action))
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        if let upload {
            request.setValue(upload.request, forHTTPHeaderField: "Obotok-Request")
            request.setValue(upload.expires, forHTTPHeaderField: "Obotok-Expires")
        }
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200, 201: return data
        case 404: throw action == "receive" ? FamilyIssue.unavailable : FamilyIssue.busy
        case 422 where upload != nil: throw FamilyIssue.clock
        case 429: throw FamilyIssue.busy
        case 503 where action == "receive": throw FamilyIssue.busy
        default: throw FamilyIssue.network
        }
    }
}

struct FamilyReceipt {
    let code: FamilyCode
    let expires: Date
}

@MainActor
final class FamilyUploads: ObservableObject {
    typealias SendPhoto = (Data, Date, @MainActor (FamilyCode) -> Void) async throws -> FamilyCode
    typealias ReadPhoto = (FamilyCode) async throws -> Data

    static let shared = FamilyUploads()
    @Published private var pending: [UUID: FamilyReceipt] = [:]
    @Published private(set) var working = Set<UUID>()
    private let sendPhoto: SendPhoto
    private let readPhoto: ReadPhoto
    private let now: () -> Date
    private var expiration: Task<Void, Never>?

    init(now: @escaping () -> Date = Date.init, send: @escaping SendPhoto = FamilyStore.send,
         read: @escaping ReadPhoto = FamilyStore.receive) {
        self.now = now
        self.sendPhoto = send
        self.readPhoto = read
    }

    func pendingID(for page: UUID) -> UUID? {
        guard let entry = pending[page], entry.expires > now() else { return nil }
        return entry.code.id
    }

    func send(_ data: Data, page: UUID, replacing previous: UUID?) async throws -> FamilyReceipt {
        guard pendingID(for: page) == previous, working.insert(page).inserted else { throw FamilyIssue.busy }
        defer { working.remove(page) }
        let expires = FamilyStore.expiration(from: now())
        let code = try await sendPhoto(data, expires) { candidate in
            self.pending[page] = FamilyReceipt(code: candidate, expires: expires)
            self.scheduleExpiration()
        }
        pending[page] = nil
        scheduleExpiration()
        guard expires > now() else { throw FamilyIssue.expired }
        return FamilyReceipt(code: code, expires: expires)
    }

    func confirm(page: UUID, id: UUID, image: Data) async throws -> FamilyReceipt {
        guard pendingID(for: page) == id, let entry = pending[page],
              working.insert(page).inserted else { throw FamilyIssue.busy }
        defer { working.remove(page) }
        do {
            guard try await readPhoto(entry.code) == image else { throw FamilyIssue.invalid }
        } catch FamilyIssue.invalid {
            throw FamilyIssue.unconfirmed
        }
        guard pendingID(for: page) == id else { throw FamilyIssue.expired }
        pending[page] = nil
        scheduleExpiration()
        return entry
    }

    private func scheduleExpiration() {
        expiration?.cancel()
        guard let next = pending.values.map(\.expires).min() else { return }
        let delay = max(0, next.timeIntervalSince(now()))
        expiration = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self else { return }
            let date = now()
            pending = pending.filter { $0.value.expires > date }
            scheduleExpiration()
        }
    }
}
