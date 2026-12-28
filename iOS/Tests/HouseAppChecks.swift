import StoreKit
import StoreKitTest
import XCTest
@testable import Obotok

final class HouseAppChecks: XCTestCase {
    @MainActor
    func testKeychainSeparatesRealmsAndPersistsRotation() throws {
        let realm = "Test-" + UUID().uuidString
        var keys = HouseKeys(realm: realm)
        defer { try? HouseKeychain.remove(keys) }
        try HouseKeychain.save(keys)
        XCTAssertEqual(try HouseKeychain.load(realm)?.auth, keys.auth)
        XCTAssertNil(try HouseKeychain.load("Test-" + UUID().uuidString))
        let stranger = HouseKeys(realm: realm)
        XCTAssertThrowsError(try HouseKeychain.save(stranger))
        XCTAssertThrowsError(try HouseKeychain.remove(stranger))
        keys.epoch = 2
        try HouseKeychain.save(keys, updating: true)
        XCTAssertEqual(try HouseKeychain.load(realm)?.epoch, 2)
        var stale = HouseKeys(group: keys.group, realm: realm, member: keys.member)
        stale.epoch = 3
        XCTAssertThrowsError(try HouseKeychain.save(stale, updating: true))
        XCTAssertThrowsError(try HouseKeychain.remove(stale))
        XCTAssertEqual(try HouseKeychain.load(realm)?.auth, keys.auth)
        try HouseKeychain.remove(keys)
        XCTAssertNil(try HouseKeychain.load(realm))
    }

    @MainActor
    func testUnconfiguredServiceDoesNotRegisterAFamily() async throws {
        guard HouseClient.origin == nil else { return XCTFail("Expected an isolated test host") }
        let home = HouseStore()
        let before = try HouseKeychain.load("Sandbox")?.member
        do {
            try await home.start()
            XCTFail("Created a family without a service")
        } catch {
            XCTAssertEqual(error as? HouseError, .unavailable)
        }
        XCTAssertNil(home.member)
        XCTAssertEqual(try HouseKeychain.load("Sandbox")?.member, before)
    }

    @MainActor
    func testSubscriptionOptionsAndPersonalPlusIsolation() async throws {
        continueAfterFailure = false
        let session = try SKTestSession(configurationFileNamed: "Plus")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.storefront = "JPN"
        defer { session.clearTransactions() }
        let home = HouseStore()
        await home.loadProducts()
        XCTAssertEqual(home.offers.map(\.id), HouseStore.products)
        let listener = Task { for await _ in StoreKit.Transaction.updates {} }
        defer { listener.cancel() }
        for product in home.offers {
            XCTAssertEqual(product.priceFormatStyle.currencyCode, "JPY")
            let expected: Decimal = product.id == HouseStore.monthly ? 200 : 1800
            XCTAssertEqual(product.displayPrice, expected.formatted(product.priceFormatStyle))
            XCTAssertFalse(product.isFamilyShareable)
            let subscription = try XCTUnwrap(product.subscription)
            XCTAssertEqual(subscription.subscriptionPeriod.unit, product.id == HouseStore.monthly ? .month : .year)
            XCTAssertEqual(subscription.subscriptionPeriod.value, 1)
            let token = UUID()
            guard case .success(.verified(let tx)) = try await product.purchase(options: [.appAccountToken(token)]) else {
                return XCTFail("StoreKit did not return a verified purchase")
            }
            XCTAssertEqual(tx.productType, .autoRenewable)
            XCTAssertEqual(tx.appAccountToken, token)
            XCTAssertEqual(tx.environment, .xcode)
            XCTAssertEqual(tx.productID, product.id)
            XCTAssertEqual(tx.price, expected)
            XCTAssertEqual(tx.currency?.identifier, "JPY")
            await tx.finish()
            let personal = PlusStore()
            await personal.refresh()
            XCTAssertFalse(personal.unlocked)
            session.clearTransactions()
        }
    }
}
