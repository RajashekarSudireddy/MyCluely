import Foundation
import AVFoundation
import CoreMedia

public final class AudioBufferConverter {
    private let targetFormat: AVAudioFormat
    private var converter: AVAudioConverter?
    private var lastInputFormat: AVAudioFormat?

    public init() {
        // Standard speech recognition format: 16 kHz, 1 channel (mono), Float32
        self.targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16000,
            channels: 1,
            interleaved: false
        )!
    }

    public func reset() {
        converter?.reset()
    }

    public func convert(sampleBuffer: CMSampleBuffer) -> (buffer: AVAudioPCMBuffer, level: Float)? {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return nil
        }

        guard asbd.pointee.mFormatID == kAudioFormatLinearPCM,
              let inputFormat = AVAudioFormat(streamDescription: asbd) else {
            return nil
        }

        let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frameCount > 0 else { return nil }

        let bytesPerFrame = Int(asbd.pointee.mBytesPerFrame)
        guard bytesPerFrame > 0 else { return nil }

        var bufferListSizeNeeded = 0
        let sizeStatus = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &bufferListSizeNeeded,
            bufferListOut: nil,
            bufferListSize: 0,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: nil
        )
        guard (sizeStatus == noErr || sizeStatus == kCMSampleBufferError_ArrayTooSmall),
              bufferListSizeNeeded >= MemoryLayout<AudioBufferList>.size else {
            return nil
        }

        guard let ownedInputPCM = AVAudioPCMBuffer(
            pcmFormat: inputFormat,
            frameCapacity: AVAudioFrameCount(frameCount)
        ) else {
            return nil
        }
        ownedInputPCM.frameLength = AVAudioFrameCount(frameCount)

        let copiedSuccessfully: Bool = {
            let rawBufferList = UnsafeMutableRawPointer.allocate(
                byteCount: bufferListSizeNeeded,
                alignment: MemoryLayout<AudioBufferList>.alignment
            )
            defer { rawBufferList.deallocate() }
            rawBufferList.initializeMemory(as: UInt8.self, repeating: 0, count: bufferListSizeNeeded)
            let audioBufferListPtr = rawBufferList.bindMemory(to: AudioBufferList.self, capacity: 1)

            var blockBuffer: CMBlockBuffer?
            let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
                sampleBuffer,
                bufferListSizeNeededOut: nil,
                bufferListOut: audioBufferListPtr,
                bufferListSize: bufferListSizeNeeded,
                blockBufferAllocator: nil,
                blockBufferMemoryAllocator: nil,
                flags: 0,
                blockBufferOut: &blockBuffer
            )
            guard status == noErr, let retainedBlock = blockBuffer else {
                return false
            }

            return withExtendedLifetime(retainedBlock) {
                guard let buffersOffset = MemoryLayout<AudioBufferList>.offset(of: \.mBuffers) else {
                    return false
                }
                let srcCount = Int(audioBufferListPtr.pointee.mNumberBuffers)
                guard srcCount > 0,
                      buffersOffset + srcCount * MemoryLayout<AudioBuffer>.stride <= bufferListSizeNeeded else {
                    return false
                }

                let dstListPtr = ownedInputPCM.mutableAudioBufferList
                let dstCount = Int(dstListPtr.pointee.mNumberBuffers)
                guard srcCount == dstCount else { return false }

                let srcBuffers = UnsafeBufferPointer(
                    start: rawBufferList.advanced(by: buffersOffset).assumingMemoryBound(to: AudioBuffer.self),
                    count: srcCount
                )
                let dstBuffers = UnsafeMutableBufferPointer(
                    start: UnsafeMutableRawPointer(dstListPtr)
                        .advanced(by: buffersOffset)
                        .assumingMemoryBound(to: AudioBuffer.self),
                    count: dstCount
                )

                let expectedByteCount = frameCount * bytesPerFrame
                for index in 0..<srcCount {
                    let src = srcBuffers[index]
                    let dst = dstBuffers[index]
                    guard let srcData = src.mData,
                          let dstData = dst.mData,
                          Int(src.mDataByteSize) >= expectedByteCount,
                          Int(dst.mDataByteSize) >= expectedByteCount else {
                        return false
                    }
                    memcpy(dstData, srcData, expectedByteCount)
                    dstBuffers[index].mDataByteSize = UInt32(expectedByteCount)
                }
                return true
            }
        }()

        guard copiedSuccessfully else { return nil }
        return convertPCM(inputPCM: ownedInputPCM)
    }

    public func convertPCM(inputPCM: AVAudioPCMBuffer) -> (buffer: AVAudioPCMBuffer, level: Float)? {
        let frameCount = inputPCM.frameLength
        guard frameCount > 0 else { return nil }

        let inputFormat = inputPCM.format
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            return nil
        }

        let rms = Self.calculateRMS(for: inputPCM)

        if inputFormat == targetFormat {
            guard let srcSamples = inputPCM.floatChannelData?[0],
                  let copyPCM = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: frameCount),
                  let dstSamples = copyPCM.floatChannelData?[0] else {
                return nil
            }
            copyPCM.frameLength = frameCount
            memcpy(dstSamples, srcSamples, Int(frameCount) * MemoryLayout<Float>.size)
            return (copyPCM, rms)
        }

        if converter == nil || lastInputFormat != inputFormat {
            let newConverter = AVAudioConverter(from: inputFormat, to: targetFormat)
            if inputFormat.channelCount > targetFormat.channelCount {
                newConverter?.downmix = true
            }
            converter = newConverter
            lastInputFormat = inputFormat
        }

        guard let converter = converter else { return nil }

        let ratio = targetFormat.sampleRate / inputFormat.sampleRate
        guard ratio.isFinite, ratio > 0 else { return nil }

        let targetCapacity = max(1, AVAudioFrameCount(ceil(Double(frameCount) * ratio) + 16))
        guard let outputPCM = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: targetCapacity) else {
            return nil
        }

        var error: NSError?
        var inputProvided = false
        let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
            if !inputProvided {
                inputProvided = true
                outStatus.pointee = .haveData
                return inputPCM
            } else {
                outStatus.pointee = .noDataNow
                return nil
            }
        }

        let convStatus = converter.convert(to: outputPCM, error: &error, withInputFrom: inputBlock)
        if convStatus == .error || error != nil || outputPCM.frameLength == 0 {
            return nil
        }

        return (outputPCM, rms)
    }

    private static func calculateRMS(for buffer: AVAudioPCMBuffer) -> Float {
        let frameCount = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        guard frameCount > 0, channelCount > 0 else { return 0.0 }

        var sum: Float = 0.0
        var sampleCount = 0

        switch buffer.format.commonFormat {
        case .pcmFormatFloat32:
            guard let channels = buffer.floatChannelData else { return 0.0 }
            if buffer.format.isInterleaved {
                let totalSamples = frameCount * channelCount
                let strideStep = max(1, totalSamples / 200)
                let data = channels[0]
                for i in stride(from: 0, to: totalSamples, by: strideStep) {
                    let val = data[i]
                    if val.isFinite {
                        sum += val * val
                        sampleCount += 1
                    }
                }
            } else {
                let strideStep = max(1, frameCount / 100)
                for i in stride(from: 0, to: frameCount, by: strideStep) {
                    for ch in 0..<channelCount {
                        let val = channels[ch][i]
                        if val.isFinite {
                            sum += val * val
                            sampleCount += 1
                        }
                    }
                }
            }

        case .pcmFormatInt16:
            guard let channels = buffer.int16ChannelData else { return 0.0 }
            let scale: Float = 1.0 / 32768.0
            if buffer.format.isInterleaved {
                let totalSamples = frameCount * channelCount
                let strideStep = max(1, totalSamples / 200)
                let data = channels[0]
                for i in stride(from: 0, to: totalSamples, by: strideStep) {
                    let val = Float(data[i]) * scale
                    sum += val * val
                    sampleCount += 1
                }
            } else {
                let strideStep = max(1, frameCount / 100)
                for i in stride(from: 0, to: frameCount, by: strideStep) {
                    for ch in 0..<channelCount {
                        let val = Float(channels[ch][i]) * scale
                        sum += val * val
                        sampleCount += 1
                    }
                }
            }

        case .pcmFormatInt32:
            guard let channels = buffer.int32ChannelData else { return 0.0 }
            let scale: Float = 1.0 / 2147483648.0
            if buffer.format.isInterleaved {
                let totalSamples = frameCount * channelCount
                let strideStep = max(1, totalSamples / 200)
                let data = channels[0]
                for i in stride(from: 0, to: totalSamples, by: strideStep) {
                    let val = Float(data[i]) * scale
                    sum += val * val
                    sampleCount += 1
                }
            } else {
                let strideStep = max(1, frameCount / 100)
                for i in stride(from: 0, to: frameCount, by: strideStep) {
                    for ch in 0..<channelCount {
                        let val = Float(channels[ch][i]) * scale
                        sum += val * val
                        sampleCount += 1
                    }
                }
            }

        default:
            return 0.0
        }

        guard sampleCount > 0 else { return 0.0 }
        return min(1.0, sqrt(sum / Float(sampleCount)) * 5.0)
    }
}
