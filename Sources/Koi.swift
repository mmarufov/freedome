import Foundation
import simd

// The animation supplies a constant-length backbone. Model coordinates are in
// nose-to-tail lengths, before articulation, with +y towards the belly.
private struct KoiRig {
    let mesh: Mesh
    let spine: [V]
    let length: Float
    let kind: Float
    let phase: Float
    let opacity: Float
    let normals: [V]
    let curvature: [Float]
    let roll: Float

    init(_ mesh: Mesh, _ spine: [V], _ size: Float, _ kind: Int, _ phase: Float, _ opacity: Float) {
        self.mesh = mesh
        self.spine = spine
        length = size
        self.kind = Float(kind)
        self.phase = phase
        self.opacity = opacity
        var axis = V(0,1)
        var n: [V] = []
        n.reserveCapacity(49)
        for i in 0...48 {
            // A wide derivative suppresses small angular kinks in the trail.
            let diff = spine[min(48,i+4)] - spine[max(0,i-4)]
            if simd_length_squared(diff) > 1e-5 { axis = simd_normalize(V(-diff.y,diff.x)) }
            n.append(axis)
        }
        normals = n
        // Bank through a dorsal view on vertical turns. The material sees the
        // same rotation as the silhouette, including the receding eye.
        roll = sinf(min(1,max(-1,n[4].y/0.64))*(.pi/2))
        var curvature = [Float]()
        curvature.reserveCapacity(49)
        for i in 0...48 {
            let l = max(0,i-2), r = min(48,i+2)
            let bend = simd_dot(n[l]-n[r], V(n[i].y,-n[i].x))
            curvature.append(bend * (48/Float(r-l)))
        }
        self.curvature = curvature
    }

    @inline(__always)
    func point(_ q: V) -> V {
        let x = q.x * 48
        let i = min(47, max(0, Int(x)))
        let t = x - Float(i)
        let u = max(0, min(1,t))
        let axis = normals[i] + (normals[i+1] - normals[i])*u
        let k = curvature[i] + (curvature[i+1] - curvature[i])*u
        // Inside a tight bend, prevent the fin from crossing through the
        // local centre of curvature. Leave ordinary swimming unaffected.
        var y = q.y
        let turn = y*k
        if turn > 0.30 {
            let excess = turn - 0.30
            y = (0.30 + excess / (1 + 1.7*excess)) / k
        }
        return spine[i] + (spine[i+1]-spine[i])*t + axis*(y*length)
    }

    // A continuous grid keeps the gilding and the pigment bound to the skin.
    @inline(__always)
    func patch(_ nx: Int, _ ny: Int, trim: Bool = false, _ sample: (Float, Float) -> Vertex) {
        var row = [Vertex]()
        row.reserveCapacity(ny+1)
        for j in 0...ny { row.append(sample(0, Float(j)/Float(ny))) }
        for i in 1...nx {
            let u = Float(i)/Float(nx)
            var before = row[0]
            row[0] = sample(u, 0)
            for j in 1...ny {
                let next = sample(u, Float(j)/Float(ny))
                // The longest ray in this cell is j. If even its near edge
                // is beyond the hem, no fragment in the cell is visible.
                if !trim || row[j].uv.x <= 1.04 {
                    mesh.quad(before, row[j], next, row[j-1])
                }
                before = row[j]
                row[j] = next
            }
        }
    }

    func body() {
        // Half section above and below the midline. The steep first samples
        // give the nose and full cheek a different radius from the abdomen.
        let girth: [SIMD3<Float>] = [
            .init(0, 0.001, 0.001), .init(0.002,0.009,0.010),
            .init(0.006,0.015,0.019), .init(0.017,0.024,0.030),
            .init(0.035,0.036,0.041), .init(0.063,0.052,0.055),
            .init(0.098,0.067,0.067), .init(0.139,0.081,0.076),
            .init(0.187,0.091,0.081), .init(0.232,0.092,0.082),
            .init(0.295,0.086,0.076), .init(0.361,0.073,0.063),
            .init(0.425,0.055,0.046), .init(0.49,0.034,0.030),
            .init(0.532,0.024,0.024), .init(0.558,0.022,0.022),
            .init(0.586,0.024,0.024), .init(0.604,0.026,0.026)
        ]
        let end = girth.count - 1
        patch(3*end, 4) { u,v in
            let k = u * Float(end)
            let i = min(end-1, Int(k))
            let a = girth[max(i-1,0)], b = girth[i], c = girth[i+1], d = girth[min(end,i+2)]
            let t = k - Float(i)
            let h = c-b
            let e = (c-a)*0.5, f = (d-b)*0.5
            let s = b + e*t + ((h*3-e*2-f) + (e+f-h*2)*t)*(t*t)
            let z = 2*v-1
            let width = (s.y+s.z)*0.5 + (z < 0 ? 1 : -1)*(s.y-s.z)*0.5*roll
            let xy = V(s.x, z*width)
            return Vertex(point(xy), Color(z,roll,phase,opacity), V(s.x,width), 10, kind)
        }
    }

    @inline(__always)
    func curve(_ a: V, _ b: V, _ c: V, _ d: V, _ t: Float) -> V {
        let s = 1 - t
        return a*(s*s*s) + b*(3*s*s*t) + c*(3*s*t*t) + d*(t*t*t)
    }

    // The outer rays are longer than the central ones. Advect the cloth wave
    // by actual ray distance so adjacent rays stay in phase near the root.
    func fan(_ index: Int, _ side: Float, _ alpha: Float, _ timing: Float) {
        let beat = phase + timing
        let tail = index == 0
        let nx = tail ? 24 : 19, ny = tail ? 18 : 13
        let spread = 1 + 0.12*sinf(beat)
        let flutter = cosf(beat)
        let style = Float(index+11)
        patch(nx,ny,trim:true) { t,v in
            let root: Float = tail ? 0.361 : (index == 1 ? 0.42 : 0.514)
            let reach = root + (1-root)*v*v
            let u = t/reach
            let wave = sinf(beat - 6.15*t + 1.3*v)
            let s = t*t
            var xy: V
            switch index {
            case 0: // The two lobes share a root and part in a long fork.
                let arch = sinf(2.97*t)
                let flare = 0.021 + 0.145*s*(3-2*t) + 0.066*arch*arch
                let rise = flare*(1+0.09*flutter) + (wave*0.047-0.033)*s
                xy = V(0.538+0.48*t,v*rise)
            case 1: // Pectoral sails
                let far = (1-side*roll)*0.5
                let lift = 0.047*(1-abs(roll))
                let a = V(0.121+0.014*(1-v), 0.025+0.028*v+lift)
                let b = V(0.191, 0.048+v*(0.152+0.029*flutter))
                let c = V(0.343, 0.062+v*0.197)
                let d = V(0.512, 0.089+0.101*v)
                xy = curve(a,b,c,d,t)
                xy.y = xy.y * (1 + (spread-1)*t) + s*wave*0.039
                xy.x -= t*0.083*far
                xy.y *= 1 - 0.14*far
            case 2: // Dorsal fin
                let a = V(0.170, 0.062+v*0.012)
                let b = V(0.270, 0.089+v*0.142)
                let c = V(0.389, 0.064+v*0.087)
                let d = V(0.610, 0.025+v*(0.082+0.029*flutter))
                xy = curve(a,b,c,d,t)
                xy.y += s*wave*0.021
            default: // Trailing pelvic fin
                xy = curve(V(0.306,0.041+0.022*v), V(0.384,0.063+0.1*v),
                           V(0.485,0.052+0.10*v), V(0.642,0.045+v*0.049), t)
                xy.y += s*wave*0.023
            }
            xy.y *= side
            let bankFade = index == 1 ? max(ramp(0.2,0.62,t), ramp(0,0.22,abs(roll))) : 1
            return Vertex(point(xy), Color(side,t,beat,alpha*opacity*bankFade), V(u,v), style, kind)
        }
    }

    // Whiskers and individual free filaments, with a tapered metallic core.
    func filament(_ a: V, _ b: V, _ c: V, _ d: V, _ width: Float, _ motion: Float, _ timing: Float, _ alpha: Float = 1) {
        var old = point(a)
        var normal = normals[0]
        var oldN = normal
        let steps = 28
        for i in 0...steps {
            let t = Float(i)/Float(steps)
            var q = curve(a,b,c,d,t)
            q.y += motion * t*t * sinf(phase+timing-6*t)
            let p = point(q)
            let dir = p - old
            if simd_length_squared(dir) > 1e-5 {
                normal = simd_normalize(V(-dir.y,dir.x))
            }
            let w = normal * max(0.66, width*length*(1-t*0.76))
            if i > 0 {
                if i == 1 { oldN = w }
                let u = Float(i-1)/Float(steps)
                let color = Color(0,0,phase,opacity*alpha)
                mesh.quad(Vertex(old-oldN,color,V(u,-1),15,kind), Vertex(old+oldN,color,V(u,1),15,kind),
                          Vertex(p+w,color,V(t,1),15,kind), Vertex(p-w,color,V(t,-1),15,kind))
            }
            old = p
            oldN = w
        }
    }

    func draw() {
        for side: Float in [-1,1] {
            let s = side*0.35
            filament(V(0.565,0), V(0.70,0.044*side),V(0.81,0.255*side),V(1.05,0.157*side),0.00185,0.036,s)
            filament(V(0.565,0), V(0.68,0.029*side),V(0.86,0.273*side),V(1.11,0.107*side),0.00135,0.031,1.4+s)
            fan(0,side,0.98,s)
        }
        let side: Float = roll < 0 ? -1 : 1
        fan(1,-side,0.90-0.09*abs(roll),0.50+0.92*side)
        fan(2,-roll,1,0.53)
        fan(3,roll,0.86,0.85)
        for sign: Float in [-1,1] {
            let reach = 0.161 + sign*roll*0.028
            filament(V(0.008,0.006*sign), V(-0.029,0.069*sign), V(0.054,0.117*sign),
                     V(reach,0.120*sign), 0.0025,0.024,0.39*(1-sign))
        }
        body()
        fan(1,side,0.90+0.08*abs(roll),0.50-0.92*side)
        filament(V(0.016,0.012*roll), V(-0.003,0.084*roll), V(0.065,0.095*roll),
                 V(0.109,0.096*roll), 0.0019,0.013,-1.28,abs(roll))
    }
}

func drawKoi(_ m: Mesh, spine: [V], size: Float, kind: Int, phase: Float, opacity: Float) {
    guard spine.count == 49, opacity > 0, size > 0 else { return }
    KoiRig(m,spine,size,kind,phase,opacity).draw()
}
