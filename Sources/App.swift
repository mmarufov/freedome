import AppKit
import MetalKit
import UniformTypeIdentifiers
import Synchronization

final class Studio: NSObject, NSApplicationDelegate, NSWindowDelegate, MTKViewDelegate {
    let world = World()
    var sound: Sound?
    var window: NSWindow!
    var display: MTKView!
    var ui: Interface!
    var renderer: Renderer!
    var lastTime: CFTimeInterval?
    var frameNumber = 0
    var lastUIUpdate = 0.0
    var active = false
    var exportTask: ExportTask?
    var badSave = false
    var stopping = false
    var pendingPrints = 0
    var log: [String] = []
    let silent = CommandLine.arguments.contains("--window-check")
    let base = Bundle.main.bundleURL.deletingLastPathComponent()
    var keepsakes: URL { base.appendingPathComponent("Keepsakes",isDirectory:true) }
    var session: URL { keepsakes.appendingPathComponent(".last.vesper") }
    var shaders: URL { Bundle.main.resourceURL!.appendingPathComponent("Vesper.metal") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            guard let device = MTLCreateSystemDefaultDevice() else { throw StudioError("Vesper needs a Metal-capable Mac.") }
            renderer = try Renderer(device:device,shaderURL:shaders)
            let area = NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:1440,height:900)
            let w = min(area.width*0.94,area.height*1.51,1600).rounded()
            let rect = NSRect(x:0,y:0,width:w,height:round(w/1.6))
            window = NSWindow(contentRect:rect,styleMask:[.titled,.resizable,.miniaturizable,.closable,.fullSizeContentView],backing:.buffered,defer:false)
            window.title = "Vesper"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = false
            window.contentMinSize = CGSize(width:800,height:520)
            window.appearance = NSAppearance(named:.darkAqua)
            window.collectionBehavior = [.fullScreenPrimary]
            window.acceptsMouseMovedEvents = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            let root = NSView(frame:rect)
            root.wantsLayer = true
            window.contentView = root
            display = MTKView(frame:rect,device:device)
            display.autoresizingMask = [.width,.height]
            display.autoResizeDrawable = false
            display.colorPixelFormat = .bgra8Unorm
            display.colorspace = CGColorSpace(name:CGColorSpace.sRGB)
            display.preferredFramesPerSecond = 60
            display.isPaused = true
            root.addSubview(display)
            ui = Interface(world:world)
            ui.frame = rect
            ui.autoresizingMask = [.width,.height]
            root.addSubview(ui)
            ui.action = { [weak self] a in self?.run(a) }
            if !silent {
                if FileManager.default.fileExists(atPath:session.path) {
                    do { world.restore(try Score.read(session)) }
                    catch { badSave = true; ui.tell("Couldn't read the last score. It has been kept.",6) }
                }
                world.didChange = { [weak self] in self?.store() }
                sound = Sound()
                sound?.mix(night:0,intensity:0,muted:world.score.muted)
                world.onNote = { [weak self] d,k,p,s in self?.sound?.note(degree:d,kind:k,pan:p,strength:s) }
            }
            configureMenus()
            resize()
            display.delegate = self
            window.makeFirstResponder(ui)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps:true)
            active = true
            display.isPaused = false
            if silent {
                DispatchQueue.main.asyncAfter(deadline:.now()+0.65) { [weak self] in self?.windowCheck() }
            } else {
                do { try sound?.start() } catch { ui.tell("Audio unavailable. Vesper will retry.",5) }
            }
        } catch { fatal(error) }
    }

    func store() {
        guard !silent else { return }
        do {
            try FileManager.default.createDirectory(at:keepsakes,withIntermediateDirectories:true)
            if badSave {
                try FileManager.default.moveItem(at:session,to:unique("unreadable"))
                badSave = false
            }
            try world.score.write(session)
        } catch { ui.tell("Couldn't autosave. Use ⌘S to keep this score.",6) }
    }
    func unique(_ suffix: String) -> URL {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return keepsakes.appendingPathComponent("Vesper-" + f.string(from:Date()) + "." + suffix)
    }

    func applicationDidBecomeActive(_ notification: Notification) { active = true; lastTime = nil }
    func applicationDidResignActive(_ notification: Notification) {
        active = false
        ui?.cancelInput()
        sound?.mix(night:0,intensity:0,muted:true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if exportTask != nil || pendingPrints > 0 {
            stopping = true
            exportTask?.cancelled.store(true,ordering:.relaxed)
            return .terminateLater
        }
        return .terminateNow
    }
    func finishIfReady() {
        if stopping && pendingPrints == 0 && exportTask == nil {
            NSApp.reply(toApplicationShouldTerminate:true)
        }
    }
    func applicationWillTerminate(_ notification: Notification) { display?.isPaused = true; sound?.stop() }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window, let display else { return }
        display.isPaused = !window.occlusionState.contains(.visible)
        if display.isPaused { sound?.mix(night:0,intensity:0,muted:true) }
        lastTime = nil
    }
    func windowDidResize(_ notification: Notification) { resize() }
    func windowDidChangeBackingProperties(_ notification: Notification) { resize() }
    func resize() {
        guard let display, display.bounds.height>0 else { return }
        let size = display.convertToBacking(display.bounds).size
        let factor = min(1,sqrt(2_350_000/(size.width*size.height)))
        display.drawableSize = CGSize(width:round(size.width*factor),height:round(size.height*factor))
        world.resize(Float(display.bounds.width/display.bounds.height)*1000)
        ui?.needsDisplay = true
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable else { return }
        let now = CACurrentMediaTime()
        let dt = max(0,min(0.065,now-(lastTime ?? now)))
        lastTime = now
        world.advance(dt)
        sound?.mix(night:world.frame.night,intensity:world.frame.energy,muted:world.score.muted || !active)
        do {
            let command = try renderer.draw(world.frame,mesh:world.paint(),to:drawable.texture,present:drawable)
            if silent && frameNumber == 0 {
                command.waitUntilCompleted()
                if let error = command.error { throw error }
                log.append("first drawable completed, \(drawable.texture.width) × \(drawable.texture.height)")
            }
            frameNumber += 1
        } catch {
            view.isPaused = true
            DispatchQueue.main.async { [weak self] in self?.fatal(error) }
        }
        if now-lastUIUpdate > 0.1 {
            ui.needsDisplay = true
            lastUIUpdate = now
        }
    }
    private func fatal(_ error: Error) {
        if silent { print("FAIL",error); exit(1) }
        let a = NSAlert(error:error)
        a.runModal()
        NSApp.terminate(nil)
    }
    func configureMenus() {
        let bar = NSMenu()
        func menu(_ name: String) -> NSMenu {
            let m = NSMenu(title:name)
            bar.addItem(withTitle:name,action:nil,keyEquivalent:"").submenu = m
            return m
        }
        func item(_ m:NSMenu,_ title:String,_ a:Action,_ key:String = "",_ flags:NSEvent.ModifierFlags = .command) {
            let it = m.addItem(withTitle:title,action:#selector(selected(_:)),keyEquivalent:key)
            it.target = self
            it.tag = a.rawValue
            it.keyEquivalentModifierMask = flags
        }
        let app = menu("Vesper")
        item(app,"Field Guide",.guide,"/")
        app.addItem(.separator())
        app.addItem(withTitle:"Hide Vesper",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"Quit Vesper",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let file = menu("File")
        item(file,"Open Score…",.load,"o")
        item(file,"Save Score…",.save,"s")
        file.addItem(.separator())
        item(file,"Save a Print",.still,"p")
        item(file,"Make or Cancel Film",.film,"e")
        item(file,"Show Keepsakes",.folder,"k",[.command,.shift])
        file.addItem(.separator())
        file.addItem(withTitle:"Close",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let edit = menu("Edit")
        item(edit,"Undo",.undo,"z")
        item(edit,"Redo",.redo,"z",[.command,.shift])
        item(edit,"Clear Sky",.clear,"k")
        let studies = menu("Studies")
        for study in Study.allCases {
            let it = studies.addItem(withTitle:study.title,action:#selector(playStudy(_:)),keyEquivalent:"")
            it.tag = study.rawValue
            it.target = self
        }
        let view = menu("View")
        item(view,"Eclipse or Daybreak",.eclipse," ",[])
        item(view,"Toggle Sound",.sound,"m",[])
        item(view,"Toggle Paths",.plots,"p",[])
        item(view,"Toggle Controls",.clean,"h",[])
        item(view,"Toggle Full Screen",.theater,"f",[])
        NSApp.mainMenu = bar
    }
    @objc func playStudy(_ sender: NSMenuItem) {
        guard let study = Study(rawValue:sender.tag) else { return }
        ui.cancelInput()
        ui.guide = false
        ui.touchControls()
        world.study(study)
        ui.tell(study.title+"   ·   Right-drag to play   ·   ⌘Z to return",4)
    }
    @objc func selected(_ sender: NSMenuItem) {
        if let a = Action(rawValue:sender.tag) { run(a) }
    }
    func run(_ a: Action) {
        if ui.guide && a != .guide { ui.guide = false }
        if world.tug != nil { ui.cancelInput() }
        ui.touchControls()
        do {
            switch a {
            case .pearl,.jade,.blush,.blue,.honey:
                world.choose(a.rawValue)
                world.onNote?(7,a.rawValue,0,0.74)
            case .undo: world.undo()
            case .redo: world.redo()
            case .clear: world.clear()
            case .sound: world.switchSound(); ui.tell(world.score.muted ? "Sound off":"Sound on",1.5)
            case .plots: world.showPaths.toggle(); ui.tell(world.showPaths ? "All paths visible":"Following the music",1.5)
            case .clean: ui.hiddenInk.toggle(); if ui.hiddenInk { ui.tell("H to restore controls",1.5) }
            case .theater: window.toggleFullScreen(nil)
            case .eclipse: world.eclipse()
            case .guide: ui.cancelInput(); ui.guide.toggle()
            case .save,.load: try scorePanel(open:a == .load)
            case .still,.film,.folder:
                try FileManager.default.createDirectory(at:keepsakes,withIntermediateDirectories:true)
                switch a {
                case .still: try printScene()
                case .film: film()
                case .folder: NSWorkspace.shared.open(keepsakes)
                default: break
                }
            }
        } catch {
            let alert = NSAlert(error:error)
            alert.beginSheetModal(for:window)
        }
    }

    func scorePanel(open: Bool) throws {
        let panel: NSSavePanel = open ? NSOpenPanel() : NSSavePanel()
        if (try? FileManager.default.createDirectory(at:keepsakes,withIntermediateDirectories:true)) != nil {
            panel.directoryURL = keepsakes
        }
        panel.allowedContentTypes = [UTType(filenameExtension:"vesper") ?? .data]
        panel.nameFieldStringValue = unique("vesper").lastPathComponent
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if open {
            let score = try Score.read(url)
            let backup = !world.score.parts.isEmpty && world.score.parts != score.parts
            if backup { try world.score.write(unique("vesper")) }
            world.restore(score)
            store()
            ui.tell(backup ? "Previous score kept in Keepsakes":"Score opened")
        } else {
            try world.score.write(url)
            ui.tell("Score saved")
        }
    }

    func printScene() throws {
        guard pendingPrints < 2 else { ui.tell("Finishing your prints…"); return }
        let file = unique("png")
        let h = min(2160,Int(4096*1000/world.width))
        let texture = try renderer.target(Int(Float(h)*world.width/1000),h)
        let command = try renderer.draw(world.frame,mesh:world.paint(),to:texture)
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        pendingPrints += 1
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result = Result { try Renderer.write(texture,to:file) }
            DispatchQueue.main.async {
                self?.pendingPrints -= 1
                self?.finishIfReady()
                switch result {
                case .success: self?.ui.tell("Print saved   ·   File › Show Keepsakes")
                case .failure: self?.ui.tell("Couldn't save this print")
                }
            }
        }
    }

    final class ExportTask: Sendable { let cancelled = Atomic(false) }
    func film() {
        if let exportTask {
            exportTask.cancelled.store(true,ordering:.relaxed)
            return
        }
        let job = ExportTask()
        exportTask = job
        let score = world.score, url = unique("mp4"), shader = shaders
        ui.exportProgress = 0
        DispatchQueue.global(qos:.utility).async { [weak self] in
            var message = "Film saved   ·   File › Show Keepsakes"
            do {
                guard let d = MTLCreateSystemDefaultDevice() else { throw StudioError("Missing GPU.") }
                let r = try Renderer(device:d,shaderURL:shader)
                try Movie.write(score:score,renderer:r,to:url) { progress in
                    DispatchQueue.main.async { self?.ui.exportProgress = progress }
                    return !job.cancelled.load(ordering:.relaxed)
                }
            } catch is CancellationError { message = "Film cancelled" }
            catch { message = "Film failed. " + String(error.localizedDescription.prefix(62)) }
            let result = message
            DispatchQueue.main.async {
                guard let self else { return }
                self.ui.exportProgress = nil
                self.exportTask = nil
                self.ui.tell(result,4)
                self.finishIfReady()
            }
        }
    }

    // Silent integration check. Events go only to this window and never touch a real score.
    func windowCheck() {
        guard frameNumber > 0, renderEventCheck() else { print("FAIL",log); exit(1) }
        print("PASS",log.joined(separator:" / "),"/",frameNumber,"frames")
        NSApp.terminate(nil)
    }
    func renderEventCheck() -> Bool {
        func event(_ type: NSEvent.EventType,_ p: CGPoint) {
            let local = ui.convert(p,to:nil)
            let ev = NSEvent.mouseEvent(with:type,location:local,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
            window.sendEvent(ev)
        }
        let p = CGPoint(x:ui.bounds.midX,y:ui.bounds.midY)
        event(.leftMouseDown,p)
        event(.leftMouseDragged,CGPoint(x:p.x+70,y:p.y+100))
        event(.leftMouseUp,CGPoint(x:p.x+240,y:p.y+10))
        guard world.players.count == 1 else { return false }
        log.append("window drag authored a path")
        run(.undo)
        guard world.players.isEmpty else { return false }
        run(.redo)
        guard world.players.count == 1 else { return false }
        let b = ui.button(.eclipse)
        event(.leftMouseDown,CGPoint(x:b.midX,y:b.midY))
        event(.leftMouseUp,CGPoint(x:b.midX,y:b.midY))
        guard world.inFlight else { return false }
        log.append("undo, redo and toolbar action verified")
        return true
    }
}
