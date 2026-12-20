import AVFoundation
import Metal

/// Renders from a snapshot. No screen capture, audio device or wall clock
/// participates in the performance. Call with a dedicated renderer on a worker.
enum Movie {
    private static let width = 1600, height = 1000, fps = 30
    private static let rate = 48_000, samples = rate / fps

    static func write(score: Score, renderer: Renderer, to url: URL, duration: Double = 34,
                      progress: (Double) -> Bool) throws {
        guard score.valid, duration.isFinite, duration >= 1 / Double(fps), duration <= 3600 else {
            throw StudioError("Cannot render this performance.")
        }
        guard progress(0) else { throw CancellationError() }
        let frames = Int((duration * Double(fps)).rounded())
        let pending = url.deletingLastPathComponent()
            .appendingPathComponent(".vesper-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: pending) }
        let writer = try AVAssetWriter(outputURL: pending, fileType: .mp4)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAverageBitRateKey: 16_000_000,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: 2 * fps,
                AVVideoAllowFrameReorderingKey: false
            ] as [String: Any]
        ])
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 2,
            AVSampleRateKey: rate, AVEncoderBitRateKey: 192_000
        ])
        let buffers = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferMetalCompatibilityKey as String: true,
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
            ])
        for input in [video, audio] {
            guard writer.canAdd(input) else { throw StudioError("Cannot prepare the movie encoder.") }
            writer.add(input)
        }
        guard writer.startWriting() else { throw writer.error ?? StudioError("Cannot start the movie.") }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)

        var cache: CVMetalTextureCache?
        guard let pool = buffers.pixelBufferPool,
              CVMetalTextureCacheCreate(nil, nil, renderer.device, nil, &cache) == kCVReturnSuccess,
              let cache else { throw StudioError("Cannot create the movie's Metal surfaces.") }
        let track = try Track()
        // Offline encoders can each need more than a second of the other
        // track before they accept another buffer. Let either run ahead.
        // Two deterministic worlds use the same score and 90 Hz timebase.
        let scene = World(), music = World()
        music.onNote = { track.synth.note(degree: $0, kind: $1, pan: $2, strength: $3) }
        for world in [scene, music] {
            world.restore(score)
            world.score.muted = false
            world.advance(0)
            world.eclipse()
        }

        var imageIndex = 0, musicIndex = 0
        var lastProgress = DispatchTime.now().uptimeNanoseconds
        while imageIndex < frames || musicIndex < frames {
            let fraction = Double(imageIndex + musicIndex) / Double(2 * frames)
            guard progress(fraction) else { throw CancellationError() }
            guard writer.status == .writing else {
                throw writer.error ?? StudioError("Movie encoding stopped.")
            }
            let canDraw = imageIndex < frames && video.isReadyForMoreMediaData
            let canPlay = musicIndex < frames && audio.isReadyForMoreMediaData
            if !canDraw && !canPlay {
                if DispatchTime.now().uptimeNanoseconds - lastProgress > 15_000_000_000 {
                    throw StudioError("The movie encoder stopped responding.")
                }
                Thread.sleep(forTimeInterval: 0.002)
                continue
            }
            lastProgress = DispatchTime.now().uptimeNanoseconds
            try autoreleasepool {
                if canPlay {
                    let time = CMTime(value: Int64(musicIndex), timescale: CMTimeScale(fps))
                    track.step(world: music, index: musicIndex, frames: frames)
                    guard audio.append(try track.buffer(at: time)) else {
                        throw writer.error ?? StudioError("The movie encoder rejected the soundtrack.")
                    }
                    musicIndex += 1
                    if musicIndex == frames { audio.markAsFinished() }
                }
                guard canDraw else { return }
                var pixel: CVPixelBuffer?
                var backing: CVMetalTexture?
                let attrs = [kCVMetalTextureUsage: MTLTextureUsage.renderTarget.rawValue] as CFDictionary
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel) == kCVReturnSuccess,
                      let pixel,
                      CVMetalTextureCacheCreateTextureFromImage(nil, cache, pixel, attrs,
                          .bgra8Unorm, width, height, 0, &backing) == kCVReturnSuccess,
                      let backing, let surface = CVMetalTextureGetTexture(backing)
                else { throw StudioError("Cannot allocate a frame for the movie.") }

                let time = CMTime(value: Int64(imageIndex), timescale: CMTimeScale(fps))
                let command = try renderer.draw(scene.frame, mesh: scene.paint(), to: surface)
                scene.advance(1.0 / Double(fps))
                withExtendedLifetime(backing) { command.waitUntilCompleted() }
                guard command.status == .completed else {
                    throw command.error ?? StudioError("A movie frame could not be drawn.")
                }
                guard buffers.append(pixel, withPresentationTime: time) else {
                    throw writer.error ?? StudioError("The movie encoder rejected a frame.")
                }
                imageIndex += 1
                if imageIndex == frames { video.markAsFinished() }
            }
        }

        writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: CMTimeScale(fps)))
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        guard done.wait(timeout: .now() + 30) == .success, writer.status == .completed else {
            throw writer.error ?? StudioError("The movie could not be finalized.")
        }
        guard progress(1) else { throw CancellationError() }
        // Commit a complete file in one operation, preserving any earlier
        // export on cancellation, encoder failure or disk exhaustion.
        guard rename(pending.path, url.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    private final class Track {
        let synth = VesperSynth()
        private let pcm: AVAudioPCMBuffer

        init() throws {
            guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                sampleRate: Double(rate), channels: 2, interleaved: false),
                let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples))
            else { throw StudioError("Cannot initialize the movie soundtrack.") }
            pcm.frameLength = pcm.frameCapacity
            self.pcm = pcm
        }

        func step(world: World, index: Int, frames: Int) {
            let l = pcm.floatChannelData![0], r = pcm.floatChannelData![1]
            // Advance at the world's 90 Hz tick. Exact integer boundaries
            // give 533 + 533 + 534 = 1600 samples per frame with no drift.
            for part in 0..<3 {
                let a = samples * part / 3, b = samples * (part + 1) / 3
                synth.mix(night: world.frame.night, intensity: world.frame.energy, muted: false)
                synth.render(l + a, r + a, count: b - a)
                world.advance(1.0 / Double(fps * 3))
            }
            // Land softly even if a looping phrase is still sounding.
            let tail = min(frames * samples / 2, 2 * rate)
            let remain = (frames - index) * samples
            if remain - samples < tail {
                for i in 0..<samples {
                    let t = min(1, Float(remain - i - 1) / Float(tail))
                    let gain = t * t * (3 - 2 * t)
                    l[i] *= gain
                    r[i] *= gain
                }
            }
        }

        func buffer(at time: CMTime) throws -> CMSampleBuffer {
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(rate)),
                presentationTimeStamp: time, decodeTimeStamp: .invalid)
            var result: CMSampleBuffer?
            guard CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false,
                makeDataReadyCallback: nil, refcon: nil, formatDescription: pcm.format.formatDescription,
                sampleCount: samples, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &result) == noErr,
                let result,
                CMSampleBufferSetDataBufferFromAudioBufferList(result, blockBufferAllocator: nil,
                    blockBufferMemoryAllocator: nil, flags: 0, bufferList: pcm.audioBufferList) == noErr,
                CMSampleBufferSetDataReady(result) == noErr
            else { throw StudioError("Cannot prepare a soundtrack buffer.") }
            return result
        }
    }
}
