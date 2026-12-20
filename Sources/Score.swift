import Foundation
import simd

@inline(__always) func clamp01(_ t: Float) -> Float { min(1,max(0,t)) }
@inline(__always) func ramp(_ a: Float, _ b: Float, _ t: Float) -> Float {
    let s = clamp01((t-a)/(b-a))
    return s*s*(3-2*s)
}
@inline(__always) func direction(_ t: Float) -> V { V(cosf(t),sinf(t)) }
@inline(__always) func turn(_ t: Float) -> Float { atan2f(sinf(t),cosf(t)) }
@inline(__always) func perp(_ t: V) -> V { V(-t.y,t.x) }
@inline(__always) func unit(_ t: V) -> V { t/max(0.00001,simd_length(t)) }
let tau = 2*Float.pi
let pulse: Double = 60/84/2
let cycle = pulse*32

struct Phrase: Codable, Equatable {
    let kind: Int
    var points: [V]        // canvas fractions, sampled at equal arc lengths
    let length: Float      // in the original drawing's art space
    let steps: Int
    let offset: Int        // beat in the 16-beat cycle
    var duration: Double { Double(steps)*pulse }
    var size: Float { min(431, 174+length*0.184) }
    var valid: Bool {
        (0..<5).contains(kind) && points.count == 129 && length.isFinite && length >= 30 && length <= 8000 &&
        (5...21).contains(steps) && (0..<32).contains(offset) &&
        points.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) }
    }

    init?(path: [V], width: Float, kind: Int, offset: Int) {
        guard path.count > 1, width > 0 else { return nil }
        var track = [path[0]]
        var spans: [Float] = [0]
        var sum: Float = 0
        for p in path.dropFirst() {
            let d = simd_distance(p,track.last!)
            if d < 0.5 { continue }
            sum += d
            spans.append(sum)
            track.append(p)
        }
        guard sum.isFinite, sum >= 30 else { return nil }
        var i = 1
        var samples: [V] = []
        for j in 0...128 {
            let s = sum*Float(j)/128
            while i+1 < track.count && spans[i] < s { i += 1 }
            let a = track[i-1], b = track[i]
            let p = a+(b-a)*clamp01((s-spans[i-1])/(spans[i]-spans[i-1]))
            samples.append(V(clamp01(p.x/width),clamp01(p.y/1000)))
        }
        // A short symmetric kernel rounds the corners without losing the endpoints.
        points = samples.indices.map { j -> V in
            if j == 0 || j == 128 { return samples[j] }
            return (samples[j-1] + samples[j]*2 + samples[j+1])*0.25
        }
        length = min(sum,8000)
        steps = min(21, max(5, Int((length/88).rounded())+2))
        self.kind = kind
        self.offset = offset
    }

    func point(_ u: Float, _ w: Float) -> V {
        let x = clamp01(u)*128, i = min(127,Int(x))
        return (points[i]+(points[i+1]-points[i])*(x-Float(i)))*V(w,1000)
    }

    // Return to the beginning from the other side of the sky. Join tangents
    // follow the actual pen, including for a closed loop or a vertical stroke.
    func location(_ seconds: Double, _ w: Float) -> V {
        if seconds <= duration { return point(Float(seconds/duration),w) }
        let t = clamp01(Float((seconds-duration)/(cycle-duration)))
        let s: Float = 1-t
        let a = point(1,w), d = point(0,w)
        let reach = min(390,max(160,simd_distance(a,d)*0.46))
        let b = a + unit(a-point(0.964,w))*reach
        let c = d + unit(d-point(0.036,w))*reach
        let y = ((a.y+d.y) > 980 ? Float(-1) : 1)*sin(t*Float.pi)*185
        var p = a*(s*s*s)+b*(3*t*s*s)+c*(3*t*t*s)+d*(t*t*t)
        p.y += y*sin(t*Float.pi)
        return p
    }

    func accent(_ i: Int) -> Float {
        guard i > 0 && i < steps else { return 0.88 }
        let t = Float(i)/Float(steps)
        let p = point(t,1600)
        let bend = 1-simd_dot(unit(p-point(t-0.037,1600)),unit(point(t+0.037,1600)-p))
        if i%2 != 0 && bend < 0.27 { return 0 }
        return min(1,0.50+bend*0.42+(i%4 == 0 ? 0.2 : 0))
    }
}

struct Score: Codable, Equatable {
    static let limit = 7
    var version = 1
    var parts: [Phrase] = []
    var muted = false
    var kind = 0
    var valid: Bool {
        version == 1 && parts.count <= Self.limit && parts.allSatisfy(\.valid) && (0..<5).contains(kind)
    }
    static func read(_ url: URL) throws -> Score {
        guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0) <= 512_000 else {
            throw StudioError("Score is too large.")
        }
        let s = try JSONDecoder().decode(Score.self,from:Data(contentsOf:url))
        guard s.valid else { throw StudioError("Invalid Vesper score.") }
        return s
    }
    func write(_ url: URL) throws {
        guard valid else { throw StudioError("Score could not be encoded.") }
        try JSONEncoder().encode(self).write(to:url,options:.atomic)
    }
}

// A chain with constant rest lengths, damped changes of heading and a
// phase-delayed travelling wave. Even a hairpin never folds the head in two.
final class Swimmer {
    var angles = [Float](repeating:0,count:48)
    var body = [V](repeating:.zero,count:49)
    var previous = V.zero
    var fresh = true
    var effort: Float = 0
    var phase: Float = 0
    var opacity: Float = 0
    var size: Float = 0
    var kind = 0
    var born = 0.0
    var lastNote = -1
    var wake = [V]()
    var wakeTime: Float = 0
    var lastAnswer = -1
    var resonance: Resonance?

    func move(head: V, tangent: V, size: Float, dt: Float) {
        self.size = size
        let target = atan2f(-tangent.y,-tangent.x)
        if fresh {
            for i in angles.indices { angles[i] = target }
            previous = head
            fresh = false
        }
        let v = simd_distance(head,previous)/max(dt,0.001)
        effort += (clamp01(v/340) - effort)*min(1,dt*5)
        phase += dt*(1.98 + 2.45*effort)
        if simd_length_squared(tangent) > 0.0001 {
            let delta = turn(target-angles[0])
            angles[0] += min(5*dt,max(-5*dt,delta*min(1,dt*9)))
        }
        body[0] = head
        previous = head
        let step = size/48
        let follow = 1-expf(-dt*(36+effort*18))
        for i in 0..<48 {
            let u = Float(i)/48
            if i > 0 {
                let bend: Float = i < 11 ? 0.018 : (i < 26 ? 0.042 : 0.071)
                let lag = turn(angles[i]-angles[i-1])*(1-follow)
                angles[i] = angles[i-1]+max(-bend,min(bend,lag))
            }
            let wave = (0.038+0.51*u*u+0.15*effort*u)*sinf(phase-7.45*u)
            body[i+1] = body[i]+direction(angles[i]+wave)*step
        }
        wakeTime += dt
        if wakeTime > 0.033 {
            wakeTime = 0
            wake.append(body[44])
            if wake.count > 42 { wake.removeFirst() }
        }
    }
}
