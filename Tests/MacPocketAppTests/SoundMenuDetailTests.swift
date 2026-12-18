import XCTest
@testable import MacPocketApp

final class SoundMenuDetailTests: XCTestCase {
    private func app(_ name: String, playing: Bool) -> AudioApp {
        AudioApp(bundleID: "org.example.\(name)", name: name, processes: [], launchTime: 0, playing: playing, sourceDevices: [])
    }

    /// The Sound tab lists the apps that are playing first, in the mixer's order, and at most three.
    func testPlayingAppsComeFirstAndTheListStopsAtThree() {
        let apps = [app("Mail", playing: false), app("Music", playing: true), app("Zoom", playing: false),
                    app("Safari", playing: true), app("Notes", playing: false)]
        XCTAssertEqual(SoundMenuDetailApps.shown(apps).map(\.name), ["Music", "Safari", "Mail"])
        XCTAssertEqual(SoundMenuDetailApps.shown([]).count, 0)
    }
}
