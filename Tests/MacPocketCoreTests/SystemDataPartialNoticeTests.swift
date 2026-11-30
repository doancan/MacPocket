import Foundation
import Testing
@testable import MacPocketCore

/// The notice under the System Data totals must not send someone to Full Disk Access when they already granted
/// it: the places left unread then are the ones macOS keeps from every app.
@Suite struct SystemDataPartialNoticeTests {
    private func report(complete: Bool = true, unreadable: Int) -> SystemDataReport {
        SystemDataReport(scannedAt: Date(timeIntervalSince1970: 0), items: [], totalBytes: 0, freeBytes: 0, purgeableBytes: 0,
                         complete: complete, unreadablePlaces: unreadable)
    }

    @Test func completeScanWithoutUnreadablePlacesHasNoNotice() {
        #expect(report(unreadable: 0).partialNotice(fullDiskAccessGranted: false) == nil)
        #expect(report(unreadable: 0).partialNotice(fullDiskAccessGranted: true) == nil)
    }

    @Test func missingFullDiskAccessSuggestsGrantingIt() {
        #expect(report(unreadable: 5).partialNotice(fullDiskAccessGranted: false) == .unreadable(5))
    }

    @Test func grantedFullDiskAccessIsNotSuggestedAgain() {
        #expect(report(unreadable: 5).partialNotice(fullDiskAccessGranted: true) == .protectedBySystem(5))
    }

    @Test func timeLimitWinsAndNeverMentionsPermissions() {
        #expect(report(complete: false, unreadable: 5).partialNotice(fullDiskAccessGranted: true) == .timeLimit)
        #expect(report(complete: false, unreadable: 0).partialNotice(fullDiskAccessGranted: false) == .timeLimit)
    }
}
