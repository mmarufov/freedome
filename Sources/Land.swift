import simd
import Foundation

/// The shore is cut once per viewport. Geometry is in the same print coordinates
/// as the performers, with a little bleed for looking around the edges.
func makeLand(width: Float) -> Mesh {
    Shore(width).draw()
}

private typealias Ink = SIMD4<Float>

private func pigment(_ rgb: Int, _ alpha: Float = 1) -> Ink {
    Ink(Float(rgb >> 16) / 255, Float(rgb >> 8 & 255) / 255, Float(rgb & 255) / 255, alpha)
}

private func wet(_ c: Ink, _ a: Float) -> Ink { Ink(c.x, c.y, c.z, a) }
private func blend(_ a: Ink, _ b: Ink, _ t: Float) -> Ink { a + (b - a) * min(1, max(0, t)) }
private func ease(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = min(1, max(0, (x-a)/(b-a)))
    return t*t*(3 - 2*t)
}

private final class Shore {
    let w: Float
    let m = Mesh()
    var depth: Float = 0
    var seed: UInt64 = 1988

    init(_ width: Float) { w = width }

    func r(_ lo: Float = 0, _ hi: Float = 1) -> Float {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return lo + Float(seed >> 40) * ((hi - lo) / 16777216)
    }

    func v(_ p: V, _ c: Ink) -> Vertex { Vertex(p, c, .zero, 0, depth) }

    func panel(_ a: V, _ b: V, _ c: V, _ d: V, _ ink: Ink) {
        m.quad(v(a, ink), v(b, ink), v(c, ink), v(d, ink))
    }

    func brush(_ a: V, _ b: V, _ start: Float, _ end: Float, _ ink: Ink) {
        let n = V(b.y-a.y, a.x-b.x) * (0.5/max(0.001, distance(a,b)))
        panel(a-n*start, a+n*start, b+n*end, b-n*end, ink)
    }

    func haze(_ p: V, _ size: V, _ ink: Ink) {
        func corner(_ x: Float, _ y: Float) -> Vertex {
            let uv = V(x,y)
            return Vertex(p+uv*size, ink, uv, 1, depth)
        }
        m.quad(corner(-1,-1), corner(1,-1), corner(1,1), corner(-1,1))
    }

    /// Uneven linear subdivisions preserve ledges and sudden changes in grade.
    /// The guide points are composed in fractions of the available sky.
    struct Ridge {
        var x0: Float
        var dx: Float
        var h: [Float]
        func y(_ x: Float) -> Float {
            let f = max(0, min(Float(h.count-1), (x-x0)/dx))
            let i = min(h.count-2, Int(f))
            return h[i] + (h[i+1]-h[i]) * (f-Float(i))
        }
    }

    func outline(_ guide: [(Float,Float)], roughness: Float, spacing: Float) -> Ridge {
        // Sample in the original print's coordinates. A changing window width
        // stretches the composition without redrawing a new mountain silhouette.
        let n = Int(1710/spacing)
        let ratio = w/1600
        var h = [Float]()
        var j = 0
        for i in 0...n {
            let u = (Float(i)*spacing - 55) / 1600
            while j+2 < guide.count && u > guide[j+1].0 { j += 1 }
            let a = guide[j], b = guide[j+1]
            let t = max(0, min(1, (u-a.0)/(b.0-a.0)))
            h.append(a.1 + (b.1-a.1) * (t*0.72 + t*t*(3-2*t)*0.28))
        }
        for wavelength: Float in [84, 36, 16, 7, 3] {
            let step = max(1, Int(wavelength/spacing))
            let amp = roughness * pow(wavelength/84, 0.61)
            var a = r(-1,1), b = r(-1,1)
            for i in 0...n {
                if i % step == 0 { a = b; b = r(-1,1) }
                h[i] += amp * (a + (b-a)*Float(i%step)/Float(step))
            }
        }
        return Ridge(x0: -55*ratio, dx: spacing*ratio, h: h)
    }

    /// Cut each range in narrow vertical strips. The succession of pigments in a
    /// strip simulates loading a brush at the summit and running it dry downhill.
    func printRange(_ ridge: Ridge, ink: Int, lit: Int, veil: Int, fogY: Float, glow: Float) {
        let dark = pigment(ink), light = pigment(lit), mist = pigment(veil)
        let sun = pigment(0xffba76), sky = pigment(0xffe6a9)
        let tint = pigment(0xffb589)
        var last = [Vertex]()
        for i in ridge.h.indices {
            let x = ridge.x0 + Float(i)*ridge.dx, y = ridge.h[i]
            let side: Float = x < w*0.68 ? 1 : -1
            let g = glow*exp(-pow((x-w*0.68)/245,2))
            let grade = side * (ridge.y(x+18) - ridge.y(x-18)) / 36
            let edge = side * (ridge.y(x+3) - ridge.y(x-3)) / 6
            let l = ease(-0.8,1.7,grade+edge*0.33)*r(0.7,1.05)
            let mid = blend(dark,light,l)
            let base = blend(mid,tint,g)
            let rim = blend(base,sun,ease(-0.2,2.1,edge)*r(0.12,0.56))
            let foot = blend(mist,sky,g*0.82)
            let diff = max(fogY-y, 65)
            let f = ease(fogY-190,fogY+20,y)
            let fall = min(0.56,r(17,58)/diff)
            let shade = blend(dark,tint,g)
            func mark(_ d: Float, _ c: Ink) -> Vertex {
                let a = ease(0,1,d)
                return v(V(x,y+d*diff),blend(c,foot, f + (1-f)*a))
            }
            let next = [
                mark(0, rim),
                mark(r(0.3,2.4)/diff, base),
                mark(fall, blend(base,shade,0.66)),
                mark(0.72, blend(base,shade,0.93)),
                mark(1,foot),
                v(V(x, max(830,y+diff+1)),foot)
            ]
            if i > 0 && min(y,ridge.h[i-1]) < 824 {
                for k in 1..<next.count {
                    m.quad(last[k-1],next[k-1],next[k],last[k])
                }
            }
            last = next
        }
    }

    /// Broken wedge-shaped marks follow the direction of the rock faces.
    /// Each is tethered to two spots on the silhouette, with two ink loads.
    func stone(_ ridge: Ridge, shadow: Ink, hue: Ink, power: Float) {
        var x: Float = -42
        while x < w+42 {
            let a = V(x,ridge.y(x))
            let span = r(1,6)
            let b = V(x+span,ridge.y(x+span))
            let s: Float = x < w*0.68 ? 1 : -1
            let slope = (ridge.y(x+16)-ridge.y(x-16))/32
            let turn: Float = slope < 0 ? 1 : -1
            let dir = turn * r(0.025,0.28)
            let length = r(15,86)
            let diffuse = 1 - 0.6*exp(-pow((x-w*0.68)/250,2))
            let alpha = diffuse * power * r(0.2,1) * (1-ease(650,810,a.y)*0.82)
            let isLit = s * (slope + (b.y-a.y)*0.09) > 0.34
            let ink = isLit ? hue : shadow
            let c = wet(ink, alpha)
            let d = wet(c,alpha*r(0.15,0.78))
            let mid = V(dir*0.62, 1)*length*r(0.2,0.5)
            let tip = V(dir,1)*length
            m.quad(v(a,c),v(b,c),v(b+mid,d),v(a+mid,d))
            m.tri(v(a+mid,d),v(b+mid,d),v(a+tip,wet(c,0)))
            if r() < 0.57 {
                let p = a + V(r(-2,2),r(0,9))
                let e = p + (mid + V(0,4))*r(0.4,1.5)
                brush(p,e,r(0.42,1.5),0,wet(c,alpha*2.2))
            }
            if isLit && r() < 0.72 {
                brush(a,b,r(0.45,1.25),0.6,wet(pigment(0xffbb75),r(0.14,0.45)))
            }
            x += r(1.3,5.2)
        }
    }

    /// Tiny groves recede in groups. Vary the tree line as well as the rock
    /// underneath it, leaving bare stretches between groups of trees.
    func forest(_ ridge: Ridge, _ ink: Ink, _ scale: Float) {
        var x: Float = -40
        while x < w+40 {
            let h = r(3,11) * scale
            let count = Int(r(4,15))
            for j in 0..<count {
                let base = V(x,ridge.y(x)+2)
                let size = h * r(0.36,1.2) * (0.66 + 0.34*sin(.pi*Float(j)/Float(count)))
                let t = V(r(-0.11,0.11)*size,-size)
                let side = V(r(0.10,0.29)*size,0)
                let fog = ease(620,813,base.y)
                let air = max(0,(0.48-depth)*1.97)*exp(-pow((x-w*0.68)/239,2))
                let color = wet(blend(ink,pigment(0xffb88a),air),r(0.71,0.98)*(1-0.72*fog))
                let foot = wet(color,0.09)
                m.tri(v(base-side,foot),v(base+t,color),v(base+side,color))
                if size > 5 {
                    let k = base + 0.48*t
                    m.tri(v(k-side*0.76,color),v(base+t,color),v(k+side*0.79,color))
                    m.tri(v(base-side,color),v(base+t*0.71,color),v(base+side,foot))
                }
                x += r(1.4,3.2)*scale
            }
            x += r(2,21)*scale
        }
    }

    func vapor(_ x: Float, _ y: Float, _ size: Float, _ color: Ink, _ amount: Float) {
        haze(V(x,y),V(size,55),wet(color,amount*0.48))
        for _ in 0..<13 {
            let p = V(x+r(-0.69,0.69)*size,y+r(-20,20))
            let reach = r(0.21,0.71)*size
            haze(p,V(reach,r(3,24)),wet(color,amount*r(0.07,0.48)))
            if r() < 0.5 {
                let a = V(reach*0.68,0)
                let b = V(r(-0.3,0.3)*reach,r(0.5,2.6))
                let f = wet(color,0)
                let c = wet(color,amount*r(0.18,0.4))
                m.quad(v(p-a,f),v(p+b,c),v(p+a,f),v(p-b,c))
            }
        }
    }

    // Wind-shaped pines. Each limb carries a broad pad of broken ink over a
    // visibly articulated trunk. Stroke counts depend on projected size.
    func bough(_ p: V, _ radius: Float, _ ink: Ink, _ rim: Ink, _ coarse: Bool) {
        let n = coarse ? 8 : 15
        let h = radius * r(0.26,0.52)
        let tilt = r(-0.08,0.08)
        var prev = p - V(radius,0)
        let eye = p - V(0,h*0.31)
        let shade = blend(ink,pigment(0x070e2b),r(0.12,0.57))
        let high = blend(ink,rim,r(0.07,0.26))
        for i in 1...n {
            let t = Float(i)/Float(n)
            let x = t*2 - 1
            let a = sqrt(max(0,1-x*x))
            let next = p + V(x*radius,tilt*x*radius - h*a*r(0.63,1.28))
            let low = p + V((x-1/Float(n))*radius,h*a*r(-0.24,0.44) + tilt*x*radius)
            m.tri(v(prev,high),v(next,ink),v(eye,shade))
            m.tri(v(prev,ink),v(low,shade),v(next,ink))
            if !coarse && i < n && r() < 0.76 {
                let stem = next + V(-radius*0.13,h*0.26)
                let shoot = next + V(x*radius*r(0.12,0.27),-h*r(0.12,0.38))
                m.tri(v(stem,ink),v(shoot,r() < 0.7 ? high : rim),v(next+V(radius*0.04,h*0.18),ink))
                if r() < 0.6 { brush(prev,next,0.64,0,wet(rim,0.56)) }
            }
            prev = next
        }
    }

    func pine(_ p: V, _ h: Float, _ drift: Float, _ ink: Ink, _ rim: Ink) {
        let coarse = h < 61
        let count = coarse ? 6 : 10
        let lean = h*drift
        var trunk = p
        var side: Float = r() < 0.5 ? 1 : -1
        var width = h * r(0.044,0.076)
        let curve = r(-0.11,0.11)
        for j in 1...count {
            let t = Float(j)/Float(count)
            let mid = V(p.x + lean*t + h*(curve*sin(.pi*t*2)+r(-0.024,0.024)), p.y-h*t)
            let nextWidth = max(0.45,width*(1.035-0.34*t))
            brush(trunk,mid,width,nextWidth,ink)
            let bark = V((p.x < w*0.6 ? 1 : -1)*0.36,0)
            if !coarse {
                brush(trunk+bark*width,mid+bark*nextWidth,width*r(0.06,0.27),0.35,wet(rim,r(0.19,0.56)))
            }
            trunk = mid
            width = nextWidth
            if t < 0.23 { continue }
            let len = h*(1.18-t)*r(0.29,0.56)
            let knee = mid+V(side*len*0.61,r(-0.085,0.02)*h)
            let tip = knee+V(side*len*0.39,-h*r(0.02,0.11))
            brush(mid,knee,width*0.61,width*0.36,ink)
            brush(knee,tip,width*0.44,0.38,ink)
            let rad = max(1.2,(1.29-t)*h*r(0.19,0.34))
            bough(tip,rad,ink,rim,coarse)
            if !coarse && t < 0.82 {
                let twig = knee + V(-side*rad*0.15,-h*r(0.03,0.09))
                brush(knee,twig,width*0.34,0.49,ink)
                bough(twig,rad*r(0.53,0.87),ink,rim,false)
            }
            side *= -1
        }
        bough(trunk,h*r(0.1,0.18),ink,rim,coarse)
    }

    func foothills() {
        seed = 704
        depth = 0.54
        let bank = outline([
            (-0.07,590),(0.19,673),(0.26,716),(0.351,742),(0.405,781),(0.468,761),
            (0.49,776),(0.53,794),(0.602,801),(0.633,806),(0.72,802),(0.778,783),
            (0.834,715),(0.864,686),(0.888,710),(0.928,639),(1.06,535)
        ], roughness: 9, spacing: 3.7)
        printRange(bank, ink: 0x193355, lit: 0x385071, veil: 0x685682, fogY: 850, glow: 0.06)
        forest(bank,pigment(0x14284c),1.75)
        for _ in 0..<49 {
            let t = r(0,1)
            let u = t < 0.54 ? t*0.91 : t*0.54+0.454
            let x = u*w
            let p = V(x,bank.y(x)+3)
            pine(p,r(9,28)*max(0.51,(808-p.y)/60),r(-0.28,0.28),pigment(0x192b4f),pigment(0x955470))
        }
        vapor(w*0.34,763,253,pigment(0xe18a9d),0.29)
        vapor(w*0.79,798,289,pigment(0xff9c92),0.32)
        vapor(w*0.58,809,331,pigment(0xffac8d),0.48)
    }

    func promontory() -> Ridge {
        seed = 12613
        depth = 0.77
        var cliff = outline([
            (-0.05,557),(0.024,543),(0.053,605),(0.09,628),(0.15,639),(0.185,664),
            (0.195,681),(0.211,685),(0.225,728),(0.266,747),(0.29,774),(0.328,780),
            (0.375,810),(0.44,814),(0.457,841),(0.72,859),(0.762,819),(0.815,808),
            (0.849,773),(0.872,760),(0.892,722),(0.91,692),(0.936,670),
            (0.951,601),(0.972,579),(0.994,544),(1.06,501)
        ], roughness: 9, spacing: 2.9)
        for i in cliff.h.indices {
            let x = cliff.x0+Float(i)*cliff.dx
            let t = ease(78,30,abs(x-0.138*w))
            cliff.h[i] += (640+r(-1.6,1.6)-cliff.h[i])*t
        }
        printRange(cliff, ink: 0x0a1937, lit: 0x23365a, veil: 0x0a1937, fogY: 808, glow: 0)
        stone(cliff,shadow:pigment(0x020a1a),hue:pigment(0x566381),power:0.28)
        forest(cliff,pigment(0x0a1935),1.23)
        return cliff
    }

    func woodland(_ cliff: Ridge) {
        seed = 826
        let ink = pigment(0x09132b), rim = pigment(0xaa655c)
        var x: Float = -24
        while x < w+36 {
            let y = cliff.y(x)
            let d = abs(x-w*0.138)
            if y < 803 && d > 34 {
                let h = r(14,52)*max(0.33,1-ease(685,817,y))
                pine(V(x,y+4),h,r(-0.28,0.28),blend(ink,pigment(0x143654),r(0.05,0.46)),rim)
            }
            x += r(4,15)
        }
        depth = 0.81
        seed = 198
        let stands: [(Float,Float,Float)] = [
            (0.016,139,0.21),(0.043,86,0.22),(0.06,73,0.02),(0.094,37,-0.36),
            (0.192,74,0.22),(0.21,41,0.24),(0.233,56,0.22),(0.26,44,0.45),
            (0.314,30,0.3),(0.846,39,-0.42),(0.891,69,-0.28),(0.915,83,-0.24),
            (0.936,124,-0.14),(0.964,92,-0.49),(0.991,159,-0.25),(1.014,114,-0.3)
        ]
        for (u,h,d) in stands {
            pine(V(u*w,cliff.y(u*w)+10),h,d,ink,rim)
        }
    }

    func wash(_ p: V, _ half: V, _ c: Ink) {
        let d = V(half.x,-half.y)
        panel(p-half,p+d,p+half,p-d,c)
    }

    func lamp(_ p: V, _ size: Float, _ amber: Bool = false) {
        let c = amber ? Ink(1.38,0.90,0.31,1) : Ink(1.40,0.48,0.16,1)
        haze(p,V(repeating:size*9),wet(c,0.16))
        haze(p,V(repeating:size*3.7),wet(c,0.41))
        wash(p,V(0.74,1)*size,c)
        wash(p,V(0.34,0.71)*size,Ink(1.82,1.14,0.42,1))
    }

    func pavilion(_ origin: V, _ scale: Float, _ levels: Int) {
        let ink = pigment(0x09132b), slate = pigment(0x1a2542)
        let lacquer = pigment(0x652532), gold = pigment(0xf3a057)
        func point(_ x: Float, _ y: Float) -> V { origin + V(x,y)*scale }
        func line(_ x: Float, _ y: Float, _ u: Float, _ v: Float, _ width: Float, _ c: Ink) {
            brush(point(x,y),point(u,v),width*scale,width*scale,c)
        }
        func box(_ x: Float, _ y: Float, _ a: Float, _ b: Float, _ c: Ink) {
            wash(point(x,y),V(a,b)*scale,c)
        }
        let step: Float = 31
        let temple = levels > 1
        for j in 0..<levels {
            let top = j == levels-1
            let y = -Float(j)*step
            let reach = 61 - Float(j)*4.7
            let wall = 0.57*reach
            let ridge = y - (top ? 49 : 39)
            box(0,y-11,wall+1,15,ink)
            box(0,y-8,wall,6,lacquer)
            for k in -3...3 {
                let p = Float(k)*wall/3.55
                let on = r() > (temple ? 0.23 : 0.43)
                let warm = blend(pigment(0xd84a21),pigment(0xffce68),r(0.1,1))
                let paper = on ? warm : pigment(0x311f34)
                let wid = wall/9
                box(p,y-11,wid,6,paper)
                if on {
                    box(p,y-9,wid*0.8,3,blend(warm,gold,0.75))
                    haze(point(p,y-11),V(12,18)*scale,wet(warm,0.31))
                }
                if temple {
                    line(p,y-17,p,y-5,0.83,ink)
                    line(p-wid,y-13,p+wid,y-13,0.86,ink)
                }
            }
            let post = wall*1.13
            box(0,y-2,post+5,2.2,ink)
            line(-post-6,y-4,post+6,y-4,0.75,gold)
            box(0,y-19,post+7,3,ink)
            for sign: Float in [-1,1] {
                let side = sign*post
                box(side,y-12,1.35,11,ink)
                line(side,y-15,side+sign*9,y-22,1.5,ink)
                line(side-sign*5,y-16,side-sign*5,y-5,1.7,ink)
                if sign > 0 { line(side+1.4,y-17,side+1.4,y-6,0.84,gold) }
                let n = temple ? 22 : 7
                func edge(_ i: Int) -> (V,V) {
                    let t = Float(i)/Float(n)
                    let up = pow(t,5)
                    let a = point(sign*reach*t, ridge + (y-24-ridge)*pow(t,0.53) - 6*up)
                    let b = point(sign*reach*t, y-19-1.5*t-8.9*up)
                    return (a,b)
                }
                for i in 1...n {
                    let (a,b) = edge(i-1), (c,d) = edge(i)
                    let tile = blend(ink,slate,r(0,0.59))
                    m.quad(v(a,tile),v(b,ink),v(d,ink),v(c,tile))
                    brush(b,d,2.9*scale,2.9*scale,ink)
                    brush(b+V(0,0.9*scale),d+V(0,0.9*scale),scale,scale,lacquer)
                    if sign > 0 && (top || i > n/2) {
                        brush(a,c,1.27*scale,1.22*scale,wet(gold,0.81))
                    }
                    if temple && i > n/2 {
                        brush(a,b,0.86*scale,1.1*scale,wet(slate,0.96))
                        wash(b,V(0.51,0.61)*scale,wet(gold,0.87))
                    }
                }
                // Curled eave, suspended ornaments, outer lights.
                let corner = edge(n).1
                brush(corner,corner+V(3.1*sign,-5.9)*scale,2*scale,0.18,ink)
                let hanging = edge(n-2).1
                brush(hanging,hanging+V(0,9)*scale,0.94*scale,0.71*scale,ink)
                if temple {
                    lamp(hanging+V(0,9)*scale,1.46*scale,j%2==0)
                    let light = point(side+sign*4,y-11)
                    lamp(light,2.6*scale)
                    brush(light+V(0,2.5)*scale,light+V(0,5.6)*scale,0.8*scale,0.2,gold)
                }
            }
            if temple {
                for k in -7...7 {
                    let p = Float(k)*(post+4)/7
                    line(p,y-9,p,y-3,0.94,ink)
                }
                line(-post-6,y-8,post+6,y-8,1,ink)
                if top {
                    brush(point(0,ridge),point(0,ridge-39),3.3*scale,0.36*scale,ink)
                    box(0,ridge,5.6,2,ink)
                    for k in 1...9 {
                        let d = 5 - Float(k)*0.33
                        let ring = ridge-Float(k)*2.9
                        box(0,ring,d,0.84,ink)
                        box(d,ring,0.56,0.51,gold)
                    }
                    lamp(point(0,ridge-31),1.42*scale,true)
                }
            }
        }
    }

    func garland(_ a: V, _ b: V, _ sag: Float, _ size: Float) {
        let n = max(3, Int(distance(a,b)/size/9.5))
        var last = a
        for i in 1...n {
            let t = Float(i)/Float(n)
            let k = a + (b-a)*t + V(0,sag*4*t*(1-t))
            brush(last,k,0.95,0.95,pigment(0x10152e))
            if i < n {
                let p = k+V(0,size*r(1.4,2.6))
                brush(k,p,0.77,0.77,pigment(0x10152e))
                lamp(p,size*r(0.56,1.15),i%3 != 0)
            }
            last = k
        }
    }

    func stairs(_ foot: V) {
        let ink = pigment(0x090f2a)
        let stone = pigment(0x533a57)
        let rim = pigment(0xb4625c)
        var p = foot
        let delta = min(1,w/1500)
        for i in 0..<56 {
            let t = Float(i)/56
            let dir: Float = (i/14)%2 == 0 ? 1 : -1
            let dx: Float = delta*dir*(dir > 0 ? 5.3 : 3.7)
            let n = p+V(dx,2.97)
            let spread = V(16-6*t,0)
            panel(p-spread,p+spread,n+spread,n-spread,blend(ink,stone,r(0.11,0.43)))
            brush(n+spread,n-spread,2.1,2.1,ink)
            brush(n+spread,n-spread,1.04,0.12,wet(rim,r(0.49,0.89)))
            let rail = spread-V(0,5)
            brush(p+rail,n+rail,1.1,1.13,ink)
            if i%4 == 0 {
                brush(n+spread,n+rail,1.32,1.32,ink)
                lamp(n+rail,1.63*(1-0.35*t),i%8 == 0)
            }
            p = n
        }
    }

    /// A second impression of dry brush in front of the cliff wash breaks up
    /// the dark paper. Houses rest on small cribbed terraces above the water.
    func terrace(_ x: Float, _ y: Float, _ scale: Float) {
        let span = 41*scale
        let shade = pigment(0x080e24), cool = pigment(0x152241)
        let a = V(x-span,y), b = V(x+span,y)
        let d = V(0,scale*80)
        m.quad(v(a,shade),v(b,cool),v(b+d,wet(cool,0)),v(a+d,wet(shade,0)))
        brush(a,b,3.7,3.7,shade)
        brush(a,b,0.43,1.09,pigment(0xa36260))
        for i in -2...2 {
            let p = V(x+span*Float(i)*0.42,y)
            brush(p,p+d*0.84,scale*4.7,scale*1.43,shade)
            brush(p,p+V(-span*0.36,span*0.47),scale*2.8,0.19,cool)
        }
    }

    func undergrowth(_ cliff: Ridge) {
        depth = 0.82
        seed = 3969
        for _ in 0..<555 {
            let x = (r() < 0.62 ? r(-0.03,0.32) : r(0.846,1.03))*w
            let y = r(cliff.y(x)+14,818)
            let c = blend(pigment(0x060d28),pigment(0x233558),r())
            let d = V(r(-4,3),r(-23,-5))
            let p = V(x,y)
            let a = wet(c,r(0.24,0.61))
            m.tri(v(p-V(9,0),wet(c,0)),v(p+d,a),v(p+V(5,0),wet(c,0)))
            if r() < 0.41 {
                let q = p + d*0.74
                brush(q-V(6,1),q+V(4,0),0.37,2.1,a)
            }
        }
        for _ in 0..<21 {
            let x = (r() < 0.61 ? r(-0.05,0.25) : r(0.89,1.03))*w
            let y = min(817,max(745,cliff.y(x)+65))
            pine(V(x,y),r(23,53),r(-0.27,0.28),pigment(0x070f28),pigment(0x845477))
        }
    }

    func village(_ cliff: Ridge) {
        seed = 11373
        depth = 0.83
        let axis = w*0.138
        let size = min(1.04,0.64+w*0.00023)
        let foot = V(axis,643)
        let ink = pigment(0x070e23)
        stairs(foot)
        for i in 0..<8 {
            let y = 641-Float(i)*1.71
            let d = size*(57-Float(i)*2)
            brush(V(axis-d,y),V(axis+d,y),2,2,ink)
            brush(V(axis-d,y),V(axis+d,y),0.11,0.96,pigment(0x86404b))
        }
        pavilion(foot - V(0,11),size,5)
        let houses: [(Float,Float)] = [
            (0.038,0.5),(0.066,0.36),(0.188,0.31),(0.193,0.47),(0.224,0.34),
            (0.268,0.53),(0.3,0.27),(0.323,0.41),(0.355,0.24),
            (0.805,0.24),(0.825,0.37),(0.85,0.29),(0.868,0.43),
            (0.895,0.52),(0.95,0.33),(0.982,0.44)
        ]
        for (u,s) in houses {
            let x = u*w
            let y = min(816,cliff.y(x)+s*20)
            terrace(x,y,s)
            pavilion(V(x,y),s,1)
        }
        let connections: [[V]] = [
            [V(0.013*w,568),V(0.067*w,600),V(axis-41*size,592)],
            [V(axis+41*size,599),V(0.212*w,660),V(0.264*w,737),V(0.344*w,776)],
            [V(-15,693),V(0.073*w,664),V(axis-13,641)],
            [V(0.817*w,797),V(0.875*w,726),V(0.923*w,681),V(0.968*w,594),V(1.008*w,621)]
        ]
        for row in connections {
            for i in 1..<row.count {
                let a = row[i-1], b = row[i]
                garland(a,b,min(31,abs(b.x-a.x)*0.27),r(1.19,1.91))
                if i < row.count-1 {
                    brush(b-V(0,4),V(b.x,max(b.y,cliff.y(b.x))+10),1.39,2.4,ink)
                }
            }
        }
        for _ in 0..<38 {
            let u = r() < 0.52 ? r(-0.03,0.327) : r(0.843,1.03)
            let y = r(max(735,cliff.y(u*w)+5),812)
            if y > 811 { continue }
            let s = r(0.18,0.45)
            terrace(w*u,y,s)
            pavilion(V(w*u,y),s,1)
            for j in 0..<Int(r(2,8)) {
                lamp(V(w*u+Float(j)*3.9,y+r(0,5)),r(0.37,0.96),r()<0.76)
            }
        }
    }

    func sail(_ u: Float, _ scale: Float, _ direction: Float) {
        let ink = pigment(0x0b122b)
        func p(_ x: Float, _ y: Float) -> V { V(w*u,815) + V(direction*x,y)*scale }
        panel(p(-29,-9),p(34,-11),p(21,0),p(-20,0),ink)
        brush(p(-30,-10),p(34,-12),scale,scale,pigment(0xf39052))
        brush(p(-3,0),p(-3,-68),2.48*scale,0.84*scale,ink)
        brush(p(20,-9),p(20,-44),1.45*scale,0.62*scale,ink)
        for k in 0...1 {
            let x: Float = k == 0 ? -2 : 20
            let h: Float = k == 0 ? 50 : 29
            var a = p(x,-h-14), b = a
            for i in 1...7 {
                let t = Float(i)/7
                let y = -14-h*(1-t)
                let c = p(x-0.5*h*pow(t,0.43),y)
                let d = p(x+0.12*h*sin(t*3.1),y-2*t)
                m.quad(v(a,ink),v(b,pigment(0x842c35)),v(d,pigment(0xb84228)),v(c,ink))
                brush(c,d,1.41*scale,1.41*scale,ink)
                brush(a,c,1.38*scale,1.38*scale,pigment(0xff9e4d))
                a = c
                b = d
            }
        }
        brush(p(-3,-67),p(14,-61),3.4*scale,0.15,pigment(0xaf3235))
        lamp(p(25,-11),2.49*scale,true)
        lamp(p(-19,-13),2.11*scale,false)
    }

    func draw() -> Mesh {
        m.vertices.reserveCapacity(380000)
        depth = 0.02
        var snow = outline([
            (-0.05,445),(0.04,516),(0.114,424),(0.158,451),(0.184,443),(0.215,473),
            (0.259,450),(0.284,504),(0.318,521),(0.351,489),(0.385,437),(0.418,482),
            (0.481,510),(0.509,545),(0.554,502),(0.607,574),(0.624,594),(0.66,602),(0.691,618),(0.731,592),(0.754,573),
            (0.787,503),(0.803,515),(0.849,451),(0.912,506),(0.948,436),(1.06,480)
        ], roughness: 19, spacing: 2.7)
        for i in snow.h.indices {
            let dx = snow.x0 + Float(i)*snow.dx - w*0.68
            let radius: Float = min(117,w*0.096) + 6
            if abs(dx) < radius {
                let rim = 464 + sqrt(radius*radius - dx*dx)
                snow.h[i] = max(snow.h[i],rim + 0.34*abs(snow.h[i]-rim))
            }
        }
        printRange(snow, ink: 0xaf7592, lit: 0xffba8e, veil: 0xffca9b, fogY: 655, glow: 0.74)

        stone(snow, shadow: pigment(0x8c5a88), hue: pigment(0xffebb6), power: 0.22)
        vapor(w*0.41,528,279,pigment(0xffc098),0.47)
        vapor(w*0.7,624,314,pigment(0xffdd9b),0.51)
        vapor(w*0.88,530,175,pigment(0xffb890),0.41)

        seed = 528
        depth = 0.10
        let pass = outline([
            (-0.05,510),(0.036,438),(0.054,424),(0.105,486),(0.133,496),(0.155,472),
            (0.215,532),(0.267,506),(0.291,473),(0.307,470),(0.378,567),(0.407,553),
            (0.445,571),(0.475,551),(0.506,591),(0.572,634),(0.589,611),(0.645,638),
            (0.699,621),(0.719,604),(0.748,616),(0.805,569),(0.861,547),(0.909,459),
            (0.923,436),(0.933,431),(1.05,587)
        ], roughness: 23, spacing: 2.4)
        printRange(pass, ink: 0x775584, lit: 0xcf808c, veil: 0xf6b699, fogY: 704, glow: 0.49)

        stone(pass, shadow: pigment(0x4f4275), hue: pigment(0xffb683), power: 0.26)
        forest(pass,pigment(0x785885),0.71)
        vapor(w*0.16,519,240,pigment(0xf6a592),0.37)
        vapor(w*0.36,594,218,pigment(0xffbea0),0.42)
        vapor(w*0.78,618,215,pigment(0xffb38e),0.53)
        vapor(w*0.56,669,324,pigment(0xffd092),0.56)

        seed = 754
        depth = 0.21
        let spires = outline([
            (-0.06,531),(0.037,425),(0.055,373),(0.078,391),(0.11,506),(0.136,540),
            (0.182,518),(0.199,438),(0.216,417),(0.229,447),(0.238,505),(0.258,526),
            (0.272,577),(0.297,533),(0.327,579),(0.359,614),(0.405,640),
            (0.434,615),(0.455,640),(0.493,629),(0.519,676),(0.578,688),(0.664,741),
            (0.713,691),(0.737,680),(0.755,659),(0.772,602),(0.819,574),(0.844,466),
            (0.854,448),(0.879,479),(0.904,562),(0.937,596),(1.06,412)
        ], roughness: 28, spacing: 2.6)
        printRange(spires, ink: 0x3d3e6d, lit: 0x99648b, veil: 0xd9969b, fogY: 756, glow: 0.32)

        stone(spires, shadow: pigment(0x233464), hue: pigment(0xff9677), power: 0.25)
        forest(spires,pigment(0x46406d),1.02)
        vapor(w*0.15,558,215,pigment(0xd58491),0.5)
        vapor(w*0.12,589,154,pigment(0xf9948b),0.35)
        vapor(w*0.34,642,245,pigment(0xe79891),0.51)
        vapor(w*0.87,578,241,pigment(0xed9693),0.4)
        vapor(w*0.79,672,315,pigment(0xf69c8e),0.46)
        vapor(w*0.61,721,296,pigment(0xffb992),0.66)

        seed = 12752
        depth = 0.4
        let headlands = outline([
            (-0.05,443),(0.078,546),(0.149,613),(0.198,625),(0.222,576),
            (0.244,557),(0.255,569),(0.276,641),(0.301,627),(0.318,592),
            (0.329,607),(0.36,694),(0.409,712),(0.454,741),(0.534,774),
            (0.6,792),(0.646,808),(0.738,751),(0.771,743),(0.793,702),(0.807,697),
            (0.841,628),(0.882,564),(0.891,513),(0.908,489),(0.928,406),(0.949,400),
            (0.966,460),(1.055,505)
        ], roughness: 21, spacing: 2.9)
        printRange(headlands, ink: 0x202f59, lit: 0x425578, veil: 0xa07991, fogY: 814, glow: 0.16)
        stone(headlands, shadow: pigment(0x121b41), hue: pigment(0xda7b74), power: 0.21)
        forest(headlands,pigment(0x252d56),1.47)
        vapor(w*0.26,713,211,pigment(0xa47394),0.52)
        vapor(w*0.91,630,180,pigment(0x9b6691),0.49)
        vapor(w*0.84,701,218,pigment(0xcd8595),0.33)
        vapor(w*0.51,779,368,pigment(0xec938e),0.57)

        foothills()
        let cliff = promontory()
        woodland(cliff)
        undergrowth(cliff)
        village(cliff)
        depth = 0.97
        sail(0.505,0.71,1)
        sail(0.569,0.39,1)
        sail(0.728,0.64,-1)
        return m
    }
}
