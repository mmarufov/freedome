// Vesper's instrument. No samples, MIDI devices, microphone or plug-ins.
// All public controls are sent by the main thread. The render thread only
// touches its own synthesis state and the atomic handoff in SoundInput.
import AVFoundation
import Synchronization
import simd

private let audioRate: Float = 48_000
private typealias Stereo = SIMD2<Float>
private typealias Octet = SIMD8<Float>

final class Sound: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let synth = VesperSynth()
    private var observer: NSObjectProtocol?
    private var wantsAudio = false
    private var revision = 0

    init() {
        let format = AVAudioFormat(standardFormatWithSampleRate: Double(audioRate), channels: 2)!
        let source = AVAudioSourceNode(format: format) { [synth] _, _, frames, output in
            let channels = UnsafeMutableAudioBufferListPointer(output)
            guard channels.count == 2, let l = channels[0].mData, let r = channels[1].mData else {
                return kAudio_ParamError
            }
            synth.render(l.assumingMemoryBound(to: Float.self),
                         r.assumingMemoryBound(to: Float.self), count: Int(frames))
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        // Keep the source at 48 kHz. AVAudioEngine handles the device format.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            // Never stop or start the graph on the system notification thread.
            DispatchQueue.main.async { [weak self] in self?.scheduleRestart() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        engine.stop()
    }

    func start() throws {
        wantsAudio = true
        guard !engine.isRunning else { return }
        engine.prepare()
        do { try engine.start() }
        catch {
            scheduleRestart()
            throw error
        }
    }

    func stop() {
        wantsAudio = false
        revision &+= 1
        engine.stop()
    }

    // A new device can take a moment to become available. Cancel any older
    // retry chain as soon as the engine changes again, or the app stops.
    private func scheduleRestart(attempt: Int = 0) {
        guard wantsAudio, !engine.isRunning, attempt < 5 else { return }
        revision &+= 1
        let ticket = revision
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15 * Double(1 << attempt)) { [weak self] in
            guard let self, revision == ticket, wantsAudio, !engine.isRunning else { return }
            do { try engine.start() }
            catch { scheduleRestart(attempt: attempt + 1) }
        }
    }

    func note(degree: Int, kind: Int, pan: Float, strength: Float) {
        guard wantsAudio && engine.isRunning else { return }
        synth.note(degree: degree, kind: kind, pan: pan, strength: strength)
    }

    func mix(night: Float, intensity: Float, muted: Bool) {
        synth.mix(night: night, intensity: intensity, muted: muted)
    }

    #if AUDIO_CHECK
    // Tests use the exact source node and mixer, with hardware I/O disabled.
    func configureOffline() throws -> AVAudioEngine {
        let format = AVAudioFormat(standardFormatWithSampleRate: Double(audioRate), channels: 2)!
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        return engine
    }
    #endif
}

private struct Strike {
    var degree = 0, kind = 0
    var pan: Float = 0, strength: Float = 0
}

// Single producer, single consumer. The producer publishes an index after
// writing the event. The consumer releases a slot only after copying it out.
// A stalled device cannot cause unbounded growth or playback work.
private final class SoundInput: @unchecked Sendable {
    private let storage = UnsafeMutablePointer<Strike>.allocate(capacity: 32)
    private let head = Atomic<Int>(0)
    private let tail = Atomic<Int>(0)
    let controls = Atomic<UInt32>(0)

    init() { storage.initialize(repeating: Strike(), count: 32) }
    deinit {
        storage.deinitialize(count: 32)
        storage.deallocate()
    }

    func send(degree: Int, kind: Int, pan: Float, strength: Float) {
        guard pan.isFinite, strength.isFinite, strength > 0 else { return }
        let h = head.load(ordering: .relaxed)
        let next = (h + 1) & 31
        guard next != tail.load(ordering: .acquiring) else { return }
        storage[h] = Strike(degree: min(14, max(0, degree)), kind: min(4, max(0, kind)),
                            pan: min(1, max(-1, pan)), strength: min(1, strength))
        head.store(next, ordering: .releasing)
    }

    func receive() -> Strike? {
        let t = tail.load(ordering: .relaxed)
        guard t != head.load(ordering: .acquiring) else { return nil }
        let event = storage[t]
        tail.store((t + 1) & 31, ordering: .releasing)
        return event
    }

    func set(night: Float, intensity: Float, muted: Bool) {
        func pack(_ x: Float) -> UInt32 { UInt32(min(1, max(0, x.isFinite ? x : 0)) * 32767) }
        controls.store(pack(night) | (pack(intensity) << 15) | (muted ? (1 << 30) : 0), ordering: .relaxed)
    }
}

// Parallel complex resonators. For a struck note each mode has its own
// exponential decay. The continuous banks are periodically renormalized.
private struct Modes {
    var cosine = Octet(repeating: 1), sine = Octet.zero
    var dx = Octet.zero, dy = Octet.zero

    init() {}
    init(_ frequencies: Octet, phase: Float) {
        for i in 0..<8 {
            let angle = Float(i * i + 1) * phase
            cosine[i] = cosf(angle)
            sine[i] = sinf(angle)
            let step = (2 * Float.pi / audioRate) * frequencies[i]
            dx[i] = cosf(step)
            dy[i] = sinf(step)
        }
    }

    @inline(__always) mutating func step() -> Octet {
        let c = cosine * dx - sine * dy
        sine = sine * dx + cosine * dy
        cosine = c
        return sine
    }

    mutating func normalize() {
        let scale = 1.5 - 0.5 * (sine * sine + cosine * cosine)
        sine *= scale
        cosine *= scale
    }
}

private struct Voice {
    var modes = Modes()
    var balance = Stereo.zero
    var life: Int = 0
    var attack: Float = 0, attackRate: Float = 0
    var click: Float = 0, clickRate: Float = 0
    var breath: Float = 0, breathLevel: Float = 0
    var breathFast: Float = 0, breathSlow: Float = 0
    var bend: Float = 0, bendRate: Float = 0
    var phase: Float = 0, phaseRate: Float = 0, vibrato: Float = 0
    var baseX = Octet.zero, baseY = Octet.zero, radians = Octet.zero

    init() {}

    init(_ strike: Strike, variation: Float) {
        // D3, E3, F#3, A3, B3. Carry the same shape up three octaves.
        let semitones: Float
        switch strike.degree % 5 {
        case 0: semitones = 0
        case 1: semitones = 2
        case 2: semitones = 4
        case 3: semitones = 7
        default: semitones = 9
        }
        let hz = 146.83238 * exp2f(semitones / 12 + Float(strike.degree / 5))
        let velocity = strike.strength
        let brightness = 0.48 + 0.52 * velocity + 0.04 * variation
        let ratios, levels, decay: Octet
        let onset, volume: Float
        switch strike.kind {
        case 0: // Silk string. The bridge gives slightly under a forceful pluck.
            ratios = Octet(1, 2.001, 3.004, 4.008, 5.015, 7.041, 9.08, 1.0023)
            levels = Octet(1, 0.49, 0.32, 0.14, 0.035, 0.16, 0.08, 0.13)
            decay = Octet(0.91, 0.49, 0.35, 0.21, 0.17, 0.11, 0.075, 0.72)
            onset = 0.0018
            volume = 0.148
            click = 0.23 * brightness
            clickRate = 0.9984
            bend = 0.008 + 0.012 * velocity
            bendRate = 0.977
        case 1: // Bamboo. A breath begins flat and settles into a quiet vibrato.
            ratios = Octet(1, 2, 3, 4, 5, 6, 7, 0.997)
            levels = Octet(1, 0.14, 0.085, 0.034, 0.018, 0.011, 0.006, 0.06)
            decay = Octet(0.68, 0.55, 0.52, 0.46, 0.42, 0.26, 0.15, 0.52)
            onset = 0.063
            volume = 0.204
            click = 0.51
            clickRate = 0.99974
            breathLevel = 0.121
            bend = -0.029
            bendRate = 0.991
            vibrato = 0.0034
        case 2: // Struck crystal. A low doublet under sparse inharmonic modes.
            ratios = Octet(1, 2.007, 3.006, 4.19, 5.41, 6.82, 9.45, 1.0022)
            levels = Octet(0.86, 0.2, 0.28, 0.10, 0.08, 0.054, 0.043, 0.24)
            decay = Octet(1.22, 0.81, 0.62, 0.24, 0.21, 0.13, 0.08, 1.04)
            onset = 0.0025
            volume = 0.146
            click = 0.16
            clickRate = 0.996
        case 3: // Felt hammer. Three beating unisons with a quickly fading crown.
            ratios = Octet(1, 2.0006, 3.002, 4.006, 5.011, 6.020, 0.9986, 1.0016)
            levels = Octet(0.80, 0.45, 0.19, 0.094, 0.058, 0.035, 0.23, 0.27)
            decay = Octet(0.98, 0.59, 0.37, 0.28, 0.21, 0.18, 0.82, 0.76)
            onset = 0.006
            volume = 0.147
            click = 0.38 * brightness
            clickRate = 0.9991
            bend = 0.0027
            bendRate = 0.98
        default: // Bowed glass. A swell with an octave shadow below.
            ratios = Octet(1, 2.001, 3, 4.001, 2.997, 0.5, 0.998, 1.003)
            levels = Octet(0.86, 0.19, 0.13, 0.034, 0.046, 0.44, 0.22, 0.13)
            decay = Octet(1.08, 0.93, 0.71, 0.64, 0.79, 1.11, 0.96, 0.92)
            onset = 0.14
            volume = 0.196
            vibrato = 0.0018
        }

        phase = variation * .pi
        phaseRate = 32 * (2 * Float.pi / audioRate) * (4.63 + 0.37 * variation)
        let frequencies = ratios * (hz * (1 + variation * 0.0009))
        let stretch = powf(260 / hz, 0.18)
        for i in 0..<8 {
            let w = frequencies[i] * (2 * Float.pi / audioRate)
            let loss = expf(-1 / (decay[i] * stretch * audioRate))
            let gain = levels[i] * (ratios[i] > 1.5 ? brightness : 1)
            modes.cosine[i] = gain
            baseX[i] = cosf(w) * loss
            baseY[i] = sinf(w) * loss
            radians[i] = w
        }
        life = Int(audioRate * min(6.7, 5.4 * decay[0] * stretch))
        attackRate = 1 - expf(-1 / (onset * audioRate))
        let angle = Float.pi * (0.25 + 0.18 * strike.pan)
        balance = Stereo(cosf(angle), sinf(angle)) * (volume * sqrtf(velocity) * powf(285 / hz, 0.28))
        retune()
    }

    // Update pitch every 32 samples. A second-order rotation is sufficient
    // for the small bend, and changes phase continuously across updates.
    mutating func retune() {
        let offset = radians * (bend + vibrato * attack * sinf(phase))
        let c = 1 - 0.5 * offset * offset
        modes.dx = baseX * c - baseY * offset
        modes.dy = baseY * c + baseX * offset
        phase += phaseRate
        bend *= bendRate
    }

    @inline(__always) mutating func play(noise: Float) -> Stereo {
        if life & 31 == 0 && (abs(bend) > 0.00001 || vibrato > 0) { retune() }
        attack += (1 - attack) * attackRate
        let tone = modes.step().sum()
        var voice = tone
        if click > 0.00001 || breathLevel > 0 {
            breathFast += (noise - breathFast) * 0.65
            breathSlow += (noise - breathSlow) * 0.18
            breath += (breathLevel * tone - breath) * 0.17
            voice += (breathFast - breathSlow) * (click + abs(breath))
            click *= clickRate
        }
        let release = min(1, Float(life) * (1 / 4096.0))
        life -= 1
        return balance * (voice * attack * release)
    }
}

// The same upper notes float above two different roots. Turning toward
// night slowly lets a low B displace the D. Independent waves change the
// voicing even when there are no gestures.
private struct Ambience {
    private var left = Modes(Octet(61.71, 73.38, 109.85, 146.66, 184.81, 220.19, 293.25, 329.82),
                             phase: 0.81)
    private var right = Modes(Octet(61.78, 73.46, 110.18, 147.02, 185.11, 219.72, 294.03, 329.12),
                              phase: 2.13)
    private var sway = Modes(Octet(0.037, 0.041, 0.058, 0.029, 0.071, 0.063, 0.084, 0.031),
                             phase: 2.34)
    private var cloud = Stereo.zero, earth = Stereo.zero
    private var clock = 0

    @inline(__always) mutating func play(_ random: Stereo, night: Float, drive: Float) -> Stereo {
        clock &+= 1
        if clock & 4095 == 0 {
            left.normalize()
            right.normalize()
            sway.normalize()
        }
        let weight = 0.68 + sway.step() * 0.32
        let day = Octet(0.00, 1.00, 0.53, 0.52, 0.38, 0.22, 0.12, 0.12)
        let dark = Octet(1.18, 0.00, 0.24, 0.67, 0.65, 0.33, 0.13, 0.18)
        let gain = weight * (day + night * (dark - day))
        let choir = Stereo((left.step() * gain).sum(), (right.step() * gain).sum())
        cloud += (random - cloud) * (0.041 + 0.034 * drive)
        earth += (random - earth) * 0.008
        let wind = (cloud - earth) * (0.036 + 0.016 * sway.sine[3] + 0.031 * drive)
        return choir * (0.017 + 0.007 * night) + wind
    }
}

// A stereo pair of decorrelating all-pass filters feeds a damped feedback
// delay network. Storage belongs to VesperSynth, allocated before playback.
private struct Hall {
    private let lines: UnsafeMutablePointer<Float>
    private let echoes: UnsafeMutablePointer<Stereo>
    private var soft = Stereo.zero
    private var damping = Octet.zero
    private var halo = Stereo.zero, body = Stereo.zero
    private var head = 0

    init() {
        lines = .allocate(capacity: 8 * 8192)
        echoes = .allocate(capacity: 32768)
        lines.initialize(repeating: 0, count: 8 * 8192)
        echoes.initialize(repeating: .zero, count: 32768)
    }

    func release() {
        lines.deinitialize(count: 8 * 8192)
        echoes.deinitialize(count: 32768)
        lines.deallocate()
        echoes.deallocate()
    }

    @inline(__always) mutating func play(_ dry: Stereo, pad: Stereo, night: Float) -> Stereo {
        let frame = head
        head &+= 1
        // Half and three quarters of a beat at 84 bpm. The repeats cross
        // the scene and progressively lose their bright attack.
        let echo = Stereo(echoes[(frame - 17143) & 32767].x, echoes[(frame - 25714) & 32767].y)
        soft += 0.38 * (echo - soft)
        echoes[frame & 32767] = dry + Stereo(soft.y, soft.x) * 0.31

        // At night, two overlapping read heads sweep through the recent
        // notes at double speed. Their raised octave is only sent to the
        // room. Each head jumps back while its gain is exactly zero.
        let a = frame & 8191, b = (a + 4096) & 8191
        let u = Float(abs(4096 - a)) * (1 / 4096.0)
        let blend = u * u * (3 - 2 * u)
        let one = echoes[(frame + a - 16384) & 32767]
        let two = echoes[(frame + b - 16384) & 32767]
        let lift = one + (two - one) * blend
        halo += (lift - halo) * 0.42
        body += (lift - body) * 0.029
        var wet = dry + 0.43 * pad + 0.29 * soft + (halo - body) * (0.35 * night)
        let j = frame & 4095
        // The two short all-pass stages use the otherwise empty last 1024
        // samples of four line buffers. Their read and write heads coincide.
        for k in 0..<2 {
            let i = 8192 * k * 2 + 7168
            let il = i + frame % (k == 0 ? 257 : 683)
            let ir = i + 8192 + frame % (k == 0 ? 373 : 607)
            let old = Stereo(lines[il], lines[ir])
            let next = wet + old * 0.58
            lines[il] = next.x
            lines[ir] = next.y
            wet = old - next * 0.58
        }

        // Each long line needs a circular length independent of the short
        // all-pass rings, so address them in 4096-sample sections.
        let delays = SIMD8<Int32>(1447, 1699, 2017, 2383, 2687, 3011, 3433, 3943)
        var taps = Octet.zero
        for i in 0..<8 {
            taps[i] = lines[i * 8192 + ((j - Int(delays[i])) & 4095)]
        }
        damping += (taps - damping) * (0.49 - 0.08 * night)
        let gains = Octet(0.944, 0.935, 0.923, 0.909, 0.898, 0.886, 0.871, 0.854)
        let feedback = damping * (gains + (1 - gains) * (0.29 * night))
        // Orthogonal Householder reflection, followed by a permutation.
        let reflected = feedback - 0.25 * feedback.sum()
        let injection = Octet(wet.x, wet.y, -wet.x, wet.y, wet.x, -wet.y, -wet.x, -wet.y) * 0.45
        for i in 0..<8 {
            lines[8192 * i + j] = reflected[(i + 1) & 7] + injection[i]
        }
        let airL = (taps * Octet(1,-1,1,1,-1,-1,-1,1)).sum()
        let airR = (taps * Octet(1,1,-1,-1,-1,-1,1,1)).sum()
        let air = Stereo(airL, airR) * (0.092 + 0.033 * night)
        return dry + pad + air + soft * (0.16 + 0.073 * night)
    }
}

// Offline movie rendering uses a separate instance of the exact same DSP.
// Each instance must have one render thread and one event producer.
final class VesperSynth: @unchecked Sendable {
    private let input = SoundInput()
    // Seven scores can align every half-beat through a run of corners.
    // Keep enough tails for that case, even at the longest release time.
    private static let capacity = 128
    private let voices = UnsafeMutablePointer<Voice>.allocate(capacity: VesperSynth.capacity)
    private var active = 0
    private var space = Hall()
    private var bed = Ambience()
    private var seed: UInt32 = 0x513B9A13
    private var night: Float = 0, drive: Float = 0, volume: Float = 0
    private var compression: Float = 1

    func note(degree: Int, kind: Int, pan: Float, strength: Float) {
        input.send(degree: degree, kind: kind, pan: pan, strength: strength)
    }

    func mix(night: Float, intensity: Float, muted: Bool) {
        input.set(night: night, intensity: intensity, muted: muted)
    }

    init() {
        voices.initialize(repeating: Voice(), count: Self.capacity)
    }

    deinit {
        voices.deinitialize(count: Self.capacity)
        voices.deallocate()
        space.release()
    }

    @inline(__always) private func random() -> Float {
        seed ^= seed << 13
        seed ^= seed >> 17
        seed ^= seed << 5
        return Float(Int32(bitPattern: seed)) * (1 / 2147483648.0)
    }

    func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int) {
        let mix = input.controls.load(ordering: .relaxed)
        let darkness = Float(mix & 32767) / 32767
        let density = Float((mix >> 15) & 32767) / 32767
        let silent = mix & (1 << 30) != 0
        for _ in 0..<31 {
            guard let event = input.receive() else { break }
            if active < Self.capacity {
                voices[active] = Voice(event, variation: random())
                active += 1
            }
        }

        let target = 1 / sqrtf(1 + 0.050 * Float(max(0, active - 8)))
        for i in 0..<count {
            night += (darkness - night) * 0.00017
            drive += (density - drive) * 0.00023
            volume = silent ? max(0, volume - 0.0007) : min(1, volume + 0.00024)
            compression += (target - compression) * 0.00021
            let noise = Stereo(random(), random())
            var notes = Stereo.zero
            var index = 0
            while index < active {
                notes += voices[index].play(noise: index & 1 == 0 ? noise.x : noise.y)
                if voices[index].life == 0 {
                    active -= 1
                    voices[index] = voices[active]
                } else {
                    index += 1
                }
            }
            let pad = bed.play(noise, night: night, drive: drive)
            let signal = space.play(notes * compression, pad: pad, night: night)
            let x = signal * (1.13 * volume)
            let d: Stereo = 1 + x * x * 1.38
            let bounded = x / Stereo(sqrtf(d.x), sqrtf(d.y))
            l[i] = bounded.x
            r[i] = bounded.y
        }
    }
}
