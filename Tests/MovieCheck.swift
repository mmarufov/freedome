// Run from the repository root. The optional argument sets the parent
// directory of an isolated test run. All files stay in that directory.
import AVFoundation
import Metal

@main
struct MovieCheck {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".context/tmp/audio")
        let run = root.appendingPathComponent("movie-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
        let shader = run.appendingPathComponent("Movie.metal")
        let text = try ["Shaders/Vesper.metal", "Shaders/Koi.metal"]
            .map { try String(contentsOfFile: $0, encoding: .utf8) }.joined(separator: "\n")
        try text.write(to: shader, atomically: true, encoding: .utf8)
        guard let device = MTLCreateSystemDefaultDevice() else { throw StudioError("Metal unavailable.") }
        let renderer = try Renderer(device: device, shaderURL: shader)

        let world = World()
        world.advance(0)
        for i in 0..<3 {
            world.begin(V(20, 210 + 150 * Float(i)))
            world.drag(V(770, 760 - 130 * Float(i)))
            world.end(V(1440, 260 + 180 * Float(i)))
            world.advance(0.68)
        }
        precondition(world.score.parts.count == 3)
        world.score.muted = true

        let url = run.appendingPathComponent("performance.mp4")
        let original = Data("Existing keepsake".utf8)
        try original.write(to: url)
        do {
            try Movie.write(score: world.score, renderer: renderer, to: url, duration: 2) { $0 < 0.12 }
            fatalError("Cancellation was ignored.")
        } catch is CancellationError {
            let after = try Data(contentsOf: url)
            let files = try FileManager.default.contentsOfDirectory(atPath: run.path)
            precondition(original == after && files.count == 2)
            print("Cancellation preserved existing file and removed staging file.")
        }

        var prior = 0.0
        let start = DispatchTime.now().uptimeNanoseconds
        try Movie.write(score: world.score, renderer: renderer, to: url) { p in
            precondition(p >= prior && p <= 1)
            prior = p
            return true
        }
        precondition(prior == 1 && world.score.muted)
        let time = Double(DispatchTime.now().uptimeNanoseconds - start) * 1e-9
        let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize!
        print("Exported \(bytes) bytes in \(String(format: "%.3f", time)) seconds.")

        let asset = AVURLAsset(url: url)
        let videos = try await asset.loadTracks(withMediaType: .video)
        let audios = try await asset.loadTracks(withMediaType: .audio)
        precondition(videos.count == 1 && audios.count == 1)
        let video = videos[0], audio = audios[0]
        for track in [video, audio] {
            let range = try await track.load(.timeRange)
            precondition(range.start == .zero && abs(range.duration.seconds - 34) < 0.001)
        }
        let size = try await video.load(.naturalSize)
        let fps = try await video.load(.nominalFrameRate)
        let videoFormats = try await video.load(.formatDescriptions)
        let audioFormats = try await audio.load(.formatDescriptions)
        precondition(size.width == 1600 && size.height == 1000 && fps == 30)
        precondition(CMFormatDescriptionGetMediaSubType(videoFormats[0]) == kCMVideoCodecType_H264)
        let desc = CMAudioFormatDescriptionGetStreamBasicDescription(audioFormats[0])!.pointee
        precondition(desc.mSampleRate == 48_000 && desc.mChannelsPerFrame == 2)
        precondition(desc.mFormatID == kAudioFormatMPEG4AAC)
        print("Both tracks start at zero and last 34 seconds. H.264 1600x1000 at 30 fps, AAC stereo 48 kHz.")

        // Check all compressed video timestamps and decode the full AAC
        // track. The supplied muted score must still produce audible media.
        let reader = try AVAssetReader(asset: asset)
        let pictures = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        let sound = AVAssetReaderTrackOutput(track: audio, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(pictures)
        reader.add(sound)
        guard reader.startReading() else { throw reader.error ?? StudioError("Cannot decode movie.") }
        var frames = 0, samples = 0
        var energy = 0.0, peak: Float = 0
        while let frame = pictures.copyNextSampleBuffer() {
            // Core Media also emits zero-sample edit-list boundary markers.
            guard CMSampleBufferGetNumSamples(frame) > 0 else { continue }
            precondition(CMSampleBufferGetNumSamples(frame) == 1)
            let expected = CMTime(value: Int64(frames), timescale: 30)
            precondition(CMSampleBufferGetPresentationTimeStamp(frame) == expected)
            frames += 1
        }
        while let packet = sound.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(packet) > 0 else { continue }
            let buffer = CMSampleBufferGetDataBuffer(packet)!
            let n = CMBlockBufferGetDataLength(buffer)
            var values = [Float](repeating: 0, count: n / MemoryLayout<Float>.size)
            let err = values.withUnsafeMutableBytes { dest in
                CMBlockBufferCopyDataBytes(buffer, atOffset: 0, dataLength: n, destination: dest.baseAddress!)
            }
            precondition(err == noErr)
            for sample in values {
                peak = max(peak, abs(sample))
                energy += Double(sample) * Double(sample)
            }
            samples += values.count
        }
        let rms = sqrt(energy / Double(samples))
        precondition(reader.status == .completed && frames == 1020)
        precondition(abs(samples / 2 - 34 * 48_000) <= 1024)
        precondition(rms > 0.01 && rms < 0.3 && peak < 1)
        print("\(frames) video timestamps, \(samples / 2) decoded stereo samples, RMS \(rms), peak \(peak).")

        let images = AVAssetImageGenerator(asset: asset)
        images.maximumSize = CGSize(width: 160, height: 100)
        var rasters = Set<Data>()
        for second in [1, 14, 33] {
            let (image, _) = try await images.image(at: CMTime(value: Int64(second), timescale: 1))
            let data = image.dataProvider!.data! as Data
            precondition(Set(data).count > 64)
            rasters.insert(data)
        }
        precondition(rasters.count == 3)
        print("Decoded three distinct images. PASS\n\(url.path)")
    }
}
