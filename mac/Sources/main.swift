import AppKit
import ServiceManagement

final class CatView: NSView {
    private let metal = CAMetalLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        metal.device = CatRenderer.shared.device
        metal.pixelFormat = .bgra8Unorm
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = false
        metal.presentsWithTransaction = true
        layer = metal
        wantsLayer = true
    }
    required init?(coder: NSCoder) { nil }

    func show(_ cat: CatBrain, coat: Coat, ground: CGPoint) {
        guard let window, window.isVisible, bounds.width > 0 else { return }
        // Past this much detail the fur hides the difference, but the GPU still pays for it.
        let zoom = min(window.backingScaleFactor, 2.4 / cat.scale)
        let size = CGSize(width: (bounds.width * zoom).rounded(), height: (bounds.height * zoom).rounded())
        if metal.drawableSize != size || metal.contentsScale != zoom {
            metal.contentsScale = zoom
            metal.drawableSize = size
        }
        CatRenderer.shared.draw(Rig(cat.figure, cat.particles, coat: coat, zoom: zoom * cat.scale,
                                    ground: CGPoint(x: ground.x * zoom, y: ground.y * zoom), size: size), in: metal)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let defaults = UserDefaults.standard
    private let sizes: [(String, Double)] = [("Small", 0.55), ("Medium", 0.8), ("Large", 1.15), ("Huge", 1.7)]
    private let volumes: [(String, Double)] = [("Off", 0), ("Quiet", 0.2), ("Normal", 0.5), ("Loud", 1)]
    private let speeds: [(String, Double)] = [("Lazy", 0.6), ("Normal", 1), ("Energetic", 1.5)]

    private var window: NSPanel!
    private var view: CatView!
    private var cat: CatBrain!
    private var coat = Coat.all[0]
    private var statusItem: NSStatusItem!
    private let soundBox = SoundBox()
    private var link: CADisplayLink?
    private var rate = 0.0
    private var lastTick = 0.0

    func applicationDidFinishLaunching(_ note: Notification) {
        defaults.register(defaults: ["coat": "orange", "size": 0.8, "speed": 1.0, "volume": 0.5])
        let mouse = NSEvent.mouseLocation
        cat = CatBrain(at: CGPoint(x: mouse.x - 160, y: max(mouse.y - 60, 10)), mouse: mouse)

        view = CatView()
        window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.contentView = view

        applySettings()
        window.orderFrontRegardless()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "cat.fill", accessibilityDescription: "Purrsuit")
            ?? NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: "Purrsuit")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        lastTick = CACurrentMediaTime()
        schedule(60)
    }

    /// For `--pace`: drives the cat with a made-up cursor and reports real frame timing.
    var paceTest = false
    private var paceStart = 0.0, paceLast = 0.0
    private var pace: [String: [(gap: Double, work: Double)]] = [:]

    private func paceCursor(_ t: Double, _ screen: CGRect) -> CGPoint {
        let c = CGPoint(x: screen.midX, y: screen.midY)
        return t < 6 ? CGPoint(x: c.x + cos(t * 1.6) * 420, y: c.y + sin(t * 1.6) * 230) : CGPoint(x: c.x, y: c.y)
    }

    private func recordPace(_ started: Double) {
        let now = CACurrentMediaTime()
        if paceLast > 0 { pace[cat.state == .follow ? "running" : cat.state.rawValue, default: []].append((started - paceLast, now - started)) }
        paceLast = started
        guard now - paceStart > 16 else { return }
        for (state, all) in pace.sorted(by: { $0.key < $1.key }) where all.count > 5 {
            let gaps = all.map(\.gap).sorted(), work = all.map(\.work).sorted()
            print(String(format: "%@: %.0f fps, typical gap %.1f ms, worst 5%% %.1f ms, work per frame %.1f ms (worst 5%% %.1f)", state,
                         Double(gaps.count) / gaps.reduce(0, +), gaps[gaps.count / 2] * 1000, gaps[gaps.count * 95 / 100] * 1000,
                         work[work.count / 2] * 1000, work[work.count * 95 / 100] * 1000))
        }
        exit(0)
    }

    // MARK: Loop

    /// Frames follow the screen's own refresh, so none is shown for longer than its neighbours.
    /// Rates should divide 60 evenly; 0 pauses.
    private func schedule(_ fps: Double) {
        guard fps != rate else { return }
        rate = fps
        if link == nil {
            link = view.displayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        }
        link?.isPaused = fps == 0
        if fps > 0 { link?.preferredFrameRateRange = CAFrameRateRange(minimum: Float(fps), maximum: Float(fps), preferred: Float(fps)) }
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        let dt = min(now - lastTick, 0.1)
        lastTick = now
        if paceTest, paceStart == 0 { paceStart = now }
        let mouse = paceTest ? paceCursor(now - paceStart, NSScreen.main?.frame ?? .zero) : NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        cat.update(dt: dt, mouse: mouse, screen: screen?.frame ?? .zero)
        place()
        for s in cat.sounds { soundBox.play(s) }
        cat.sounds.removeAll()
        soundBox.purr(cat.isPurring)
        if paceTest { recordPace(now) }
        schedule(ProcessInfo.processInfo.isLowPowerModeEnabled ? min(30, cat.frameRate) : cat.frameRate)
    }

    private func place() {
        // The window sits on whole points; the remainder goes into the drawing.
        let o = CatRenderer.origin
        let x = cat.pos.x - o.x * cat.scale, y = cat.pos.y - o.y * cat.scale
        let corner = CGPoint(x: floor(x), y: floor(y))
        if window.frame.origin != corner { window.setFrameOrigin(corner) }
        view.show(cat, coat: coat, ground: CGPoint(x: o.x * cat.scale + x - corner.x, y: o.y * cat.scale + y - corner.y))
    }

    private func applySettings() {
        cat.scale = defaults.double(forKey: "size")
        cat.speed = defaults.double(forKey: "speed")
        soundBox.volume = defaults.double(forKey: "volume")
        coat = Coat.named(defaults.string(forKey: "coat"))
        window.setContentSize(CGSize(width: CatRenderer.canvas.width * cat.scale + 1,
                                     height: CatRenderer.canvas.height * cat.scale + 1))
        place()
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(submenu("Coat", Coat.all.map { ($0.name, $0.id as Any, $0.id == coat.id, swatches[$0.id]) }, #selector(pickCoat)))
        menu.addItem(submenu("Size", sizes.map { ($0.0, $0.1 as Any, $0.1 == cat.scale, nil) }, #selector(pickSize)))
        menu.addItem(submenu("Speed", speeds.map { ($0.0, $0.1 as Any, $0.1 == cat.speed, nil) }, #selector(pickSpeed)))
        menu.addItem(submenu("Sound", volumes.map { ($0.0, $0.1 as Any, $0.1 == soundBox.volume, nil) }, #selector(pickVolume)))
        menu.addItem(.separator())
        menu.addItem(item("Stay", #selector(toggleStay), on: cat.staying))
        menu.addItem(item("Hide Cat", #selector(toggleHidden), on: !window.isVisible))
        menu.addItem(item("Open at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Purrsuit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector, on: Bool, value: Any? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        i.state = on ? .on : .off
        i.representedObject = value
        return i
    }

    private func submenu(_ title: String, _ entries: [(String, Any, Bool, NSImage?)], _ action: Selector) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (name, value, on, image) in entries {
            let i = item(name, action, on: on, value: value)
            i.image = image
            sub.addItem(i)
        }
        parent.submenu = sub
        return parent
    }

    /// The cat itself, sitting, in each coat.
    private lazy var swatches: [String: NSImage] = Dictionary(uniqueKeysWithValues: Coat.all.compactMap { coat in
        CatRenderer.shared.image(Figure(), coat: coat, zoom: 0.9, size: CGSize(width: 72, height: 80), ground: CGPoint(x: 33, y: 11))
            .map { (coat.id, NSImage(cgImage: $0, size: CGSize(width: 36, height: 40))) }
    })

    private func set(_ value: Any?, _ key: String) {
        defaults.set(value, forKey: key)
        applySettings()
    }
    @objc private func pickCoat(_ s: NSMenuItem) { set(s.representedObject, "coat") }
    @objc private func pickSize(_ s: NSMenuItem) { set(s.representedObject, "size") }
    @objc private func pickSpeed(_ s: NSMenuItem) { set(s.representedObject, "speed") }
    @objc private func pickVolume(_ s: NSMenuItem) { set(s.representedObject, "volume") }
    @objc private func toggleStay() { cat.staying.toggle() }

    @objc private func toggleHidden() {
        if window.isVisible {
            window.orderOut(nil)
            soundBox.silence()
            schedule(0)
        } else {
            window.orderFrontRegardless()
            lastTick = CACurrentMediaTime()
            schedule(60)
        }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }
}

switch CommandLine.arguments.dropFirst().first {
case "--preview": Preview.sheets(to: CommandLine.arguments.last!)
case "--soak": Preview.soak()
case "--headings": Preview.headings()
case "--bench": Preview.bench(to: CommandLine.arguments.last!)
case "--sounds": Preview.sounds()
default:
    let app = NSApplication.shared
    let delegate = AppDelegate()
    delegate.paceTest = CommandLine.arguments.contains("--pace")
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
