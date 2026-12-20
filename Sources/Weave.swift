import simd
import Foundation

/// Hold Option and tug on an existing phrase. The falloff is along the
/// original time axis, so crossing strokes never drag one another along.
struct Tug {
    var part: Int
    var node: Int
    var origin: V
    var original: Phrase
    var moved = false
}

extension World {
    func nearbyNode(_ p: V) -> (part: Int, node: Int)? {
        var closest: Float = 46*46
        var hit: (Int,Int)?
        for i in score.parts.indices.reversed() {
            for (j,uv) in score.parts[i].points.enumerated() {
                let d = simd_distance_squared(p,uv*V(width,1000))
                if d<closest { closest = d; hit = (i,j) }
            }
        }
        return hit
    }
    func startTug(_ p: V) -> Bool {
        guard let (index,node) = nearbyNode(p) else { return false }
        let part = score.parts[index]
        tug = Tug(part:index,node:node,origin:p/V(width,1000),original:part)
        let key = part.points[node]*V(width,1000)
        lastPenTone = clock
        lastDegree = Int(key.y/83)
        sound(at:key,kind:part.kind,strength:0.70)
        return true
    }
    func pull(_ p: V) {
        guard let current = tug else { return }
        let canvas = V(width,1000)
        let delta = p/canvas - current.origin
        if !current.moved && simd_length(delta*canvas) < 3 { return }
        tug?.moved = true
        var part = current.original
        let reach = min(60,max(10,32000/part.length))
        for i in part.points.indices {
            let d = Float(i-current.node)/reach
            let q = part.points[i]+delta*expf(-d*d*2.0)
            part.points[i] = V(clamp01(q.x),clamp01(q.y))
        }
        score.parts[current.part] = part
        let key = part.points[current.node]*canvas
        let step = Int(key.y/83)
        if step != lastDegree && clock-lastPenTone > 0.09 {
            sound(at:key,kind:part.kind,strength:0.68)
            burst(key,part.kind,count:8,velocity:53)
            lastDegree = step
            lastPenTone = clock
        }
    }
    func finishTug(commit: Bool) {
        guard let current = tug else { return }
        tug = nil
        let result = score.parts[current.part]
        score.parts[current.part] = current.original
        guard commit, current.moved, result != current.original else { return }
        snapshot()
        score.parts[current.part] = result
        burst(result.points[current.node]*V(width,1000),result.kind,count:20,velocity:99)
        didChange?()
    }
    func paintHandle(_ mesh: Mesh) {
        guard let pointer, inspecting || tug != nil else { return }
        let node: (Int,Int)?
        if let tug { node = (tug.part,tug.node) }
        else { node = nearbyNode(pointer) }
        guard let (i,j) = node else { return }
        let part = score.parts[i]
        let c = dyes[part.kind]
        let p = part.points[j]*V(width,1000)
        mesh.dab(p,V(repeating:33),Color(c.x,c.y,c.z,0.55))
        mesh.ring(p,14,Color(0.11,0.04,0.19,0.74),2.4)
        mesh.ring(p,14,Color(1.32,1.17,0.93,1),1.2)
        mesh.dab(p,V(repeating:5),Color(1.4,1.32,1,1),2)
    }
}

// Pluck a phrase by crossing it with the secondary button down. Swept segment
// intersection keeps a fast strum from tunnelling straight through a string.
struct Resonance {
    var born: Double
    var u: Float
    var magnitude: Float
    func displacement(_ x: Float, _ time: Double, _ part: Phrase) -> Float {
        let age = Float(time-born)
        guard age < 1.15 else { return 0 }
        let d = abs(x-u)*part.length
        let offset = (d-510*age)/68
        let wave = expf(-offset*offset)*sinf(age*33-d*0.034)
        let local = expf(-d/153)*sinf(age*34)
        return magnitude*(wave*0.68+local)*expf(-3.5*age)*ramp(0,0.055,min(x,1-x))
    }
}
private func cross2(_ a: V,_ b: V) -> Float { a.x*b.y-a.y*b.x }

extension World {
    func strum(from a: V, to b: V) {
        let delta = b-a
        if simd_length(delta)<0.35 { return }
        for (index,part) in score.parts.enumerated() {
            let player = players[index]
            if let r = player.resonance, clock-r.born < 0.115 { continue }
            var start = part.point(0,width)
            var first: Float = 2
            var u: Float = 0
            var sign: Float = 1
            for j in 1..<part.points.count {
                let end = part.points[j]*V(width,1000)
                let line = end-start
                let det = cross2(delta,line)
                if abs(det)>0.0001 {
                    let along = cross2(start-a,line)/det
                    let onPath = cross2(start-a,delta)/det
                    if (0...1).contains(along) && (0...1).contains(onPath) && along < first {
                        first = along
                        u = (Float(j-1)+onPath)/128
                        sign = det < 0 ? 1 : -1
                    }
                }
                start = end
            }
            if first <= 1 {
                let p = a+delta*first
                let power = 0.62+0.38*clamp01(simd_length(delta)/54)
                player.resonance = Resonance(born:clock,u:u,magnitude:power*sign*35)
                sound(at:p,kind:part.kind,strength:power)
                burst(p,part.kind,count:27,velocity:118)
            }
        }
    }
}

// Hand-scored studies. These are normal, editable phrases. The clock offsets
// are eighth notes, leaving the negative space between voices playable.
enum Study: Int, CaseIterable {
    case paper, rain, orbit
    var title: String {
        switch self {
        case .paper: return "Paper wings"
        case .rain: return "A harp of rain"
        case .orbit: return "Two moons"
        }
    }
    var parts: [Phrase] {
        var rows = [Phrase]()
        func voice(_ kind: Int,_ offset: Int,_ path: (Float) -> V) {
            let p = (0...180).map { path(Float($0)/180) }
            if let phrase = Phrase(path:p,width:1600,kind:kind,offset:offset) { rows.append(phrase) }
        }
        switch self {
        case .paper:
            voice(0,0) { u in V(1400-1220*u, 482-193*sinf(u*tau+0.23)) }
            voice(4,11) { u in V(210+940*u, 290+111*cosf(u*tau)) }
            voice(1,19) { u in V(1180-715*u, 675-112*sinf(u*4.6)) }
        case .rain:
            for j in 0..<5 {
                let f = Float(j)
                voice([3,0,4,1,2][j],[0,5,10,16,22][j]) { u in
                    let x = 236+271*f+103*sinf(u*3.8+f*0.52)
                    return V(x, 766-f*24-u*519)
                }
            }
        case .orbit:
            voice(1,0) { u in
                let a = tau*u
                return V(553+337*cosf(a),401+211*sinf(a))
            }
            voice(2,8) { u in
                let a = -tau*u
                return V(1047-337*cosf(a),401+211*sinf(a))
            }
            voice(3,23) { u in V(1200-730*u,650+64*sinf(u*tau)) }
        }
        return rows
    }
}

extension World {
    func study(_ work: Study) {
        finishTug(commit:false)
        snapshot()
        score.parts = work.parts
        joined = 1
        rebuild()
        didChange?()
    }
}
