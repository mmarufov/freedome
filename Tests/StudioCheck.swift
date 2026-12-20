import Foundation
import MetalKit
import simd

func check(_ ok: @autoclosure () -> Bool, _ name: String) {
    precondition(ok(),name)
    print("PASS",name)
}
func trace(_ scene: World,_ k:Int) {
    let w = scene.width
    let offset = Float(k)*1.204
    let center = 310+Float(k%4)*102
    for i in 0...90 {
        let u = Float(i)/90
        var p = V(w*(0.095+0.78*u),center + sinf(7.26*u+offset)*162)
        if k%2 == 1 { p.x = w-p.x }
        if i == 0 { scene.begin(p) }
        else if i == 90 { scene.end(p) }
        else { scene.drag(p) }
        scene.advance(1/120)
    }
}

func logic() throws {
    let world = World()
    var tones = [(Int,Int,Float,Float)]()
    world.onNote = { tones.append(($0,$1,$2,$3)) }
    world.advance(0)
    tones.removeAll()
    world.begin(V(204,740))
    check(tones.count == 1,"zero-step response on contact")
    world.end(V(206,741))
    check(world.calls.count == 1 && world.players.isEmpty,"tap separated from stroke")
    let pos = world.guests[0].body[0]
    world.advance(1/60)
    check(simd_distance(world.guests[0].body[0],pos) < 48,"tap attracts gradually")
    world.advance(0.7)
    world.begin(V(200,740))
    world.drag(V(300,300))
    world.drag(V(940,300))
    world.drag(V(940,530))
    world.end(V(798,308))
    let part = world.score.parts[0]
    check(part.valid && part.point(0,1600) == V(200,740) && simd_distance(part.point(1,1600),V(798,308))<0.01,"hook endpoints survived resampling")
    let player = world.players[0]
    let begin = player.born
    var maxDelta: Float = 0
    var pitches = [[Int]]()
    for j in 0..<2 {
        let base = begin+Double(j)*cycle
        tones.removeAll()
        for i in 0...128 {
            let u = Double(i)/128
            world.advance(base+u*part.duration-world.clock+0.000001)
            maxDelta = max(maxDelta,simd_distance(player.body[0],part.point(Float(u),world.width)))
        }
        pitches.append(tones.map { $0.0 })
    }
    check(maxDelta<0.03,"head retraces 129 hook samples on two cycles, max error \(maxDelta) art units")
    check(pitches[0] == pitches[1] && Set(pitches[0]).count >= 3,"melody repeats, degrees \(pitches[0])")
    let anchor = part.point(0.5,world.width)
    check(world.startTug(anchor),"select nearest position on the phrase")
    world.pull(anchor+V(4,-182))
    check(world.score.parts[0].points[64].y < part.points[64].y-0.17,"local retuning updates live")
    world.finishTug(commit:false)
    check(world.score.parts[0] == part,"cancel retuning")
    _ = world.startTug(anchor)
    world.pull(anchor+V(4,-182))
    world.finishTug(commit:true)
    let warped = world.score.parts[0]
    check(warped != part && warped.steps == part.steps && warped.valid,"retuning preserves duration")
    world.undo()
    check(world.score.parts[0] == part,"retuning is undoable")
    world.resize(1180)
    world.advance(0)
    check(abs(world.players[0].body[0].x - Float(798)*1180/1600) < 0.03,"normalized replay after resize")
    world.clear()
    world.undo()
    check(world.players.count == 1 && world.players[0].size>0,"clear is undoable with renderable restored body")
    world.redo()
    check(world.players.isEmpty,"redo")
    for i in 0..<8 { trace(world,i) }
    check(world.players.count == 7 && world.score.valid,"voice limit and rollover")
    world.undo()
    check(world.players.count == 7 && world.players[0].kind == 1,"undo restores displaced voice")
    let f = URL(fileURLWithPath:".context/tmp/roundtrip.vesper")
    try world.score.write(f)
    let score = try Score.read(f)
    check(score == world.score,"exact round trip")
    var invalid = score
    invalid.kind = 5
    try JSONEncoder().encode(invalid).write(to:f)
    let rejected = try? Score.read(f)
    check(rejected == nil,"out-of-range voice rejected")
    try Data(repeating:32,count:512001).write(to:f)
    let oversized = try? Score.read(f)
    check(oversized == nil,"oversized document rejected")
    try FileManager.default.removeItem(at:f)
    world.clear()
    world.begin(.zero)
    for i in 1...9000 { world.drag(V(Float(i%2)*1160,Float(i%987))) }
    check(world.motes.count<=2300 && world.path.count<=1024,"input and particles bounded under 9,000-event zigzag")
    world.end(V(720,453))
    world.advance(0.8)
    world.eclipse()
    world.advance(11)
    check(world.frame.eclipse == 1 && world.formation > 0.95,"eclipse reaches totality")
    world.advance(22)
    check(world.frame.night == 0 && world.frame.eclipse == 0 && !world.inFlight && world.motes.count < 150,"natural return and particle retirement")
    let short = World()
    short.advance(0)
    short.begin(V(440,400))
    short.end(V(510,338))
    short.advance(5.72)
    var replies = 0
    short.onNote = { _,_,_,_ in replies += 1 }
    short.advance(2.5)
    check(replies >= 2, "short solo receives an answer")
    let instrument = World()
    for study in Study.allCases {
        instrument.study(study)
        precondition(instrument.score.valid && instrument.players.count >= 3)
    }
    instrument.undo()
    check(instrument.players.count == 5,"three authored studies and undo")
    var plucked = [Int]()
    instrument.onNote = { _,kind,_,_ in plucked.append(kind) }
    instrument.strum(from:V(0,400),to:V(1600,400))
    check(Set(plucked).count == 5,"one fast sweep plucks all five strings")
    instrument.strum(from:V(1600,400),to:V(0,400))
    check(plucked.count == 5,"debounce rejects immediate chatter")
    instrument.advance(0.14)
    plucked.removeAll()
    instrument.strum(from:V(1600,400),to:V(0,400))
    check(plucked.count == 5,"second sweep after cooldown")
    var maxStretch: Float = 0
    for k in 0..<640 {
        world.advance(1/60)
        let s = world.players[0]
        for i in 1...48 {
            maxStretch = max(maxStretch,abs(simd_distance(s.body[i-1],s.body[i])-s.size/48))
        }
        if k%12 == 0 {
            let m = world.paint()
            precondition(m.vertices.allSatisfy { $0.p.x.isFinite && $0.p.y.isFinite && $0.uv.x.isFinite && $0.uv.y.isFinite })
        }
    }
    check(maxStretch<0.0003,"640-frame spine and finite mesh stress, peak rest-length error \(maxStretch)")
}

@MainActor
func render(_ renderer: Renderer) throws {
    let dir = URL(fileURLWithPath:".context/tmp/frames")
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    let scene = World()
    func picture(_ name: String, controls: Bool = false, guide: Bool = false) throws {
        let target = try renderer.target(Int(scene.width),1000)
        let c = try renderer.draw(scene.frame,mesh:scene.paint(),to:target)
        c.waitUntilCompleted()
        if let error = c.error { throw error }
        let path = dir.appendingPathComponent(name+".png")
        try Renderer.write(target,to:path)
        if controls {
            let ui = Interface(world:scene)
            let size = NSSize(width:CGFloat(scene.width)*0.8,height:800)
            ui.frame = NSRect(origin:.zero,size:size)
            ui.guide = guide
            let image = NSImage(size:size)
            image.lockFocusFlipped(true)
            NSImage(contentsOf:path)!.draw(in:ui.bounds,from:.zero,operation:.copy,fraction:1,respectFlipped:true,hints:nil)
            let plane = NSImage(size:size)
            plane.lockFocusFlipped(true)
            ui.draw(ui.bounds)
            plane.unlockFocus()
            plane.draw(in:ui.bounds,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
            image.unlockFocus()
            let png = NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!
            try png.write(to:path)
        }
    }
    scene.advance(0.2)
    try picture("opening",controls:true)
    try picture("guide",controls:true,guide:true)
    scene.resize(1150)
    scene.advance(0.2)
    try picture("narrow")
    scene.resize(1600)
    scene.advance(0.25)
    trace(scene,0)
    scene.advance(2)
    try picture("one")
    for i in 1..<4 { trace(scene,i) }
    scene.eclipse()
    scene.advance(12)
    try picture("eclipse")
    for i in 4..<7 { trace(scene,i) }
    try picture("all")
    scene.advance(22)
    try picture("day")
    scene.study(.rain)
    scene.advance(0.3)
    scene.gathering = true
    scene.strum(from:V(0,430),to:V(1600,430))
    scene.advance(0.05)
    try picture("harp")
    print("PASS eight scene captures including composited AppKit interface")
}

func benchmark(_ renderer: Renderer, voices: Int) throws {
    let target = try renderer.target(1920,1200)
    let scene = World()
    for k in 0..<voices { trace(scene,k) }
    if voices > 0 { scene.eclipse(); scene.advance(10) }
    var gpu = [Double](), cpu = [Double](), total = [Double]()
    var verts = 0
    for index in 0..<200 {
        try autoreleasepool {
            let t0 = CACurrentMediaTime()
            scene.advance(1/60)
            let mesh = scene.paint()
            let cmd = try renderer.draw(scene.frame,mesh:mesh,to:target)
            let t1 = CACurrentMediaTime()
            cmd.waitUntilCompleted()
            let t2 = CACurrentMediaTime()
            if let e = cmd.error { throw e }
            if index>=20 {
                cpu.append(1000*(t1-t0))
                total.append(1000*(t2-t0))
                gpu.append(1000*(cmd.gpuEndTime-cmd.gpuStartTime))
                verts = max(verts,mesh.vertices.count)
            }
        }
    }
    func stats(_ v: [Double]) -> String {
        let a = v.sorted()
        return String(format:"median %.3f / p95 %.3f ms",a[89],a[170])
    }
    print("1920×1200 · \(voices) authored voices + 3 guests · \(verts) peak dynamic vertices · 20 warmups, 180 samples")
    print("CPU through commit",stats(cpu))
    print("Metal GPU",stats(gpu))
    print("serial wall incl. GPU wait",stats(total))
}
@main struct StudioCheck {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        try logic()
        let url = URL(fileURLWithPath:"Vesper.app/Contents/Resources/Vesper.metal")
        let renderer = try Renderer(device:MTLCreateSystemDefaultDevice()!,shaderURL:url)
        print(renderer.device.name,ProcessInfo.processInfo.operatingSystemVersionString)
        try render(renderer)
        try benchmark(renderer,voices:0)
        try benchmark(renderer,voices:7)
    }
}
