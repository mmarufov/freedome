import AppKit
import MetalKit

enum Action: Int, CaseIterable {
    case pearl, jade, blush, blue, honey, undo, eclipse, sound, still, film, guide, clean, plots, redo, clear, save, load, folder, theater
    var label: String {
        switch self {
        case .pearl: return "Silk  ·  1"
        case .jade: return "Bamboo  ·  2"
        case .blush: return "Crystal  ·  3"
        case .blue: return "Felt  ·  4"
        case .honey: return "Glass  ·  5"
        case .undo: return "Undo  ·  ⌘Z"
        case .redo: return "Redo"
        case .clear: return "Clear Sky"
        case .eclipse: return "Eclipse  ·  Space"
        case .sound: return "Sound  ·  M"
        case .still: return "Save a print  ·  ⌘P"
        case .film: return "Make a film  ·  ⌘E"
        case .guide: return "Field guide  ·  ?"
        case .clean: return "Hide controls  ·  H"
        case .plots: return "Show paths  ·  P"
        case .save: return "Save Score…"
        case .load: return "Open Score…"
        case .folder: return "Show Keepsakes"
        case .theater: return "Full Screen  ·  F"
        }
    }
}

private let cream = NSColor(srgbRed:1,green:0.95,blue:0.82,alpha:1)
private let bronze = NSColor(srgbRed:1,green:0.77,blue:0.46,alpha:1)
private let glass = NSColor(srgbRed:0.035,green:0.051,blue:0.123,alpha:0.87)
private let gems: [NSColor] = [
    .init(srgbRed:1,green:0.36,blue:0.21,alpha:1), .init(srgbRed:0.1,green:0.88,blue:0.79,alpha:1),
    .init(srgbRed:1,green:0.42,blue:0.71,alpha:1), .init(srgbRed:0.34,green:0.49,blue:0.96,alpha:1),
    .init(srgbRed:1,green:0.68,blue:0.13,alpha:1)
]

private func oval(_ p: CGPoint,_ r: CGFloat) -> NSBezierPath {
    NSBezierPath(ovalIn:CGRect(x:p.x-r,y:p.y-r,width:r*2,height:r*2))
}

final class Interface: NSView {
    let world: World
    var action: (Action) -> Void = { _ in }
    var hiddenInk = false
    var guide = false
    var blocked = false
    var exportProgress: Double?
    var tip = ""
    var tipEnd = 0.0
    var hovered: Action?
    private var pressed: Action?
    private var inGesture = false
    private var area: NSTrackingArea?
    private var firstStroke: Double?
    private var interaction = 0.0
    private var cursorPoint = CGPoint.zero
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    init(world: World) {
        self.world = world
        super.init(frame:.zero)
        wantsLayer = true
        setAccessibilityLabel("Vesper. Draw to play, click for a lantern, press question mark for the field guide.")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.mouseMoved,.mouseEnteredAndExited,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(a)
        area = a
    }
    func touchControls() {
        interaction = world.clock
        needsDisplay = true
    }
    override func flagsChanged(with e: NSEvent) {
        world.inspecting = e.modifierFlags.contains(.option) && !guide
        needsDisplay = true
    }
    func tell(_ message: String,_ length: Double = 2.6) {
        tip = message
        tipEnd = world.clock+length
        needsDisplay = true
    }
    var tray: CGRect {
        CGRect(x:round(bounds.midX)-203,y:bounds.maxY-82,width:406,height:56)
    }
    func button(_ a: Action) -> CGRect {
        switch a {
        case .pearl,.jade,.blush,.blue,.honey:
            return CGRect(x:tray.minX+8+CGFloat(a.rawValue)*40,y:tray.minY+8,width:40,height:40)
        case .undo: return CGRect(x:tray.minX+218,y:tray.minY+8,width:39,height:40)
        case .eclipse: return CGRect(x:tray.minX+266,y:tray.minY+8,width:131,height:40)
        case .sound,.still,.film,.guide:
            let i = a.rawValue-Action.sound.rawValue
            return CGRect(x:bounds.maxX-186+40*CGFloat(i),y:28,width:36,height:36)
        default: return .zero
        }
    }
    func hit(_ p: CGPoint) -> Action? {
        if hiddenInk || guide { return nil }
        return Action.allCases.first { button($0).contains(p) }
    }

    private func localPoint(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow,from:nil) }
    private func artPoint(_ p: CGPoint) -> V {
        V(clamp01(Float(p.x/bounds.width))*world.width,clamp01(Float(p.y/bounds.height))*1000)
    }
    private func motion(_ e: NSEvent) {
        interaction = world.clock
        cursorPoint = localPoint(e)
        hovered = hit(cursorPoint)
        world.pointer = artPoint(cursorPoint)
        needsDisplay = true
        if hovered == nil { NSCursor.arrow.set() } else { NSCursor.pointingHand.set() }
    }
    override func mouseMoved(with e: NSEvent) { motion(e) }
    override func mouseEntered(with e: NSEvent) { motion(e) }
    override func mouseExited(with e: NSEvent) {
        world.pointer = nil
        hovered = nil
        NSCursor.arrow.set()
        needsDisplay = true
    }
    override func mouseDown(with e: NSEvent) {
        if blocked { return }
        if guide { action(.guide); return }
        motion(e)
        pressed = hovered
        if pressed == nil && (hiddenInk || !tray.contains(cursorPoint)) {
            if e.modifierFlags.contains(.option) && !world.players.isEmpty {
                world.inspecting = true
                inGesture = world.startTug(artPoint(cursorPoint))
                if !inGesture { tell("Pull a glowing path to reshape the music") }
            } else {
                inGesture = true
                world.begin(artPoint(cursorPoint))
            }
        }
    }
    override func mouseDragged(with e: NSEvent) {
        motion(e)
        if world.tug != nil { world.pull(artPoint(cursorPoint)) }
        else if inGesture { world.drag(artPoint(cursorPoint)) }
    }
    override func mouseUp(with e: NSEvent) {
        motion(e)
        defer { pressed = nil; inGesture = false }
        if world.tug != nil {
            world.pull(artPoint(cursorPoint))
            world.finishTug(commit:true)
        } else if inGesture {
            let full = world.players.count == Score.limit
            world.end(artPoint(cursorPoint))
            if world.pathLength >= 30 {
                if firstStroke == nil { firstStroke = world.clock }
                if full { tell("The oldest path gave way   ·   ⌘Z to undo") }
            }
        } else if let pressed, pressed == hovered { action(pressed) }
    }
    override func rightMouseDown(with e: NSEvent) {
        guard !guide && !blocked else { return }
        motion(e)
        world.gathering = true
    }
    override func rightMouseDragged(with e: NSEvent) {
        let start = artPoint(cursorPoint)
        motion(e)
        if world.gathering { world.strum(from:start,to:artPoint(cursorPoint)) }
    }
    override func rightMouseUp(with e: NSEvent) { world.gathering = false }
    func cancelInput() {
        inGesture = false
        pressed = nil
        world.gathering = false
        world.finishTug(commit:false)
        world.inspecting = false
        world.path.removeAll()
    }
    override func keyDown(with e: NSEvent) {
        guard !e.isARepeat, let k = e.charactersIgnoringModifiers?.lowercased() else { return }
        if k == "\u{1b}" {
            if inGesture { cancelInput() }
            else if guide { action(.guide) }
            else if exportProgress != nil { action(.film) }
            else if hiddenInk { action(.clean) }
            else if window?.styleMask.contains(.fullScreen) == true { action(.theater) }
            return
        }
        if guide { action(.guide); return }
        if blocked { return }
        if let i = Int(k), (1...5).contains(i) { action(Action(rawValue:i-1)!); return }
        switch k {
        case " ": action(.eclipse)
        case "m": action(.sound)
        case "p": action(.plots)
        case "h": action(.clean)
        case "f": action(.theater)
        case "?", "/": action(.guide)
        case "\u{7f}", "\u{8}": action(.undo)
        default: super.keyDown(with:e)
        }
    }

    private func capsule(_ rect: CGRect, _ fill: NSColor, _ border: NSColor, _ radius: CGFloat? = nil) {
        let r = radius ?? rect.height/2
        let b = NSBezierPath(roundedRect:rect,xRadius:r,yRadius:r)
        fill.setFill()
        b.fill()
        border.setStroke()
        b.lineWidth = 0.8
        b.stroke()
    }
    private func text(_ title: String,_ x: CGFloat,_ y: CGFloat,_ font: NSFont,_ color: NSColor,
                      centered: Bool = true, tracking: CGFloat = 0) {
        let attr: [NSAttributedString.Key:Any] = [.font:font,.foregroundColor:color,.kern:tracking]
        let str = title as NSString
        let size = str.size(withAttributes:attr)
        let p = CGPoint(x:round(x-(centered ? size.width/2:0)),y:round(y-size.height/2))
        str.draw(at:p,withAttributes:attr)
    }
    private func serif(_ size: CGFloat, italic: Bool = false) -> NSFont {
        NSFont(name:italic ? "Georgia-Italic":"Georgia",size:size) ?? .systemFont(ofSize:size,weight:.regular)
    }
    private func symbol(_ name: String,_ p: CGPoint,_ size: CGFloat,_ color: NSColor) {
        guard let icon = NSImage(systemSymbolName:name,accessibilityDescription:nil)?
            .withSymbolConfiguration(.init(pointSize:size,weight:.regular))?
            .withSymbolConfiguration(.init(paletteColors:[color])) else { return }
        let s = icon.size
        icon.draw(in:CGRect(x:round(p.x-s.width/2),y:round(p.y-s.height/2),width:s.width,height:s.height),
                  from:.zero,operation:.sourceOver,fraction:color.alphaComponent,respectFlipped:true,hints:nil)
    }
    private func jewel(_ i: Int,_ p: CGPoint, selected: Bool) {
        if selected {
            bronze.setStroke()
            let circle = oval(p,16)
            circle.lineWidth = 1.15
            circle.stroke()
        }
        let r: CGFloat = selected ? 11:9
        let circle = oval(p,r)
        NSGradient(colors:[cream,gems[i],gems[i].blended(withFraction:0.55,of:glass)!])?.draw(in:circle,angle:55)
        NSGraphicsContext.saveGraphicsState()
        circle.addClip()
        cream.withAlphaComponent(0.84).setFill()
        oval(CGPoint(x:p.x-r*0.52,y:p.y-r*0.51),r*0.43).fill()
        cream.withAlphaComponent(0.85).setStroke()
        let swoop = NSBezierPath()
        swoop.move(to:CGPoint(x:p.x-r,y:p.y+r*0.55))
        swoop.curve(to:CGPoint(x:p.x+r,y:p.y-r*0.60),
                    controlPoint1:CGPoint(x:p.x-r*0.2,y:p.y-r*0.60),
                    controlPoint2:CGPoint(x:p.x+r*0.36,y:p.y+r*0.65))
        swoop.lineWidth = 0.95
        swoop.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
    private func fieldGuide() {
        NSColor.black.withAlphaComponent(0.39).setFill()
        bounds.fill()
        let b = CGRect(x:bounds.midX-247,y:bounds.midY-240,width:494,height:480)
        capsule(b,glass.withAlphaComponent(0.975),bronze.withAlphaComponent(0.46),26)
        let x = b.midX, y = b.minY
        text("The field guide",x,y+47,serif(29,italic:true),cream)
        text("Each path becomes a voice. Draw higher for higher notes.",x,y+84,.systemFont(ofSize:14),cream)
        let lines = [
            ("Drag", "Teach a koi your path. Seven can sing at once."),
            ("Click","Float a lantern to call the koi"),
            ("Right-drag","Gather the koi and pluck paths as you cross"),
            ("1 – 5  ·  P","Select a voice  ·  Reveal every path"),
            ("Option-drag","Pull a path to bend its melody"),
            ("Space","Begin an eclipse or bring back the sun"),
            ("⌘Z  ·  ⇧⌘Z  ·  ⌘K","Undo  ·  Redo  ·  Clear the sky"),
            ("⌘S  ·  ⌘O","Save a score  ·  Open a score"),
            ("⌘P  ·  ⌘E","Keep a print  ·  Make a film with sound"),
            ("M  ·  H  ·  F","Sound  ·  Hide controls  ·  Full screen")
        ]
        for (i,line) in lines.enumerated() {
            let row = y+128+CGFloat(i)*31
            text(line.0,b.minX+30,row,.systemFont(ofSize:13,weight:.medium),bronze,centered:false)
            text(line.1,b.minX+161,row,.systemFont(ofSize:13),cream,centered:false)
        }
        text("Click anywhere to return",x,y+445,serif(14,italic:true),cream.withAlphaComponent(0.7))
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using:.copy)
        if guide { fieldGuide(); return }
        let now = world.clock
        let muted = world.score.muted
        let idle = now-interaction
        let visible = !hiddenInk && (hovered != nil || idle<5 || (world.players.isEmpty && !world.inFlight && world.inputCount == 0))
        if visible && !inGesture && !world.gathering && !world.inspecting {
            let ctx = NSGraphicsContext.current!.cgContext
            ctx.saveGState()
            ctx.setShadow(offset:CGSize(width:0,height:-1),blur:6,color:NSColor.black.withAlphaComponent(0.7).cgColor)
            text("VESPER",32,49,serif(17),cream,centered:false,tracking:5.4)
            let icons = [muted ? "speaker.slash":"speaker.wave.2","camera","film","questionmark.circle"]
            for (i,a) in [Action.sound,.still,.film,.guide].enumerated() {
                let rect = button(a)
                if hovered == a { capsule(rect,glass.withAlphaComponent(0.52),cream.withAlphaComponent(0.46)) }
                symbol(icons[i],CGPoint(x:rect.midX,y:rect.midY),16,cream)
            }
            ctx.restoreGState()
            capsule(tray,glass,cream.withAlphaComponent(0.34))
            for i in 0..<5 {
                let a = Action(rawValue:i)!
                let r = button(a)
                if hovered == a { capsule(r,cream.withAlphaComponent(0.11),.clear) }
                jewel(i,CGPoint(x:r.midX,y:r.midY),selected:world.score.kind==i)
            }
            cream.withAlphaComponent(0.22).setFill()
            CGRect(x:tray.minX+213,y:tray.minY+16,width:1,height:24).fill()
            let u = button(.undo)
            symbol("arrow.uturn.backward",CGPoint(x:u.midX,y:u.midY),15,world.undoStack.isEmpty ? cream.withAlphaComponent(0.45):cream)
            let e = button(.eclipse)
            capsule(e,bronze.withAlphaComponent(hovered == .eclipse ? 0.26:0.12),bronze.withAlphaComponent(0.44))
            let p = CGPoint(x:e.minX+24,y:e.midY)
            bronze.setFill()
            oval(p,9).fill()
            glass.withAlphaComponent(1).setFill()
            oval(CGPoint(x:p.x+3.5,y:p.y-2),7.5).fill()
            text(world.inFlight ? "Daybreak":"Eclipse",e.midX+11,e.midY,serif(16),cream)
            let y = tray.minY-29
            if let a = hovered {
                let b = button(a)
                let cx = min(bounds.width-97,max(97,b.midX))
                let cy = b.midY<100 ? b.maxY+24 : y
                var label = a.label
                if a == .film && exportProgress != nil { label = "Cancel film  ·  Esc" }
                if a == .eclipse && world.inFlight { label = "Daybreak  ·  Space" }
                capsule(CGRect(x:cx-89,y:cy-15,width:178,height:30),glass,.clear)
                text(label,cx,cy,.systemFont(ofSize:13,weight:.medium),cream)
            } else if tipEnd < now && !world.inFlight {
                ctx.saveGState()
                ctx.setShadow(offset:CGSize(width:0,height:-1),blur:5,color:NSColor.black.cgColor)
                if world.players.isEmpty {
                    text("Draw a path through the sky",tray.midX,y,serif(21,italic:true),cream)
                } else if let firstStroke, now-firstStroke < 5 {
                    text("Each line sings. Draw higher to play higher.",tray.midX,y,serif(17,italic:true),cream)
                } else if world.players.count == 3 && idle<3.5 {
                    text("Right-drag across your paths to pluck them.",tray.midX,y,serif(17,italic:true),cream)
                } else if world.players.count == 2 && idle<3.5 {
                    text("Hold Option and pull a path to bend its melody.",tray.midX,y,serif(17,italic:true),cream)
                }
                ctx.restoreGState()
            }
        }
        if tipEnd >= now || exportProgress != nil {
            let s = tipEnd >= now ? tip : "Making your film    \(Int((exportProgress ?? 0)*100))%     ·     Esc to cancel"
            let w = min(bounds.width-50,CGFloat(s.count)*7.4+56)
            capsule(CGRect(x:bounds.midX-w/2,y:29,width:w,height:36),glass,cream.withAlphaComponent(0.24))
            text(s,bounds.midX,47,.systemFont(ofSize:13,weight:.medium),cream)
        }
    }
}
