import AVFoundation
import CoreMedia

/// Keeps one sound track of a recording in the format of its first sample.
///
/// A microphone that starts late or is replaced can deliver another sample rate or channel count than what the track
/// already holds. AVAssetWriter takes such a sample without an error, but the sound after it ends up at the wrong
/// time or is lost, so it is converted first. Sound with more than two channels, from an audio interface say, is mixed
/// to stereo from its first sample on. Used only on the writer's queue.
final class ScreenRecordingSoundFormat {
    private static let largestDrift = CMTime(value: 1, timescale: 20)
    private var trackFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var channelReader: AVAudioConverter?
    /// Where the last converted sample ends: a converter returns a few frames more or less than it was given.
    private var convertedEnd: CMTime?

    /// `sample` as the track takes it: itself, or converted. Nil when conversion left no sound for now.
    func matching(_ original: CMSampleBuffer) throws -> CMSampleBuffer? {
        guard let sample = try inTwoChannels(original) else { return nil }
        guard let description = sample.formatDescription else { throw CocoaError(.coderInvalidValue) }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        guard let trackFormat, format != trackFormat else {
            trackFormat = format
            (converter, convertedEnd) = (nil, nil)
            return sample
        }
        if converter?.inputFormat != format {
            guard let new = AVAudioConverter(from: format, to: trackFormat) else { throw CocoaError(.featureUnsupported) }
            // Without this a mono track takes only the left channel.
            new.downmix = true
            (converter, convertedEnd) = (new, nil)
        }
        guard let converter else { return nil }
        let time = sample.presentationTimeStamp
        // The converted sound got ahead of the capture's clock.
        if let convertedEnd, convertedEnd - time > Self.largestDrift { return nil }
        guard let converted = try Self.convert(sample, with: converter), converted.frameLength > 0 else { return nil }
        let start = convertedEnd.map { time - $0 > Self.largestDrift ? time : $0 } ?? time
        let result = try Self.sampleBuffer(converted, at: start)
        convertedEnd = start + result.duration
        return result
    }

    /// `sample` itself, or with every one of its many channels in both the left and the right one. Nothing says which
    /// input of an interface the voice is on, so all of them are added up, at full level as a mixer does.
    private func inTwoChannels(_ sample: CMSampleBuffer) throws -> CMSampleBuffer? {
        guard var description = sample.formatDescription?.audioStreamBasicDescription else { throw CocoaError(.coderInvalidValue) }
        let channels = description.mChannelsPerFrame
        guard channels > 2 else { return sample }
        // AVAudioFormat needs a layout for this many channels, and what the device says they are for doesn't matter here.
        guard let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels),
              let format = AVAudioFormat(streamDescription: &description, channelLayout: layout),
              let stereo = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2) else { throw CocoaError(.featureUnsupported) }
        if channelReader?.inputFormat != format {
            let separate = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, interleaved: false, channelLayout: layout)
            guard let new = AVAudioConverter(from: format, to: separate) else { throw CocoaError(.featureUnsupported) }
            channelReader = new
        }
        guard let channelReader, let separate = try Self.convert(sample, with: channelReader), separate.frameLength > 0,
              let inputs = separate.floatChannelData, let mixed = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: separate.frameLength),
              let outputs = mixed.floatChannelData else { return nil }
        mixed.frameLength = separate.frameLength
        for frame in 0..<Int(separate.frameLength) {
            let sum = (0..<Int(channels)).reduce(Float(0)) { $0 + inputs[$1][frame] }
            outputs[0][frame] = min(1, max(-1, sum))
            outputs[1][frame] = outputs[0][frame]
        }
        return try Self.sampleBuffer(mixed, at: sample.presentationTimeStamp)
    }

    private static func convert(_ sample: CMSampleBuffer, with converter: AVAudioConverter) throws -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(sample.numSamples)
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        guard let input = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: frames),
              let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat,
                                            frameCapacity: AVAudioFrameCount((Double(frames) * ratio).rounded(.up)) + 1_024) else { return nil }
        input.frameLength = frames
        try sample.copyPCMData(fromRange: 0..<Int(frames), into: input.mutableAudioBufferList)
        var error: NSError?
        // The converter asks for input only while `convert` runs, on this thread.
        nonisolated(unsafe) var next: AVAudioPCMBuffer? = input
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            defer { next = nil }
            inputStatus.pointee = next == nil ? .noDataNow : .haveData
            return next
        }
        guard status != .error else { throw error ?? CocoaError(.coderInvalidValue) }
        return output
    }

    private static func sampleBuffer(_ buffer: AVAudioPCMBuffer, at time: CMTime) throws -> CMSampleBuffer {
        let sample = try CMSampleBuffer(dataBuffer: nil, dataReady: false, formatDescription: buffer.format.formatDescription,
                                        numSamples: CMItemCount(buffer.frameLength), presentationTimeStamp: time, packetDescriptions: [],
                                        makeDataReadyHandler: { _ in noErr })
        try sample.setDataBuffer(fromAudioBufferList: buffer.audioBufferList)
        return sample
    }
}
