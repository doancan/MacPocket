import Foundation
import MacPocketCore

/// A HID++ device made of byte fixtures: a request is answered with the report scripted for the longest prefix it
/// starts with, framed exactly as it would arrive (report ID first, padded to its length). Everything else stays
/// unanswered.
final class ScriptedHIDPPLink: HIDPPLink {
    var answers: [[UInt8]: [UInt8]]
    private(set) var sent: [[UInt8]] = []

    init(_ answers: [[UInt8]: [UInt8]]) { self.answers = answers }

    func exchange(_ request: HIDPPMessage, timeout: TimeInterval) -> HIDPPReply? {
        let report = request.longReport
        sent.append(report)
        guard let key = answers.keys.filter({ report.starts(with: $0) }).max(by: { $0.count < $1.count }),
              let answer = answers[key], let message = HIDPPMessage(report: Self.padded(answer)) else { return nil }
        return request.reply(in: message)
    }

    static func padded(_ report: [UInt8]) -> [UInt8] {
        let length = report.first == HIDPP.shortReportID ? HIDPP.shortReportLength : HIDPP.longReportLength
        return report + [UInt8](repeating: 0, count: max(0, length - report.count))
    }
}
