import Foundation
import AVFoundation
import CoreMedia
import Darwin

@main
struct AudioBufferConverterTestsRunner {
    private static func check(_ condition: Bool, _ message: String) {
        guard condition else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    static func main() {
        print("🧪 Running AudioBufferConverter Automated Test Suite...")

        test48kHzStereoTo16kHzMono()
        testStereoRightChannelOnlyDownmix()
        testInt16RMSAndConversion()
        testCMSampleBufferFastPathDeepCopyLifetimeSafety()
        testPlanarMultiChannelCMSampleBufferConversion()
        testEmptyBufferReturnsNil()

        print("✅ All AudioBufferConverter tests passed successfully!")
    }

    private static func test48kHzStereoTo16kHzMono() {
        let converter = AudioBufferConverter()
        let srcFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48000,
            channels: 2,
            interleaved: false
        )!
        let frameCount: AVAudioFrameCount = 4800 // 100ms
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: frameCount),
              let channels = pcmBuffer.floatChannelData else {
            check(false, "Failed to allocate 48kHz stereo PCM buffer")
            return
        }
        pcmBuffer.frameLength = frameCount

        for i in 0..<Int(frameCount) {
            let sample = sin(2.0 * Float.pi * 440.0 * Float(i) / 48000.0) * 0.5
            channels[0][i] = sample
            channels[1][i] = sample
        }

        guard let (converted, level) = converter.convertPCM(inputPCM: pcmBuffer) else {
            check(false, "Failed to convert 48kHz stereo PCM buffer")
            return
        }

        check(converted.format.sampleRate == 16000.0, "Sample rate must be 16kHz")
        check(converted.format.channelCount == 1, "Channel count must be mono (1)")
        check(converted.format.commonFormat == .pcmFormatFloat32, "Common format must be Float32")
        check(converted.frameLength > 1200 && converted.frameLength <= 1650, "Expected ~1600 converted frames")
        check(level > 0.1, "RMS audio level must detect active tone")
    }

    private static func testStereoRightChannelOnlyDownmix() {
        let converter = AudioBufferConverter()
        let srcFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48000,
            channels: 2,
            interleaved: false
        )!
        let frameCount: AVAudioFrameCount = 4800
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: frameCount),
              let channels = pcmBuffer.floatChannelData else {
            check(false, "Failed to allocate stereo downmix PCM buffer")
            return
        }
        pcmBuffer.frameLength = frameCount

        // Left channel completely silent; Right channel carries 440Hz tone
        for i in 0..<Int(frameCount) {
            channels[0][i] = 0.0
            channels[1][i] = sin(2.0 * Float.pi * 440.0 * Float(i) / 48000.0) * 0.8
        }

        guard let (converted, level) = converter.convertPCM(inputPCM: pcmBuffer),
              let outSamples = converted.floatChannelData?[0] else {
            check(false, "Failed to convert right-only stereo buffer")
            return
        }

        var peak: Float = 0.0
        for i in 0..<Int(converted.frameLength) {
            peak = max(peak, abs(outSamples[i]))
        }

        check(level > 0.1, "RMS level must include non-zero right channel (got \(level))")
        check(peak > 0.2, "Stereo->mono converter must downmix Right channel instead of dropping it (peak=\(peak))")
    }

    private static func testInt16RMSAndConversion() {
        let converter = AudioBufferConverter()
        let int16Format = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 48000,
            channels: 1,
            interleaved: true
        )!
        let frameCount: AVAudioFrameCount = 4800
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: int16Format, frameCapacity: frameCount),
              let channel = pcmBuffer.int16ChannelData?[0] else {
            check(false, "Failed to allocate Int16 PCM buffer")
            return
        }
        pcmBuffer.frameLength = frameCount

        for i in 0..<Int(frameCount) {
            let normalized = sin(2.0 * Float.pi * 440.0 * Float(i) / 48000.0) * 0.5
            channel[i] = Int16(normalized * 32767.0)
        }

        guard let (converted, level) = converter.convertPCM(inputPCM: pcmBuffer),
              let outSamples = converted.floatChannelData?[0] else {
            check(false, "Failed to convert Int16 PCM buffer")
            return
        }

        var peak: Float = 0.0
        for i in 0..<Int(converted.frameLength) {
            peak = max(peak, abs(outSamples[i]))
        }

        check(converted.format.commonFormat == .pcmFormatFloat32, "Converted Int16 buffer must be Float32")
        check(converted.format.sampleRate == 16000.0, "Converted Int16 buffer must be 16kHz")
        check(converted.format.channelCount == 1, "Converted Int16 buffer must be mono")
        check(level > 0.2, "Int16 RMS calculation must be > 0.2 (got \(level))")
        check(peak > 0.2, "Converted Int16 output samples must preserve waveform amplitude (peak=\(peak))")
    }

    private static func testCMSampleBufferFastPathDeepCopyLifetimeSafety() {
        let converter = AudioBufferConverter()
        let frameCount = 1600 // 100ms at 16kHz mono Float32 (exact targetFormat fast-path!)
        let totalBytes = frameCount * MemoryLayout<Float>.size
        let rawFloats = UnsafeMutablePointer<Float>.allocate(capacity: frameCount)

        for i in 0..<frameCount {
            rawFloats[i] = sin(2.0 * Float.pi * 440.0 * Float(i) / 16000.0) * 0.6
        }

        var convertedResult: (buffer: AVAudioPCMBuffer, level: Float)?
        do {
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 16000,
                channels: 1,
                interleaved: false
            )!
            var blockBuffer: CMBlockBuffer?
            let bbStatus = CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: UnsafeMutableRawPointer(rawFloats),
                blockLength: totalBytes,
                blockAllocator: kCFAllocatorNull,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: totalBytes,
                flags: 0,
                blockBufferOut: &blockBuffer
            )
            check(bbStatus == kCMBlockBufferNoErr && blockBuffer != nil, "Create mono CMBlockBuffer")

            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 16000),
                presentationTimeStamp: .zero,
                decodeTimeStamp: .invalid
            )
            var sampleSize = MemoryLayout<Float>.size
            var sampleBuffer: CMSampleBuffer?
            let sbStatus = CMSampleBufferCreateReady(
                allocator: kCFAllocatorDefault,
                dataBuffer: blockBuffer,
                formatDescription: format.formatDescription,
                sampleCount: frameCount,
                sampleTimingEntryCount: 1,
                sampleTimingArray: &timing,
                sampleSizeEntryCount: 1,
                sampleSizeArray: &sampleSize,
                sampleBufferOut: &sampleBuffer
            )
            check(sbStatus == noErr && sampleBuffer != nil, "Create 16kHz mono CMSampleBuffer")
            if let sampleBuffer {
                convertedResult = converter.convert(sampleBuffer: sampleBuffer)
            }
        }

        // Poison and free the original CMBlockBuffer backing memory before reading converted samples!
        for i in 0..<frameCount {
            rawFloats[i] = -999.0
        }
        rawFloats.deallocate()

        guard let (converted, level) = convertedResult,
              let outSamples = converted.floatChannelData?[0] else {
            check(false, "16kHz mono CMSampleBuffer conversion returned nil")
            return
        }

        check(Int(converted.frameLength) == frameCount, "Expected \(frameCount) frames from 16kHz mono CMSampleBuffer")
        check(level > 0.2, "Expected active RMS level from 16kHz mono CMSampleBuffer")

        for i in 0..<frameCount {
            let expected = sin(2.0 * Float.pi * 440.0 * Float(i) / 16000.0) * 0.6
            check(abs(outSamples[i] - expected) < 1e-5, "Deep-copied sample[\(i)] corrupted after CMBlockBuffer release")
        }
    }

    private static func testPlanarMultiChannelCMSampleBufferConversion() {
        let converter = AudioBufferConverter()
        let frameCount = 4800 // 100ms at 48kHz, 2 planar channels
        let totalFloats = frameCount * 2
        let totalBytes = totalFloats * MemoryLayout<Float>.size
        let rawFloats = UnsafeMutablePointer<Float>.allocate(capacity: totalFloats)

        // Planar layout: [L0..L4799, R0..R4799] with signal on Right channel only
        for i in 0..<frameCount {
            rawFloats[i] = 0.0
            rawFloats[frameCount + i] = sin(2.0 * Float.pi * 440.0 * Float(i) / 48000.0) * 0.7
        }

        var convertedResult: (buffer: AVAudioPCMBuffer, level: Float)?
        do {
            let planarStereo = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 48000,
                channels: 2,
                interleaved: false
            )!
            var blockBuffer: CMBlockBuffer?
            let bbStatus = CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: UnsafeMutableRawPointer(rawFloats),
                blockLength: totalBytes,
                blockAllocator: kCFAllocatorNull,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: totalBytes,
                flags: 0,
                blockBufferOut: &blockBuffer
            )
            check(bbStatus == kCMBlockBufferNoErr && blockBuffer != nil, "Create planar stereo CMBlockBuffer")

            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 48000),
                presentationTimeStamp: .zero,
                decodeTimeStamp: .invalid
            )
            var sampleBuffer: CMSampleBuffer?
            let sbStatus = CMSampleBufferCreateReady(
                allocator: kCFAllocatorDefault,
                dataBuffer: blockBuffer,
                formatDescription: planarStereo.formatDescription,
                sampleCount: frameCount,
                sampleTimingEntryCount: 1,
                sampleTimingArray: &timing,
                sampleSizeEntryCount: 0,
                sampleSizeArray: nil,
                sampleBufferOut: &sampleBuffer
            )
            check(sbStatus == noErr && sampleBuffer != nil, "Create planar stereo CMSampleBuffer")
            if let sampleBuffer {
                convertedResult = converter.convert(sampleBuffer: sampleBuffer)
            }
        }

        for i in 0..<totalFloats {
            rawFloats[i] = -999.0
        }
        rawFloats.deallocate()

        guard let (converted, level) = convertedResult,
              let outSamples = converted.floatChannelData?[0] else {
            check(false, "Planar 2-channel CMSampleBuffer conversion failed")
            return
        }

        var peak: Float = 0.0
        for i in 0..<Int(converted.frameLength) {
            peak = max(peak, abs(outSamples[i]))
        }

        check(converted.format.sampleRate == 16000.0, "Planar stereo CMSampleBuffer must convert to 16kHz")
        check(converted.format.channelCount == 1, "Planar stereo CMSampleBuffer must convert to mono")
        check(level > 0.1, "Planar stereo CMSampleBuffer RMS must be > 0.1")
        check(peak > 0.15, "Planar stereo CMSampleBuffer must preserve downmixed Right channel (peak=\(peak))")
    }

    private static func testEmptyBufferReturnsNil() {
        let converter = AudioBufferConverter()
        let srcFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48000,
            channels: 2,
            interleaved: false
        )!
        guard let emptyBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: 128) else {
            check(false, "Allocate empty PCM buffer")
            return
        }
        emptyBuffer.frameLength = 0
        check(converter.convertPCM(inputPCM: emptyBuffer) == nil, "Zero-frame buffer must return nil")
    }
}
