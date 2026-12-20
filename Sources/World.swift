import simd
import Foundation

struct Mote {
    var p, v: V
    var born, life, radius: Float
    var kind: Int
}
struct Call {
    var p: V
    var born: Float
    var kind: Int
}

final class World {
    var width: Float = 1600
    var clock = 0.0
    var t: Float { Float(clock) }
    var frame = Frame()
    var score = Score()
    var didChange: (() -> Void)?
    var onNote: ((Int,Int,Float,Float) -> Void)?
    var undoStack = [[Phrase]]()
    var redoStack = [[Phrase]]()
    var guests = [Swimmer(),Swimmer(),Swimmer()]
    var players = [Swimmer]()
    var motes = [Mote]()
    var calls = [Call]()
    var path = [V]()
    var pathLength: Float = 0
    var lastPenTone = -10.0
    var lastPenPoint = V.zero
    var lastDegree = -1
    var penKind = 0
    var pointer: V?
    var lean = V.zero
    var attention = V.zero
    var lastCall = -10.0
    var seed: UInt32 = 1324
    var joined: Float = 0
    var hover: Float = 0
    var eclipseStart = -100.0
    var eclipseAge: Float { Float(clock-eclipseStart) }
    var inFlight: Bool { eclipseAge < 32 }
    var formation: Float = 0
    var lastBeat = -1
    var gathering = false
    var inputCount = 0
    var showPaths = false
    var inspecting = false
    var tug: Tug?
    var focusPoint = V.zero
    var callWeight: Float = 0

    init() {
        guests[0].kind = 0
        guests[1].kind = 1
        guests[2].kind = 4
        for (i,s) in guests.enumerated() { s.phase = 1.67*Float(i)+0.9 }
    }

    func random() -> Float {
        seed = seed &* 1664525 &+ 1013904223
        return Float(seed >> 8)/16777216
    }

    func resize(_ w: Float) {
        guard w > 0 && w != width else { return }
        let ratio = w/width
        attention.x *= ratio
        focusPoint.x *= ratio
        lastPenPoint.x *= ratio
        pointer?.x *= ratio
        for i in path.indices { path[i].x *= ratio }
        for i in calls.indices { calls[i].p.x *= ratio }
        for i in motes.indices { motes[i].p.x *= ratio }
        for s in guests + players {
            s.previous.x *= ratio
            for i in s.wake.indices { s.wake[i].x *= ratio }
        }
        width = w
    }

    func choose(_ kind: Int) {
        score.kind = kind
        didChange?()
    }
    func switchSound() {
        score.muted.toggle()
        didChange?()
    }
    func restore(_ newScore: Score) {
        finishTug(commit:false)
        guard newScore.valid else { return }
        score = newScore
        undoStack.removeAll()
        redoStack.removeAll()
        rebuild()
        joined = score.parts.isEmpty ? 0 : 1
    }
    func rebuild() {
        players = score.parts.enumerated().map { _, part in
            let s = Swimmer()
            s.kind = part.kind
            var progress = (clock-Double(part.offset)*pulse).truncatingRemainder(dividingBy:cycle)
            if progress < 0 { progress += cycle }
            s.born = clock-progress
            s.lastNote = Int(progress/pulse)
            s.lastAnswer = s.lastNote
            s.opacity = 1
            return s
        }
        path.removeAll()
        let previousBeat = lastBeat
        lastBeat = Int(clock/pulse)
        step(0)
        lastBeat = previousBeat
    }
    func snapshot() {
        undoStack.append(score.parts)
        if undoStack.count > 48 { undoStack.removeFirst() }
        redoStack.removeAll()
    }
    func undo() {
        finishTug(commit:false)
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(score.parts)
        score.parts = prev
        rebuild()
        didChange?()
    }
    func redo() {
        finishTug(commit:false)
        guard let next = redoStack.popLast() else { return }
        undoStack.append(score.parts)
        score.parts = next
        rebuild()
        didChange?()
    }
    func clear() {
        finishTug(commit:false)
        if !score.parts.isEmpty { snapshot() }
        for s in players { burst(s.body[13],s.kind,count:42,velocity:175) }
        score.parts.removeAll()
        players.removeAll()
        path.removeAll()
        calls.removeAll()
        didChange?()
    }
    func eclipse() {
        if inFlight {
            // Send the shadow home. Never jump into the middle of totality.
            if eclipseAge >= 9 && eclipseAge < 22 { eclipseStart = clock-22 }
            else if eclipseAge < 9 { eclipseStart = clock-Double(32-eclipseAge*10/9) }
            return
        }
        eclipseStart = clock
        onNote?(0,4,0,0.88)
        burst(V(width*0.68,464),4,count:125,velocity:360)
    }

    func burst(_ p: V, _ kind: Int, count: Int, velocity: Float) {
        for _ in 0..<count where motes.count < 2300 {
            let v = direction(random()*tau)*(velocity*(0.25+random()*0.75))
            motes.append(Mote(p:p,v:v,born:t,life:0.45+1.8*random(),radius:0.65+random()*2.9,kind:kind))
        }
    }
    func sound(at p: V, kind: Int, strength: Float) {
        let degree = min(14,max(0, Int((1+(1-clamp01(p.y/1000))*12).rounded())))
        onNote?(degree,kind,clamp01(p.x/width)*1.7-0.85,strength)
    }

    func begin(_ p: V) {
        pointer = p
        inputCount += 1
        path = [p]
        pathLength = 0
        penKind = score.kind
        lastPenPoint = p
        lastPenTone = clock
        lastDegree = Int(p.y/83)
        burst(p,penKind,count:25,velocity:104)
        sound(at:p,kind:penKind,strength:0.92)
    }
    func drag(_ p: V) {
        pointer = p
        guard let last = path.last else { return }
        let d = simd_distance(last,p)
        guard d >= 2 else { return }
        if path.count >= 1024 {
            path = stride(from:0,to:path.count,by:2).map { path[$0] }
        }
        path.append(p)
        pathLength += d
        burst(p,penKind,count:min(10,1+Int(d/6)),velocity:58)
        let degree = Int(p.y/83)
        if clock-lastPenTone > 0.115 && (degree != lastDegree || simd_distance(lastPenPoint,p)>108) {
            sound(at:p,kind:penKind,strength:0.74)
            lastPenTone = clock
            lastPenPoint = p
            lastDegree = degree
        }
    }
    func end(_ p: V) {
        guard !path.isEmpty else { return }
        drag(p)
        defer { path.removeAll(keepingCapacity:true) }
        let beat = Int(ceil(clock/pulse))
        guard pathLength >= 30, let phrase = Phrase(path:path,width:width,kind:penKind,offset:beat%32) else {
            attention = p
            lastCall = clock
            if calls.count >= 32 { calls.removeFirst() }
            calls.append(Call(p:p,born:t,kind:penKind))
            burst(p,penKind,count:52,velocity:146)
            return
        }
        snapshot()
        if score.parts.count == Score.limit {
            let old = players.removeFirst()
            score.parts.removeFirst()
            burst(old.body[10],old.kind,count:56,velocity:145)
        }
        score.parts.append(phrase)
        let s = Swimmer()
        s.kind = phrase.kind
        s.born = Double(beat)*pulse
        players.append(s)
        burst(path[0],penKind,count:58,velocity:170)
        score.kind = (penKind+1)%5
        didChange?()
    }

    private func wander(_ i: Int, _ time: Float) -> V {
        switch i {
        case 0:
            let x = width*(0.465 - 0.315*sin(time*0.24+0.375))
            return V(x,398+98*sin(time*0.39-0.18))
        case 1:
            return V(width*(0.526+0.242*sin(time*0.295+1.99)),519+88*sin(time*0.59+1.92))
        default:
            return V(width*(0.478+0.274*sin(time*0.213-1.02)),208+41*sin(time*0.48-1.1))
        }
    }

    private func orbit(_ i: Int, _ count: Int, _ time: Float) -> V {
        let a = time*0.56 + tau*Float(i)/Float(count)
        let r: Float = 280+38*sin(3*a-time*0.69)
        return V(width*0.68+min(width*0.229,400)*cos(a),464+r*sin(a))
    }

    func advance(_ seconds: Double) {
        let n = max(1,Int(ceil(seconds*90)))
        let dt = seconds/Double(n)
        for _ in 0..<n { step(dt) }
    }

    private func step(_ delta: Double) {
        clock += delta
        let dt = Float(delta)
        let age = eclipseAge
        let night = ramp(0,8,age)*(1-ramp(23,32,age))
        let eclipse = ramp(1,9,age)*(1-ramp(22,31,age))
        let flash = expf(-powf((age-9)*2.4,2)) + expf(-powf((age-22)*2.4,2))
        let focus = gathering ? Float(1) : 0
        let goal = pointer.map { ($0/V(width,1000)-V(repeating:0.5))*2 } ?? .zero
        lean += (goal-lean)*min(1,dt*2.4)
        hover += (focus-hover)*min(1,dt*3.5)
        joined += ((players.isEmpty ? 0 : Float(1))-joined)*min(1,dt*1.35)
        let targetFormation = ramp(1.5,10,age)*(1-ramp(20,30,age))
        formation += (targetFormation-formation)*min(1,dt*3)
        let energy = min(1,night*0.7+Float(players.count)*0.085+(path.isEmpty ? 0 : 0.19))
        frame = Frame(width:width,time:t,lean:lean,night:night,eclipse:eclipse,flash:flash,energy:energy)

        let beat = Int(clock/pulse)
        if beat != lastBeat {
            lastBeat = beat
            if night > 0.2 && beat%2 == 0 {
                let melody = [0,5,8,12,9,7,5,3,2,6,9,13,12,10,7,4]
                onNote?(melody[(beat/2)%16],beat%4 == 0 ? 4:2,sinf(t),0.64*night)
            } else if players.isEmpty && beat%4 == 0 && path.isEmpty {
                let notes = [5,8,10,9,4,7,9,6,3,5,10,12,9,8,5,3]
                onNote?(notes[(beat/4)%16],beat%8 == 0 ? 0:1,0.58*sinf(t),0.52)
            }
        }
        if gathering, let pointer { attention = pointer }
        let desired = max(hover,1-ramp(0,4,Float(clock-lastCall)))*0.84
        if callWeight < 0.004 { focusPoint = attention }
        callWeight += (desired-callWeight)*min(1,dt*3.2)
        focusPoint += (attention-focusPoint)*min(1,dt*4)
        let count = guests.count+players.count
        for (i,s) in guests.enumerated() {
            let x = Float(i)
            let p = wander(i,t), q = wander(i,t+0.04)
            let radius = 72+54*x
            let center = focusPoint
            let attraction = callWeight
            let drift = center + direction(t*0.98+2.1*x)*radius
            let aim = p+(drift-p)*attraction
            let heading = (q-p)*(1-attraction) + perp(drift-center)*0.04*attraction
            let full: Float = i == 0 ? min(628,width*0.40) : (i == 1 ? 303:184)
            let normal = full*(1-joined*0.57)
            let size = normal+(min(355,full)-normal)*formation
            let echo = score.parts.contains { $0.kind == s.kind }
            let fade: Float = echo ? 0.86 : 0.45
            s.opacity = 1 - joined*fade*(1-formation)*(1-attraction)
            let o = orbit(i,count,t)
            let head = aim+(o-aim)*formation
            var tangent = heading*(1-formation)+(orbit(i,count,t+0.04)-o)*formation
            if !s.fresh && dt>0 && (attraction>0.04 || formation>0.04) {
                tangent = head-s.previous
            }
            s.move(head:head,tangent:tangent,size:size,dt:dt)
        }
        for (i,s) in players.enumerated() {
            let part = score.parts[i]
            let elapsed = clock-s.born
            let seconds = max(0,elapsed.truncatingRemainder(dividingBy:cycle))
            let p = part.location(seconds,width)
            let q = part.location((seconds+0.038).truncatingRemainder(dividingBy:cycle),width)
            let u = Float(elapsed)
            let o = orbit(i+guests.count,count,t)
            let follow = formation*ramp(1.8,4,u)
            let head = p+(o-p)*follow
            let tangent = (q-p)*(1-follow)+(orbit(i+guests.count,count,t+0.038)-o)*follow
            let rest = ramp(Float(part.duration),Float(part.duration)+1.3,Float(seconds))*(1-ramp(Float(cycle)-1.25,Float(cycle),Float(seconds)))
            let scale = 1-0.39*rest*(1-follow)
            s.opacity = max(s.opacity,ramp(0,0.48,u))
            let grow = max(s.opacity,0.1)
            s.move(head:head,tangent:tangent,size:part.size*scale*grow,dt:dt)
            let note = Int(seconds/pulse)
            // A short, solitary call gets a quiet answer in the other half
            // of the bar. The answer moves one scale step lower.
            if players.count == 1 && part.steps <= 12 && elapsed >= 0 && note != s.lastAnswer {
                s.lastAnswer = note
                let j = note-16
                if j >= 0 && j <= part.steps && part.accent(j)>0 && night<0.5 {
                    let guest = guests[(part.kind+1)%guests.count]
                    let point = part.point(Float(j)/Float(part.steps),width)
                    sound(at:V(guest.body[0].x,point.y+83),kind:guest.kind,strength:part.accent(j)*0.57)
                    burst(guest.body[0],guest.kind,count:20,velocity:102)
                }
            }
            if elapsed >= 0 && note != s.lastNote {
                s.lastNote = note
                if note <= part.steps {
                    let strength = part.accent(note)
                    if strength > 0 {
                        let at = part.point(Float(note)/Float(part.steps),width)
                        sound(at:at,kind:s.kind,strength:strength)
                        burst(head,s.kind,count:11,velocity:84)
                    }
                }
            }
        }
        for i in motes.indices {
            motes[i].v *= max(0,1-1.24*dt)
            motes[i].v.y -= 13*dt
            motes[i].p += motes[i].v*dt
        }
        let now = t
        motes.removeAll { now-$0.born > $0.life }
        calls.removeAll { now-$0.born > 15 }
    }
}
