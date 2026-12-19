import Foundation
import XCTest
@testable import FieldVisitTrackerCore

final class VisitAPIClientTests: XCTestCase {
    private func makeVisit() -> VisitSnapshot {
        VisitSnapshot(visit: Visit(shopName: "Corner Shop", outcome: .completed, notes: "Visited"))
    }

    private func makeClient() -> VisitAPIClient {
        VisitAPIClient(endpoint: MockVisitURLProtocol.endpoint, session: MockVisitURLProtocol.makeSession())
    }

    func testSuccessfulSubmissionIsIdempotent() async throws {
        await MockVisitAPIService.shared.configure(.init(delay: .zero))
        let client = makeClient()
        defer { client.session.invalidateAndCancel() }
        let visit = makeVisit()

        let first = try await client.submit(visit)
        let second = try await client.submit(visit)
        let count = await MockVisitAPIService.shared.storedVisitCount()
        XCTAssertEqual(first.id, visit.id)
        XCTAssertEqual(second, first)
        XCTAssertEqual(count, 1)
    }

    func testHTTPFailureIsReportedWithRetryClassification() async throws {
        await MockVisitAPIService.shared.configure(.init(delay: .zero, responses: [.httpError(503)]))
        let client = makeClient()
        defer { client.session.invalidateAndCancel() }
        do {
            _ = try await client.submit(makeVisit())
            XCTFail("Expected an HTTP error")
        } catch let error as VisitAPIError {
            XCTAssertEqual(error, .httpStatus(503))
            XCTAssertTrue(error.isRetryable)
        }
        XCTAssertFalse(VisitAPIError.httpStatus(400).isRetryable)
        XCTAssertTrue(VisitAPIError.httpStatus(429).isRetryable)
    }

    func testOfflineFailureIsReported() async throws {
        await MockVisitAPIService.shared.configure(.init(delay: .zero, responses: [.networkError(.notConnectedToInternet)]))
        let client = makeClient()
        defer { client.session.invalidateAndCancel() }
        do {
            _ = try await client.submit(makeVisit())
            XCTFail("Expected a network error")
        } catch let error as VisitAPIError {
            XCTAssertEqual(error, .network(.notConnectedToInternet))
            XCTAssertTrue(error.isRetryable)
        }
        let count = await MockVisitAPIService.shared.storedVisitCount()
        XCTAssertEqual(count, 0)
    }

    func testLostResponseCanBeResubmittedWithoutDuplicate() async throws {
        await MockVisitAPIService.shared.configure(.init(delay: .zero, responses: [.responseLost]))
        let client = makeClient()
        defer { client.session.invalidateAndCancel() }
        let visit = makeVisit()
        do {
            _ = try await client.submit(visit)
            XCTFail("Expected a lost response")
        } catch let error as VisitAPIError {
            XCTAssertEqual(error, .network(.networkConnectionLost))
        }
        let receipt = try await client.submit(visit)
        let count = await MockVisitAPIService.shared.storedVisitCount()
        XCTAssertEqual(receipt.id, visit.id)
        XCTAssertEqual(count, 1)
    }

    func testReusedKeyWithDifferentPayloadIsRejected() async throws {
        await MockVisitAPIService.shared.configure(.init(delay: .zero))
        let client = makeClient()
        defer { client.session.invalidateAndCancel() }
        let visit = makeVisit()
        _ = try await client.submit(visit)
        let changed = VisitSnapshot(visit: Visit(id: visit.id, shopName: "Different Shop", outcome: .completed))
        do {
            _ = try await client.submit(changed)
            XCTFail("Expected an idempotency conflict")
        } catch let error as VisitAPIError {
            XCTAssertEqual(error, .httpStatus(409))
            XCTAssertFalse(error.isRetryable)
        }
        let count = await MockVisitAPIService.shared.storedVisitCount()
        XCTAssertEqual(count, 1)
    }

    func testSuccessWithoutReceiptIsRejected() async throws {
        await MockVisitAPIService.shared.configure(.init(delay: .zero, responses: [.httpError(200)]))
        let client = makeClient()
        defer { client.session.invalidateAndCancel() }
        do {
            _ = try await client.submit(makeVisit())
            XCTFail("Expected an invalid receipt")
        } catch let error as VisitAPIError {
            XCTAssertEqual(error, .invalidReceipt)
        }
    }
}
