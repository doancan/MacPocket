import AVFoundation
import XCTest
@testable import MacPocketApp

/// The macOS 26 connection path, exercised directly: on that system a refused connection must come back as an
/// error, not as the uncatchable exception `connect(_:to:format:)` raises.
final class AudioEngineConnectionTests: XCTestCase {
    private func standardStereo() throws -> AVAudioFormat {
        try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
    }

    /// Offline manual rendering before the mixer exists, so the engine never needs an audio device (CI has none).
    private func offlineEngine() throws -> AVAudioEngine {
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline, format: try standardStereo(), maximumFrameCount: 512)
        return engine
    }

    private func silentSource(_ format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, _, _ in noErr }
    }

    func testAttachedNodeWithStandardFormatConnects() throws {
        let engine = try offlineEngine()
        let format = try standardStereo()
        let source = silentSource(format)
        engine.attach(source)

        try engine.connectCheckingFirst(source, to: engine.mainMixerNode, format: format)

        XCTAssertEqual(engine.outputConnectionPoints(for: source, outputBus: 0).first?.node, engine.mainMixerNode)
    }

    func testDetachedNodeIsAnError() throws {
        let engine = try offlineEngine()
        let format = try standardStereo()
        let source = silentSource(format)

        XCTAssertThrowsError(try engine.connectCheckingFirst(source, to: engine.mainMixerNode, format: format)) { error in
            XCTAssertEqual((error as NSError).code, Int(kAudioUnitErr_InvalidElement))
        }
    }

    func testInterleavedFormatIsAnError() throws {
        let engine = try offlineEngine()
        let interleaved = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 2, interleaved: true))
        let source = silentSource(try standardStereo())
        engine.attach(source)

        XCTAssertThrowsError(try engine.connectCheckingFirst(source, to: engine.mainMixerNode, format: interleaved)) { error in
            XCTAssertEqual((error as NSError).code, Int(kAudioUnitErr_FormatNotSupported))
        }
    }
}
