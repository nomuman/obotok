import CryptoKit
import Foundation
import ImageIO

enum FamilyIssue: LocalizedError {
    case image, invalid, unavailable, busy, network

    var errorDescription: String? {
        switch self {
        case .image: return "写真を読み込めません。別の写真をお試しください。"
        case .invalid: return "コードを確認してください。先頭の OB1 から最後までコピーします。"
        case .unavailable: return "写真が見つかりません。作成直後は1分ほど待ってください。24時間を過ぎた場合は新しいコードが必要です。"
        case .busy: return "一時的に共有できません。時間をおいて試すか、ほかのアプリで送ってください。"
        case .network: return "通信できません。接続を確認してもう一度お試しください。"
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

    init(_ string: String) throws {
        let parts = string.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ".")
        guard parts.count == 3, parts[0] == "OB1", let id = UUID(uuidString: parts[1]),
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

    static func send(_ image: Data) async throws -> FamilyCode {
        let key = SymmetricKey(size: .bits256)
        guard let sealed = try AES.GCM.seal(image, using: key).combined,
              sealed.count <= maxBytes else { throw FamilyIssue.image }
        let response = try await post("send", sealed)
        guard let id = UUID(uuidString: String(decoding: response, as: UTF8.self)) else { throw FamilyIssue.network }
        return FamilyCode(id: id, key: key)
    }

    static func receive(_ value: String) async throws -> Data {
        let code = try FamilyCode(value)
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

    private static func post(_ action: String, _ payload: Data) async throws -> Data {
        guard let endpoint else { throw FamilyIssue.busy }
        var request = URLRequest(url: endpoint.appendingPathComponent("v1/" + action))
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200, 201: return data
        case 404: throw FamilyIssue.unavailable
        case 429, 503: throw FamilyIssue.busy
        default: throw FamilyIssue.network
        }
    }
}
