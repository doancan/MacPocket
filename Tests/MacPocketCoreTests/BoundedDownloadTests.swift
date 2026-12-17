import XCTest
@testable import MacPocketCore

private final class BoundedDownloadFixture: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var declaredLength: Int?
    nonisolated(unsafe) static var chunks: [Data] = []
    nonisolated(unsafe) static var deliveredBytes = 0

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var headers: [String: String] = [:]
        if let length = Self.declaredLength { headers["Content-Length"] = String(length) }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for chunk in Self.chunks {
            Self.deliveredBytes += chunk.count
            client?.urlProtocol(self, didLoad: chunk)
        }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class BoundedDownloadTests: XCTestCase {
    private let request = URLRequest(url: URL(string: "https://example.com/data")!)

    private func session(declaredLength: Int?, chunks: [Data]) -> URLSession {
        BoundedDownloadFixture.declaredLength = declaredLength
        BoundedDownloadFixture.chunks = chunks
        BoundedDownloadFixture.deliveredBytes = 0
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BoundedDownloadFixture.self]
        return URLSession(configuration: configuration)
    }

    func testBodyWithinLimitIsReturned() async throws {
        let body = Data(repeating: 7, count: 100)
        let session = session(declaredLength: 100, chunks: [body])
        defer { session.invalidateAndCancel() }
        let (data, _) = try await BoundedDownload.data(for: request, session: session, limit: 100)
        XCTAssertEqual(data, body)
    }

    func testBodyWithoutDeclaredLengthWithinLimitIsReturned() async throws {
        let body = Data(repeating: 7, count: 50)
        let session = session(declaredLength: nil, chunks: [body])
        defer { session.invalidateAndCancel() }
        let (data, _) = try await BoundedDownload.data(for: request, session: session, limit: 100)
        XCTAssertEqual(data, body)
    }

    func testDeclaredLengthOverLimitIsRefusedBeforeReadingTheBody() async {
        let session = session(declaredLength: 1_000_000, chunks: [Data(repeating: 1, count: 10)])
        defer { session.invalidateAndCancel() }
        do {
            _ = try await BoundedDownload.data(for: request, session: session, limit: 100)
            XCTFail("An oversized declared length was accepted")
        } catch { XCTAssertEqual(error as? BoundedDownload.TooLarge, BoundedDownload.TooLarge()) }
    }

    func testStreamPastLimitWithoutDeclaredLengthIsRefused() async {
        let chunks = (0..<20).map { _ in Data(repeating: 1, count: 10) }
        let session = session(declaredLength: nil, chunks: chunks)
        defer { session.invalidateAndCancel() }
        do {
            _ = try await BoundedDownload.data(for: request, session: session, limit: 100)
            XCTFail("An oversized stream was accepted")
        } catch { XCTAssertEqual(error as? BoundedDownload.TooLarge, BoundedDownload.TooLarge()) }
    }

    func testPublicIPLookupTreatsAnOversizedAnswerAsInvalid() {
        XCTAssertNil(PublicIPLookup.address(from: Data(repeating: 0x20, count: PublicIPLookup.maximumResponseBytes + 1)))
    }
}
