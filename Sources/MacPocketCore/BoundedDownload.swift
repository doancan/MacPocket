import Foundation

/// A GET whose body is never held in memory past a size limit: a declared length over the limit is refused before
/// any body is read, and a body without one (or with a wrong one) is cut off as soon as it passes the limit.
package enum BoundedDownload {
    package struct TooLarge: Error, Equatable {}

    package static func data(for request: URLRequest, session: URLSession, limit: Int) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await session.bytes(for: request)
        guard response.expectedContentLength <= Int64(limit) else { throw TooLarge() }
        var body = Data()
        if response.expectedContentLength > 0 { body.reserveCapacity(Int(response.expectedContentLength)) }
        for try await byte in bytes {
            guard body.count < limit else { throw TooLarge() }
            body.append(byte)
        }
        return (body, response)
    }
}
