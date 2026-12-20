// Build with -D AUDIO_CHECK. Exercise the offline AVAudioEngine graph and the movie DSP.
// An optional file argument writes the 24-second density sweep as stereo WAV.
import AVFoundation
import Foundation

private let rate = 48_000
private let block = 256

private func db(_ x: Double) -> Double { 20 * log10(max(1e-9, x)) }
private func number(_ x: Double) -> String { String(format: "%.3f", x) }

private struct Samples {
    var left = [Float](), right = [Float]()
    var times = [Double]()

    var duration: Double { Double(left.count) / Double(rate) }

    func rms(_ values: [Float], from: Double, to: Double) -> Double {
        let start = Int(from * Double(rate)), end = Int(to * Double(rate))
        let energy = values[start..<end].reduce(0.0) { $0 + Double($1) * Double($1) }
        return sqrt(energy / Double(end - start))
    }

    var power: Double {
        sqrt(0.5 * (pow(rms(left, from: 0, to: duration), 2) +
                    pow(rms(right, from: 0, to: duration), 2)))
    }

    var peak: Double {
        Double(max(left.lazy.map(abs).max()!, right.lazy.map(abs).max()!))
    }

    func amplitude(_ hz: Double, from: Double = 0.35, to: Double = 0.80) -> Double {
        // A Hann window limits leakage from adjacent tones and the wind.
        let start = Int(from * Double(rate)), end = Int(to * Double(rate))
        var cosine = 0.0, sine = 0.0
        let w = 2 * Double.pi * hz / Double(rate)
        for i in start..<end {
            let sample = Double(left[i] + right[i]) * 0.5
            let x = Double(i - start) / Double(end - start)
            let weight = 1 - cos(2 * Double.pi * x)
            cosine += weight * sample * cos(w * Double(i))
            sine += weight * sample * sin(w * Double(i))
        }
        return 2 * hypot(cosine, sine) / Double(end - start)
    }

    func report(_ title: String) {
        precondition(left.count == right.count && !left.isEmpty)
        precondition(left.allSatisfy(\.isFinite) && right.allSatisfy(\.isFinite))
        precondition(peak < 0.852)
        let sorted = times.sorted()
        func pct(_ fraction: Double) -> String {
            number(sorted[Int(Double(sorted.count - 1) * fraction)])
        }
        let total = times.reduce(0, +) * 0.000001
        print("\(title)  \(left.count) frames, RMS \(number(db(power))) dBFS, peak \(number(peak)), times µs p50/p95/p99/max \(pct(0.5))/\(pct(0.95))/\(pct(0.99))/\(pct(1)), \(number(duration / total))x")
    }
}

private func render(seconds: Int, file: URL? = nil,
                    before: (Sound, Int) -> Void) throws -> Samples {
    let sound = Sound()
    let engine = try sound.configureOffline()
    precondition(engine.isInManualRenderingMode && engine.manualRenderingMode == .offline)
    try sound.start()
    defer { sound.stop() }
    let format = engine.manualRenderingFormat
    precondition(format.sampleRate == 48_000 && format.channelCount == 2)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block))!
    var settings = format.settings
    settings[AVLinearPCMIsNonInterleaved] = false
    let output = try file.map { try AVAudioFile(forWriting: $0, settings: settings) }
    var samples = Samples()
    for frame in stride(from: 0, to: seconds * rate, by: block) {
        before(sound, frame)
        let count = min(block, seconds * rate - frame)
        let start = DispatchTime.now().uptimeNanoseconds
        let status = try engine.renderOffline(AVAudioFrameCount(count), to: buffer)
        let ns = DispatchTime.now().uptimeNanoseconds - start
        precondition(status == .success && buffer.frameLength == count)
        samples.times.append(Double(ns) / 1_000)
        samples.left += UnsafeBufferPointer(start: buffer.floatChannelData![0], count: count)
        samples.right += UnsafeBufferPointer(start: buffer.floatChannelData![1], count: count)
        try output?.write(from: buffer)
    }
    return samples
}

@main
struct SoundCheck {
    static func main() throws {
        print("48 kHz stereo, 256 frames per call (\(number(Double(block) * 1e6 / Double(rate))) µs)")
        let day = try render(seconds: 4) { sound, _ in
            sound.mix(night: 0, intensity: 0, muted: false)
        }
        day.report("Day")
        precondition((0.003...0.035).contains(day.power))
        let night = try render(seconds: 4) { sound, _ in
            sound.mix(night: 1, intensity: 1, muted: false)
        }
        night.report("Night")
        precondition(night.amplitude(61.74, from: 1, to: 4) > 3 * day.amplitude(61.74, from: 1, to: 4))
        precondition(day.amplitude(73.42, from: 1, to: 4) > 3 * night.amplitude(73.42, from: 1, to: 4))

        for kind in 0...4 {
            let pan: Float = kind % 2 == 0 ? -1 : 1
            let single = try render(seconds: 2) { sound, frame in
                if frame == 38 * block {
                    sound.note(degree: 8, kind: kind, pan: pan, strength: 0.85)
                }
            }
            single.report("Voice \(kind)")
            let left = single.rms(single.left, from: 0.21, to: 0.40)
            let right = single.rms(single.right, from: 0.21, to: 0.40)
            let a = single.amplitude(440)
            print("  A4 \(number(db(a))) dBFS, L/R \(number(db(left / right))) dB")
            precondition(a > 0.006 && a > 2 * max(single.amplitude(425), single.amplitude(455)))
            precondition(pan < 0 ? left > 2 * right : right > 2 * left)
        }

        // The film uses the same DSP directly without a device. Verify
        // its tuning against MIDI and compare a full second to the graph.
        var quietest = 1.0
        for kind in 0...4 {
            for degree in 0...14 {
                let synth = VesperSynth()
                synth.note(degree: degree, kind: kind, pan: 0, strength: 0.9)
                var l = [Float](repeating: 0, count: rate), r = l
                synth.render(&l, &r, count: rate)
                let clip = Samples(left: l, right: r)
                let midi = [50, 52, 54, 57, 59][degree % 5] + (degree / 5) * 12
                let hz = 440 * exp2(Double(midi - 69) / 12)
                let level = clip.amplitude(hz, from: 0.12, to: 0.47)
                quietest = min(level, quietest)
                precondition(level > 0.005)
                if kind == 2 && degree == 6 {
                    let graph = try render(seconds: 1) { sound, frame in
                        if frame == 0 {
                            sound.note(degree: degree, kind: kind, pan: 0, strength: 0.9)
                        }
                    }
                    precondition(zip(graph.left, l).allSatisfy { abs($0 - $1) < 0.00001 })
                    precondition(zip(graph.right, r).allSatisfy { abs($0 - $1) < 0.00001 })
                }
            }
        }
        print("75 expected fundamentals, minimum \(number(db(quietest))) dBFS. Movie/engine parity passed.")

        let muted = try render(seconds: 3) { sound, frame in
            sound.mix(night: 0, intensity: 1, muted: (rate..<(2 * rate)).contains(frame))
            if frame % (block * 31) == 0 { sound.note(degree: 5, kind: 0, pan: 0, strength: 1) }
        }
        muted.report("Fade")
        for channel in [muted.left, muted.right] {
            precondition(channel[(rate + 2048)..<(2 * rate)].allSatisfy { $0 == 0 })
            precondition(muted.rms(channel, from: 2.3, to: 3) > 0.015)
        }

        let file = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0) }
        var onset = 0.45, note = 0
        let sweep = try render(seconds: 24, file: file) { sound, frame in
            let t = Double(frame) / Double(rate)
            let darkness = max(0, min(1, (t - 4) / 7, (22 - t) / 4))
            sound.mix(night: Float(darkness), intensity: Float(darkness), muted: false)
            if t >= onset && t < 20 {
                let degree = [3, 5, 7, 8, 10, 13, 11, 9, 14, 8, 6, 5, 4, 2, 1, 0][note % 16]
                sound.note(degree: degree, kind: (note / 4) % 5, pan: Float(sin(t * 1.26)),
                           strength: 0.76 - 0.10 * Float(note % 3))
                note += 1
                onset += (60.0 / 84) / (t < 6 ? 1.0 : t < 11 ? 2.0 : t < 16 ? 4.0 : 8.0)
            }
        }
        sweep.report("Sweep (\(note) strikes)")
        precondition((0.02...0.17).contains(sweep.power) && sweep.peak < 0.78)

        let stress = try render(seconds: 7) { sound, frame in
            sound.mix(night: 1, intensity: 1, muted: false)
            for i in 0..<64 {
                sound.note(degree: i % 15, kind: i % 5, pan: 0, strength: 1)
            }
            sound.note(degree: Int.max, kind: Int.min, pan: .infinity, strength: .nan)
        }
        stress.report("Saturation (64 attempts per block)")
        precondition(stress.power < 0.4)
        print("PASS")
    }
}
