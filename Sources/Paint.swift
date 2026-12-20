import simd
import Foundation

let dyes: [Color] = [
    Color(1.44,0.56,0.29,1), Color(0.25,1.27,1.28,1), Color(1.32,0.48,1.05,1),
    Color(0.58,0.72,1.37,1), Color(1.49,0.98,0.23,1)
]
private let gold = Color(1.42,1.02,0.55,1)
private let pearl = Color(1.6,1.4,1.1,1)
private func fade(_ c: Color, _ a: Float) -> Color { Color(c.x,c.y,c.z,c.w*a) }
private func hash(_ i: Int) -> Float {
    var v = UInt32(truncatingIfNeeded:i) &* 1664525 &+ 1013904223
    v = (v ^ (v >> 16)) &* 2246822519
    return Float((v ^ (v >> 13)) >> 8)/16777216
}
extension Mesh {
    func dab(_ p: V,_ r: V,_ c: Color,_ mode: Float = 1,_ tilt: Float = 0) {
        let u = direction(tilt)
        let a = u*r.x, b = perp(u)*r.y
        quad(Vertex(p-a-b,c,V(-1,-1),mode),Vertex(p+a-b,c,V(1,-1),mode),
             Vertex(p+a+b,c,V(1,1),mode),Vertex(p-a+b,c,V(-1,1),mode))
    }
    func line(_ a: V,_ b: V,_ r: Float,_ c: Color) {
        let v = perp(unit(b-a))*r
        quad(Vertex(a+v,c,V(0,1),4),Vertex(b+v,c,V(0,1),4),
             Vertex(b-v,c,V(0,-1),4),Vertex(a-v,c,V(0,-1),4))
    }
    func ring(_ p: V,_ radius: Float,_ c: Color,_ thickness: Float = 1,_ start: Float = 0,_ span: Float = tau) {
        let count = max(10, Int(radius*span*0.20))
        var last = p+direction(start)*radius
        for i in 1...count {
            let next = p+direction(start+span*Float(i)/Float(count))*radius
            line(last,next,thickness,c)
            last = next
        }
    }
    func lantern(_ p: V,_ r: Float,_ alpha: Float,_ tilt: Float,_ kind: Int = 4) {
        let dye = dyes[kind]
        dab(p,V(repeating:6*r),fade(dye,0.17*alpha))
        dab(p,V(repeating:2*r),fade(gold,0.36*alpha))
        dab(p,V(r*0.76,r),fade(dye,0.98*alpha),5,tilt)
        if r > 5 {
            let down = perp(direction(tilt))
            line(p+down*r*0.83,p+down*r*1.61,r*0.075,fade(dye,alpha))
        }
    }
}

extension World {
    private func procession(_ m: Mesh) {
        let night = frame.night
        let now = t
        for i in 0..<282 {
            let h = hash(i+812)
            let speed = 5+22*h
            let u = (hash(i+191)*870 + now*speed).truncatingRemainder(dividingBy:870)
            let x = hash(i+412)*width + sinf(now*0.34+Float(i))*h*29
            let y = 872-u
            let p = V(x,y)
            let a = (0.45+0.4*sinf(now*1.3+Float(i))) * ramp(0,45,y)*ramp(872,740,y)
            let r = h*h*2.4+0.56
            m.dab(p,V(repeating:r*3.6),fade(gold,a*0.25))
            m.dab(p,V(repeating:r),fade(pearl,a),2)
        }
        if inFlight {
            let age = eclipseAge
            for i in 0..<148 {
                let birth = hash(i+300)*18
                let u = age-birth
                guard u > 0 else { continue }
                let z = hash(i+50)
                let x = width*(0.12+0.79*hash(i)) + 44*sinf(Float(i)+u*0.6) + 3*u
                let y = 814-u*(27+43*z)
                if y < -70 { continue }
                let r = 2+10*powf(z,3)
                let a = ramp(0,2,u)*night
                m.lantern(V(x,y),r,a,0.14*sinf(now*1.6+Float(i)))
                m.dab(V(x,837+z*130),V(r*0.65,r*3),fade(gold,a*0.25))
            }
            // Three waves of high-altitude, weeping gold fire.
            for i in 0..<9 {
                let u = age-7-Float(i)*1.97
                if u < 0 || u > 4 { continue }
                let p = V((0.14+0.73*hash(63+i))*width,113+hash(18+i)*285)
                let dye = dyes[(i+4)%5]
                if u < 0.48 {
                    let head = p + V(0,530)*powf(1-u/0.48,2)
                    m.line(head,head+V(0,52),1.4,fade(pearl,0.88))
                    m.dab(head,V(repeating:16),gold)
                    continue
                }
                let q = u-0.48
                let r = 1-expf(-q*1.68)
                m.dab(p,V(repeating:174),fade(dye,0.28*expf(-q*3)))
                for j in 0..<94 {
                    let h = hash(i*100+j)
                    let v = direction(Float(j)*2.4)*(75+86*h)
                    let end = p+v*r+V(0,q*q*21)
                    let a = (1-ramp(0.56,1.6+1.7*h,q))*(0.75+0.25*sinf(15*q+Float(j)))
                    let start = p+v*(1-expf(-max(0,q-0.24)*1.68))+V(0,max(0,q-0.25)*max(0,q-0.25)*21)
                    m.line(start,end,1.23,fade(dye,a*0.72))
                    m.dab(end,V(repeating:5),fade(dye,a*0.52))
                    m.dab(end,V(repeating:1.8),fade(pearl,a),2)
                }
            }
        }
        for c in calls {
            let u = t-c.born
            let a = 1-ramp(10,15,u)
            let p = c.p + V(23*sinf(u*1.75)+u*7,-u*65)
            m.ring(c.p,12+96*min(1,u),fade(gold,(1-ramp(0,1,u))*0.72))
            m.lantern(p,13,a,0.14*sinf(u*2),c.kind)
        }
    }

    private func tracks(_ m: Mesh) {
        for (i,part) in score.parts.enumerated() {
            let s = players[i], elapsed = clock-s.born
            let sec = Float(max(0,elapsed.truncatingRemainder(dividingBy:cycle)))
            let u = clamp01(sec/Float(part.duration))
            let c = dyes[part.kind]
            let ringing = s.resonance.map { clock-$0.born < 1.15 } ?? false
            let editing = inspecting || tug != nil || gathering || ringing
            let presence: Float = (showPaths || editing) ? 1 : max(1-ramp(Float(part.duration),Float(part.duration)+0.9,sec),ramp(Float(cycle)-1,Float(cycle),sec))
            let a = presence*(editing ? 1 : 1-formation)
            if a < 0.001 { continue }
            var last = part.point(0,width)
            for j in 1...128 {
                let x = Float(j)/128
                var next = part.point(x,width)
                if let pluck = s.resonance, ringing {
                    let normal = perp(unit(part.point(x+0.01,width)-part.point(x-0.01,width)))
                    next += normal*pluck.displacement(x,clock,part)
                }
                let alpha: Float = ((showPaths || editing) ? 0.7 : (x>u ? 0.49 : 0.16))*a
                m.line(last,next,3.15,fade(Color(0.16,0.06,0.24,1),alpha*0.81))
                m.line(last,next,2,fade(c,alpha*0.68))
                m.line(last,next,0.94,fade(pearl,alpha))
                last = next
            }
            for k in 0...part.steps where part.accent(k)>0 {
                let x = Float(k)/Float(part.steps)
                let p = part.point(x,width)
                let h = exp(-abs(x-u)*35)
                let strike = sec - Float(k)*Float(pulse)
                if strike >= 0 && strike < 0.68 {
                    m.ring(p,6+53*strike,fade(pearl,a*(1-strike/0.68)))
                }
                m.dab(p,V(repeating:5),fade(Color(0.29,0.03,0.26,1),a*0.52))
                m.dab(p,V(repeating:10+18*h),fade(c,(0.6+h*0.36)*a))
                m.dab(p,V(7,9)*(1+h),fade(pearl,a),3,0.12)
                m.dab(p,V(repeating:2.1),fade(pearl,a),2)
            }
        }
    }

    private func stroke(_ m: Mesh) {
        let c = dyes[penKind]
        if let last = path.last {
            var prev = path[0]
            for p in path.dropFirst() {
                m.line(prev,p,8,fade(c,0.4))
                m.line(prev,p,2.45,c)
                m.line(prev,p,1.15,pearl)
                prev = p
            }
            m.dab(last,V(repeating:46),fade(c,0.67))
            m.dab(last,V(repeating:9),pearl,2)
            m.ring(last,21,gold,1.2)
        } else if let p = pointer, gathering {
            for i in 0..<60 {
                let u = Float(i)
                let a = t*1.8+u*2.4
                let q = p + direction(a)*(24+u*2.1+18*sinf(t+u))
                m.dab(q,V(repeating:5),fade(pearl,hover*0.86))
            }
        }
    }
    func paint() -> Mesh {
        let m = Mesh()
        m.vertices.reserveCapacity(32000 + 14500*(guests.count+players.count))
        procession(m)
        tracks(m)
        let animals = (guests+players).sorted { $0.size < $1.size }
        for s in animals where s.opacity > 0.001 && s.size > 0 {
            let dye = dyes[s.kind]
            let count = s.wake.count
            if count > 2 {
                for i in 1..<count {
                    let u = Float(i)/Float(count)
                    let a = s.wake[i-1], b = s.wake[i]
                    if simd_distance(a,b)>64 { continue }
                    m.line(a,b,4*u,fade(dye,0.16*u*s.opacity))
                    m.line(a,b,1.17,fade(gold,0.43*u*s.opacity))
                }
            }
            let h = s.body[11]
            if h.y > 565 && h.y < 825 {
                let intensity = 0.48*ramp(565,780,h.y)*s.opacity
                for j in 0..<18 {
                    let z = Float(j)/18
                    let glint = sinf(t*2.6+Float(j)*97)
                    let center = V(h.x+glint*27,822+z*163)
                    m.dab(center,V(34+glint*8,3.7),fade(dye,intensity*(1-z)))
                }
            }
            m.dab(h,V(repeating:s.size*0.46),fade(dye,0.16*s.opacity))
            m.dab(s.body[32],V(repeating:s.size*0.21),fade(dye,0.15*s.opacity))
            drawKoi(m,spine:s.body,size:s.size,kind:s.kind,phase:s.phase,opacity:s.opacity)
        }
        for x in motes {
            let age = (t-x.born)/x.life
            let a = 1-ramp(0.27,1,age)
            let r = x.radius
            m.dab(x.p,V(repeating:r*4),fade(dyes[x.kind],a*0.36))
            m.dab(x.p,V(repeating:r),fade(pearl,a),2)
        }
        stroke(m)
        paintHandle(m)
        return m
    }
}
