import CryptoKit
import Foundation

@main
struct TransferChecks {
    enum Failure: Error { case payload, code, unexpected }

    static func main() async throws {
        let source = URL(fileURLWithPath: "webptest/fixtures/school.jpg")
        let image = try await FamilyImage.prepare { try Data(contentsOf: source) }
        guard image.data.count + 28 <= FamilyStore.maxBytes else { throw Failure.payload }
        let code = FamilyCode(id: UUID(), key: SymmetricKey(size: .bits256))
        let roundTrip = try FamilyCode(" \n" + code.value + "\n")
        guard code.id == roundTrip.id, code.key == roundTrip.key else { throw Failure.code }
        let identifier = code.id.uuidString.lowercased()
        let uppercased = code.value.replacingOccurrences(of: identifier, with: code.id.uuidString)
        guard try FamilyCode(uppercased).value == code.value else { throw Failure.code }
        let unsupported = ["01234567-89ab-1def-8012-3456789abcde", "01234567-89ab-4def-0012-3456789abcde",
                           "01234567-89ab-4def-c012-3456789abcde"]
        let invalidCodes = unsupported.map { code.value.replacingOccurrences(of: identifier, with: $0) }
        let malformed = ["", "OB1", code.value + "x", "OB1.unknown.bad", "OB1." + code.id.uuidString + ".QQ=="]
        for input in malformed + invalidCodes {
            do {
                _ = try FamilyCode(input)
                throw Failure.code
            } catch FamilyIssue.invalid {}
        }
        let readMessage = FamilyIssue.busy.localizedDescription
        guard readMessage.contains("確認"), !readMessage.contains("送って") else { throw Failure.unexpected }
        print("Code format, UUID version and variant, round trip, receive guidance and payload size passed.")
        try await checkRecovery(image.data)
        guard CommandLine.arguments.contains("--live") else { return }
        let remote = try await FamilyStore.send(image.data)
        let restored = try await receiveAfterPropagation(remote)
        guard image.data == restored else { throw Failure.payload }
        let unrelated = FamilyCode(id: remote.id, key: SymmetricKey(size: .bits256))
        do {
            _ = try await FamilyStore.receive(unrelated.value)
            throw Failure.unexpected
        } catch FamilyIssue.invalid {}
        print("Live encrypted image transfer and rejection of an unrelated key passed.")
    }

    @MainActor
    static func checkRecovery(_ image: Data) async throws {
        let id = FamilyStore.recoveryID(request: "01234567-89ab-4def-8012-3456789abcde", sealed: Data(0...31))
        guard id.uuidString.lowercased() == "42115912-6489-49f1-bdeb-82e2624918cf" else { throw Failure.code }
        let request = "01234567-89ab-4def-8012-3456789abcde"
        let fixedID = FamilyStore.recoveryID(request: request, sealed: Data(0...31), expires: "1800086400")
        guard fixedID.uuidString.lowercased() == "ae0b8f63-de10-40c3-8e85-5c5484226e36",
              fixedID != FamilyStore.recoveryID(request: request, sealed: Data(0...31), expires: "1800086401")
        else { throw Failure.code }
        let page = UUID()
        let start = Date(timeIntervalSince1970: 1_800_000_000.875)
        let deadline = Date(timeIntervalSince1970: 1_800_086_400)
        guard FamilyStore.expiration(from: start) == deadline else { throw Failure.code }
        var now = start
        var writes = 0
        var reads = 0
        let candidate = FamilyCode(id: fixedID, key: SymmetricKey(size: .bits256))
        let uploads = FamilyUploads(now: { now }, send: { bytes, expires, unconfirmed in
            guard bytes == image, expires == FamilyStore.expiration(from: now) else { throw Failure.payload }
            writes += 1
            unconfirmed(candidate)
            throw FamilyIssue.unconfirmed
        }, read: { code in
            guard code.id == candidate.id, code.key == candidate.key else { throw Failure.code }
            reads += 1
            if reads == 1 { throw FamilyIssue.unavailable }
            return image
        })
        do {
            _ = try await uploads.send(image, page: page, replacing: nil)
            throw Failure.unexpected
        } catch FamilyIssue.unconfirmed {}
        guard uploads.pendingID(for: page) == fixedID, uploads.pendingID(for: UUID()) == nil else { throw Failure.code }
        for previous in [nil, UUID()] {
            do {
                _ = try await uploads.send(image, page: page, replacing: previous)
                throw Failure.unexpected
            } catch FamilyIssue.busy {}
        }
        do {
            _ = try await uploads.confirm(page: page, id: fixedID, image: image)
            throw Failure.unexpected
        } catch FamilyIssue.unavailable {}
        do {
            _ = try await uploads.confirm(page: page, id: fixedID, image: Data())
            throw Failure.unexpected
        } catch FamilyIssue.unconfirmed {}
        now = start.addingTimeInterval(60)
        let receipt = try await uploads.confirm(page: page, id: fixedID, image: image)
        guard receipt.code.id == fixedID, receipt.expires == deadline,
              uploads.pendingID(for: page) == nil, writes == 1, reads == 3 else { throw Failure.unexpected }
        do {
            _ = try await uploads.send(image, page: page, replacing: nil)
            throw Failure.unexpected
        } catch FamilyIssue.unconfirmed {}
        now = now.addingTimeInterval(86_400)
        guard uploads.pendingID(for: page) == nil else { throw Failure.unexpected }
        do {
            _ = try await uploads.confirm(page: page, id: fixedID, image: image)
            throw Failure.unexpected
        } catch FamilyIssue.busy {}
        guard uploads.working.isEmpty, writes == 2, reads == 3 else { throw Failure.unexpected }
        print("Recovery ID, no repeat upload, selected image match and original expiration passed.")
    }

    static func receiveAfterPropagation(_ code: FamilyCode) async throws -> Data {
        for delay in [2, 8, 20, 40] {
            do {
                return try await FamilyStore.receive(code.value)
            } catch FamilyIssue.unavailable {
                try await Task.sleep(for: .seconds(delay))
            }
        }
        return try await FamilyStore.receive(code.value)
    }
}
