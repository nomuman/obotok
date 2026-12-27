import StoreKit
import StoreKitTest
import XCTest
import PDFKit
@testable import Obotok

final class PlusChecks: XCTestCase {
    @MainActor
    func testPurchaseRelaunchRestoreAndRefund() async throws {
        let session = try SKTestSession(configurationFileNamed: "Plus")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.storefront = "JPN"
        defer { session.clearTransactions() }
        let store = PlusStore()
        await store.refresh()
        XCTAssertFalse(store.unlocked)
        await store.load()
        let product = try XCTUnwrap(store.product)
        XCTAssertEqual(product.id, PlusStore.productID)
        guard product.price == 800, product.priceFormatStyle.currencyCode == "JPY" else {
            return XCTFail("Expected the local Japanese StoreKit configuration before purchasing")
        }
        await store.purchase()
        XCTAssertTrue(store.unlocked)
        let fresh = PlusStore()
        await fresh.refresh()
        XCTAssertTrue(fresh.unlocked)
        let restored = PlusStore()
        let observation = Task { await restored.observe() }
        defer { observation.cancel() }
        await restored.restore()
        XCTAssertTrue(restored.unlocked)
        let purchase = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: purchase.identifier)
        for _ in 0..<100 where restored.unlocked {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(restored.unlocked, "A StoreKit refund must revoke access while the app is open")
        let afterRefund = PlusStore()
        await afterRefund.refresh()
        XCTAssertFalse(afterRefund.unlocked, "The refunded purchase must not unlock Plus on launch")
    }

    @MainActor
    func testApprovalIsRequiredForPendingPurchase() async throws {
        let session = try SKTestSession(configurationFileNamed: "Plus")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.storefront = "JPN"
        session.askToBuyEnabled = true
        defer {
            session.askToBuyEnabled = false
            session.clearTransactions()
        }
        let store = PlusStore()
        let observation = Task { await store.observe() }
        defer { observation.cancel() }
        await store.load()
        let product = try XCTUnwrap(store.product)
        guard product.price == 800, product.priceFormatStyle.currencyCode == "JPY" else {
            return XCTFail("Expected local StoreKit products")
        }
        await store.purchase()
        XCTAssertFalse(store.unlocked)
        XCTAssertTrue(store.message?.contains("承認待ち") == true)
        let request = try XCTUnwrap(session.allTransactions().first(where: { $0.pendingAskToBuyConfirmation }))
        try session.approveAskToBuyTransaction(identifier: request.identifier)
        for _ in 0..<100 where !store.unlocked {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(store.unlocked)
        XCTAssertNil(store.message)
    }

    @MainActor
    func testDeclinedRequestDoesNotLeaveAPendingMessageAfterRefresh() async throws {
        let session = try SKTestSession(configurationFileNamed: "Plus")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.storefront = "JPN"
        session.askToBuyEnabled = true
        defer {
            session.askToBuyEnabled = false
            session.clearTransactions()
        }
        let store = PlusStore()
        let observation = Task { await store.observe() }
        defer { observation.cancel() }
        await store.load()
        let product = try XCTUnwrap(store.product)
        guard product.price == 800, product.priceFormatStyle.currencyCode == "JPY" else {
            return XCTFail("Expected local StoreKit products")
        }
        await store.purchase()
        XCTAssertTrue(store.message?.contains("承認待ち") == true)
        let pending = try XCTUnwrap(session.allTransactions().first(where: { $0.pendingAskToBuyConfirmation }))
        try session.declineAskToBuyTransaction(identifier: pending.identifier)
        await store.refresh()
        XCTAssertFalse(store.unlocked)
        XCTAssertFalse(store.busy)
        XCTAssertNil(store.message)
    }

    @MainActor
    func testCancelledPurchaseDoesNotReportFailure() async throws {
        let session = try SKTestSession(configurationFileNamed: "Plus")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.storefront = "JPN"
        defer { session.resetToDefaultState(); session.clearTransactions() }
        let store = PlusStore()
        let observation = Task { await store.observe() }
        defer { observation.cancel() }
        await store.load()
        let product = try XCTUnwrap(store.product)
        guard product.price == 800, product.priceFormatStyle.currencyCode == "JPY" else {
            return XCTFail("Expected local StoreKit products")
        }
        try await session.setSimulatedError(.generic(.userCancelled), forAPI: .purchase)
        await store.purchase()
        XCTAssertFalse(store.busy)
        XCTAssertFalse(store.unlocked)
        XCTAssertNil(store.message)
    }

    func testExportPages() async throws {
        let id = UUID()
        var pages = [CapturePage]()
        for label in ["表", "裏"] {
            var page = CapturePage(id: UUID(), recordID: id, format: "jpg", createdAt: .now)
            page.text = label
            page.pending = false
            pages.append(page)
        }
        let dir = ArchiveStore.fileURL(for: pages[0]).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 160)).jpegData(withCompressionQuality: 0.9) {
            UIColor.systemGreen.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 120, height: 160))
        }
        for page in pages { try photo.write(to: ArchiveStore.fileURL(for: page)) }
        let pdf = try await PlusFile.make(pages, type: .pdf)
        XCTAssertEqual(PDFDocument(data: pdf.data)?.pageCount, 2)
        let text = try await PlusFile.make(pages, type: .plainText)
        XCTAssertEqual(String(decoding: text.data, as: UTF8.self), "【1ページ】\n表\n\n【2ページ】\n裏")
        try FileManager.default.removeItem(at: ArchiveStore.fileURL(for: pages[1]))
        do {
            _ = try await PlusFile.make(pages, type: .pdf)
            XCTFail("Incomplete PDF exported")
        } catch {}
    }
}
