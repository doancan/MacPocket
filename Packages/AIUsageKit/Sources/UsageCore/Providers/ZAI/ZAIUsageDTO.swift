import Foundation

/// The coding plan's quota response: `{"code", "msg", "success", "data": {"limits": [...], "planName"|"level"}}`.
struct ZAIQuotaResponse: Decodable, Sendable {
    let code: Int?
    let success: Bool?
    let data: Payload?

    struct Payload: Decodable, Sendable {
        let limits: [Entry]?
    }

    struct Entry: Decodable, Sendable {
        /// `TOKENS_LIMIT` (the five-hour and the weekly window), `TIME_LIMIT` (monthly tool calls) or `CREDIT_LIMIT`.
        let type: String
        /// The window's unit and count: 3 = hours, 6 = weeks, 5 = months (5 hours is unit 3, number 5).
        let unit: Int?
        let number: Int?
        let percentage: Double?
        /// Epoch milliseconds; missing or 0 while a window has not started.
        let nextResetTime: Double?
    }
}
