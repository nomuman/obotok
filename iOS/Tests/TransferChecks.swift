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
        for input in ["", "OB1", code.value + "x", "OB1.unknown.bad", "OB1." + code.id.uuidString + ".QQ=="] {
            do {
                _ = try FamilyCode(input)
                throw Failure.code
            } catch FamilyIssue.invalid {}
        }
        print("Code format, round trip and payload size passed.")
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
