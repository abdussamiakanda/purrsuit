import AppKit
import AVFoundation

/// Development aids, run from the command line:
///   Purrsuit --preview DIR   draws turnarounds, coats and one frame of each state
///   Purrsuit --headings      checks the cat never walks backwards
///   Purrsuit --sounds        checks every recording is there and plays
///   Purrsuit --bench DIR     times a frame and saves samples
///   Purrsuit --soak          an hour of random cursor movement, checked every frame
enum Preview {
    private static let screen = CGRect(x: 0, y: 0, width: 1600, height: 1000)

    private final class Sheet {
        let c: CGContext, columns: Int, rows: Int, zoom: Double
        var index = 0
        init(columns: Int, rows: Int, zoom: Double) {
            (self.columns, self.rows, self.zoom) = (columns, rows, zoom)
            c = CGContext(data: nil, width: Int(150 * zoom) * columns, height: Int(135 * zoom) * rows, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.setFillColor(CGColor(srgbRed: 0.62, green: 0.72, blue: 0.76, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        }
        func add(_ f: Figure, particles: [Particle] = [], _ coat: Coat, _ label: String) {
            guard index < columns * rows else { return }
            let x = Double(index % columns) * 150 * zoom, y = Double(rows - 1 - index / columns) * 135 * zoom
            let cell = CGSize(width: 150 * zoom, height: 135 * zoom)
            if let image = CatRenderer.shared.image(f, particles, coat: coat, zoom: zoom, size: cell, ground: CGPoint(x: 75 * zoom, y: 32 * zoom)) {
                c.draw(image, in: CGRect(origin: CGPoint(x: x, y: y), size: cell))
            }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            (label as NSString).draw(at: CGPoint(x: x + 6, y: y + 3), withAttributes: [.font: NSFont.systemFont(ofSize: 11)])
            index += 1
        }
        func write(_ path: String) {
            let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
            do { try png.write(to: URL(fileURLWithPath: path)) } catch { print(error); exit(1) }
        }
    }

    static func sheets(to dir: String) {
        let close = Sheet(columns: 4, rows: 2, zoom: 3.2)
        for (pose, yaw, head, coat) in [(Pose.sit, -1.57, -1.57, "orange"), (.sit, -0.85, -1.2, "orange"), (.sit, -2.3, -1.8, "silver"), (.sit, -0.6, -0.9, "black"),
                                        (.stand, -0.2, -0.7, "orange"), (.loaf, -0.4, -1.1, "cream"), (.sleep, -0.4, -2.1, "grey"), (.stand, -0.9, -1.2, "white")] {
            var f = Figure()
            f.pose = pose; f.yaw = yaw; f.headYaw = head; if coat == "silver" { f.pose.eyes = -1 }; f.nearSide = cos(yaw) >= -0.01 ? 1 : -1
            close.add(f, Coat.named(coat), coat)
        }
        close.write(dir + "/close.png")

        for (name, poses) in [("sit", [(Pose.sit, "orange"), (.sit, "tuxedo")]), ("stand", [(.stand, "orange"), (.stand, "calico")])] {
            let turns = Sheet(columns: 4, rows: 4, zoom: 2.4)
            for (pose, coat) in poses {
                for i in 0..<8 {
                    let yaw = -Double.pi / 2 + Double(i) * .pi / 4
                    var f = Figure()
                    f.pose = pose; f.yaw = yaw; f.headYaw = yaw
                    f.nearSide = cos(yaw) >= -0.01 ? 1 : -1
                    turns.add(f, Coat.named(coat), "\(coat) \(i * 45)°")
                }
            }
            turns.write(dir + "/\(name).png")
        }

        // One full wash from the front, the paw's side and the far side, then lying down.
        let wash = Sheet(columns: 6, rows: 4, zoom: 2.6)
        for (yaw, coat) in [(-1.3, "orange"), (-0.6, "tuxedo"), (-2.4, "grey")] {
            let washer = CatBrain(at: .zero, mouse: .zero)
            washer.pose(as: .groom, yaw: yaw)
            for i in 0..<230 {
                washer.update(dt: 1.0 / 60, mouse: CGPoint(x: cos(yaw) * 60, y: 40), screen: screen)
                if (coat == "tuxedo" ? [3, 7, 12, 128, 152, 170] : coat == "grey" ? [40, 45, 50, 55, 60, 65] : [30, 48, 100, 118, 140, 152]).contains(i) { wash.add(washer.figure, Coat.named(coat), String(format: "%.2f s", Double(i) / 60)) }
            }
        }
        for (pose, yaw, head) in [(Pose.loaf, -0.4, -0.9), (.loaf, -1.57, -1.57), (.loaf, 0.4, -0.3), (.sleep, -0.4, -2.1), (.crouch, -0.2, -0.6), (.stretch, -0.35, -0.6)] {
            var f = Figure()
            f.pose = pose; f.yaw = yaw; f.headYaw = head
            wash.add(f, Coat.all[0], "")
        }
        wash.write(dir + "/wash.png")

        // Legs up close: sitting from all sides, then one stretch of running.
        let legs = Sheet(columns: 6, rows: 3, zoom: 2.2)
        for yaw in [-1.57, -0.85, -0.3, 0.3, -2.3, -2.9] {
            var f = Figure()
            f.yaw = yaw; f.headYaw = yaw * 0.7 - 0.45; f.nearSide = cos(yaw) >= -0.01 ? 1 : -1
            legs.add(f, Coat.all[0], "sit")
        }
        var target = CGPoint(x: 200, y: 500)
        let runner = CatBrain(at: CGPoint(x: 100, y: 450), mouse: target)
        runner.scale = 1
        var strides = 0
        for i in 0..<600 where strides < 48 {
            if i > 20 { target.x += 11 }
            runner.update(dt: 1.0 / 60, mouse: target, screen: CGRect(x: 0, y: 0, width: 9000, height: 1000))
            guard runner.state == .follow, i >= 80 else { continue }
            strides += 1
            if strides % 4 == 0 { legs.add(runner.figure, Coat.all[strides % 8 == 0 ? 0 : 2], "run") }
        }
        legs.write(dir + "/legs.png")

        // The cursor goes straight up from a sitting cat that faces the viewer.
        let climb = Sheet(columns: 6, rows: 2, zoom: 1.7)
        var mouse = CGPoint(x: 560, y: 340)
        let cat = CatBrain(at: CGPoint(x: 500, y: 300), mouse: mouse)
        cat.scale = 1
        for i in 0..<240 {
            if i > 60, i < 150 { mouse.y += 6 }
            cat.update(dt: 1.0 / 60, mouse: mouse, screen: screen)
            if i >= 60, i % 15 == 0 { climb.add(cat.figure, Coat.all[0], String(format: "%.2fs  height %.0f", Double(i) / 60, cat.pos.y)) }
        }
        climb.write(dir + "/climb.png")

        let coats = Sheet(columns: 4, rows: 3, zoom: 2.4)
        for coat in Coat.all { coats.add(Figure(), coat, coat.name) }
        coats.write(dir + "/coats.png")

        states().write(dir + "/states.png")
    }

    /// Plays a scripted cursor through the behaviours.
    private static func states() -> Sheet {
        let sheet = Sheet(columns: 6, rows: 5, zoom: 1.7)
        var mouse = CGPoint(x: 500, y: 500), anchor = CGPoint.zero
        let cat = CatBrain(at: CGPoint(x: 400, y: 450), mouse: mouse)
        cat.scale = 1
        var seen: [CatState: Int] = [:]
        var last = CatState.sit, entered = 0.0, t = 0.0, log = ""
        while t < 200 {
            t += 1.0 / 60
            switch t {
            case 1..<3: mouse.x += 2                                   // slow drift right
            case 6..<6.6: mouse.x += 18                                // flick right, then back
            case 6.9..<7.4: mouse.x -= 36
            case 12..<15:                                              // wiggle nearby
                if anchor == .zero { anchor = CGPoint(x: cat.pos.x + 130, y: cat.pos.y + 40) }
                mouse = CGPoint(x: anchor.x + sin(t * 20) * 25, y: anchor.y)
            case 24..<27: mouse = CGPoint(x: cat.pos.x + sin(t * 14) * 18, y: cat.pos.y + 45)   // petting
            case 30..<31: mouse.y += 6                                 // away, then towards the viewer
            case 34..<35: mouse.y -= 8
            case 150..<151: mouse.x += 9                               // wake up
            default: break
            }
            cat.update(dt: 1.0 / 60, mouse: mouse, screen: screen)
            if cat.state != last {
                log += String(format: "%.1f %@  ", t, cat.state.rawValue)
                last = cat.state
                entered = t
            }
            let hold = [.sleep: 6.0, .pounce: 0.2, .petted: 1.0, .follow: 0.3, .crouch: 0.4, .alert: 0.1][cat.state] ?? 0.8
            let shots = seen[cat.state] ?? 0
            if t - entered > hold, shots < (cat.state == .follow ? 14 : cat.state == .sit ? 3 : 1), cat.state != .follow || Int(t * 60) % 20 == 0 {
                seen[cat.state] = shots + 1
                if cat.state == .sit { entered = t + 4 }
                sheet.add(cat.figure, particles: cat.particles, Coat.all[sheet.index % Coat.all.count], String(format: "%@ %.1fs", cat.state.rawValue, t))
            }
        }
        print(log)
        return sheet
    }

    /// Sends the cursor off in every direction and times how long the cat travels
    /// while facing more than 90° away from where it is going.
    static func headings() {
        var failures = 0
        for speed in [4.0, 10, 25] {
            for step in 0..<24 {
                let angle = Double(step) * .pi / 12
                var worst = 0.0
                for start in 0..<6 {
                    var mouse = CGPoint(x: 5000 + (start % 2 == 0 ? 70 : -70), y: 5000 + Double(start) * 12)
                    let cat = CatBrain(at: CGPoint(x: 5000, y: 5000), mouse: mouse)
                    cat.scale = [0.55, 0.8, 1.7][start / 2]
                    var backwards = 0.0
                    for i in 0..<360 {
                        if i > 90, i < 210 { mouse.x += cos(angle) * speed; mouse.y += sin(angle) * speed }
                        let before = cat.pos
                        cat.update(dt: 1.0 / 60, mouse: mouse, screen: CGRect(x: 0, y: 0, width: 10_000, height: 10_000))
                        let dx = cat.pos.x - before.x, dy = cat.pos.y - before.y
                        let off = abs(wrapped(atan2(dy, dx) - cat.figure.yaw))
                        backwards = cat.state == .follow && hypot(dx, dy) * 60 > 40 && off > .pi / 2 ? backwards + 1.0 / 60 : 0
                        worst = max(worst, backwards)
                    }
                }
                if worst > 0.15 {
                    failures += 1
                    print(String(format: "cursor %.0f px/s towards %3.0f°: walks backwards for %.2f s", speed * 60, angle * 180 / .pi, worst))
                }
            }
        }
        print(failures == 0 ? "headings ok" : "HEADINGS FAILED: \(failures) of 72")
        if failures > 0 { exit(1) }
    }

    /// Cost of one frame, on the GPU and on the CPU. Also saves the frames, to compare versions.
    static func bench(to dir: String) {
        let zoom = 2.4, size = CGSize(width: 220 * zoom, height: 180 * zoom), ground = CGPoint(x: 110 * zoom, y: 36 * zoom)
        var washing = Pose.sit
        washing.washR = 1; washing.wipe = 0.6; washing.eyes = 0
        let scenes: [(String, Pose, Double, String)] = [("sit", .sit, -0.85, "orange"), ("walk", .stand, -0.3, "silver"), ("away", .stand, 1.4, "calico"),
                                                        ("loaf", .loaf, -0.4, "tortie"), ("sleep", .sleep, -0.4, "grey"), ("wash", washing, -1.3, "tuxedo"),
                                                        ("crouch", .crouch, -2.8, "siamese"), ("leap", .leap, 0.3, "black")]
        var line = "GPU ms per frame:"
        for (name, pose, yaw, coat) in scenes {
            var f = Figure()
            f.pose = pose; f.yaw = yaw; f.headYaw = yaw - 0.3; f.nearSide = cos(yaw) >= 0 ? 1 : -1; f.height = name == "leap" ? 20 : 0
            let coat = Coat.named(coat)
            line += String(format: " %@ %.2f", name, CatRenderer.shared.cost(of: Rig(f, [], coat: coat, zoom: zoom, ground: ground, size: size), size: size) * 1000)
            let image = CatRenderer.shared.image(f, coat: coat, zoom: zoom, size: size, ground: ground)
            let png = NSBitmapImageRep(cgImage: image!).representation(using: .png, properties: [:])!
            try? png.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        print(line)
        var mouse = CGPoint(x: 500, y: 500), sink = 0
        let cat = CatBrain(at: CGPoint(x: 400, y: 450), mouse: mouse), frames = 60_000, start = CACurrentMediaTime()
        for i in 0..<frames {
            mouse.x = 800 + 400 * cos(Double(i) * 0.02)
            cat.update(dt: 1.0 / 60, mouse: mouse, screen: screen)
            sink += Rig(cat.figure, cat.particles, coat: Coat.all[0], zoom: 2, ground: .zero, size: size).data.count
        }
        print(String(format: "CPU: %.0f microseconds per frame", (CACurrentMediaTime() - start) / Double(frames) * 1e6), sink > 0 ? "" : "-")
    }

    static func sounds() {
        var all = [("purr", SoundBox.file("purr"))]
        for s in Sound.allCases {
            let files = SoundBox.files(of: s)
            if files.isEmpty { print("SOUND FAILED: no recording of \(s)"); exit(1) }
            all += files.map { ($0.lastPathComponent, $0) }
        }
        for (name, url) in all {
            guard let url, let p = try? AVAudioPlayer(contentsOf: url), p.prepareToPlay(), let f = try? AVAudioFile(forReading: url),
                  let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)), (try? f.read(into: b)) != nil,
                  let x = b.floatChannelData?[0] else { print("SOUND FAILED: \(name) does not play"); exit(1) }
            let n = Int(b.frameLength), peak = (0..<n).map { abs(x[$0]) }.max() ?? 0
            // Loud enough to hear, not clipped, and no click where it starts, ends or loops.
            guard peak > 0.1, peak < 0.95, abs(x[0] - x[n - 1]) < 0.02 else { print("SOUND FAILED: \(name) peak \(peak), ends \(x[0]) \(x[n - 1])"); exit(1) }
        }
        print("sounds ok: \(all.count) recordings playable")
    }

    static func soak() {
        var mouse = CGPoint(x: 500, y: 500), anchor = mouse, velocity = CGVector.zero, mode = 0
        let cat = CatBrain(at: CGPoint(x: 400, y: 450), mouse: mouse)
        cat.scale = 1
        var overlap: [String: [Double]] = [:], heard: [String: Int] = [:], ticks: [String: Int] = [:], lastYaw = cat.figure.yaw, fastest = 0.0, lowest = 0.0
        for i in 0..<216_000 {
            if i % 120 == 0 {
                mode = .random(in: 0..<8)
                velocity = CGVector(dx: .random(in: -25...25), dy: .random(in: -15...15))
                anchor = mouse
            }
            if mode < 3 { mouse.x += velocity.dx; mouse.y += velocity.dy }
            if mode == 3 { mouse.x = anchor.x + sin(Double(i) * 0.33) * 25 }
            if mode == 4, i % 3600 < 1800 { mouse = CGPoint(x: cat.pos.x + sin(Double(i) * 0.25) * 18, y: cat.pos.y + 45) }
            if i % 36_000 > 28_000 { mouse = anchor }                  // long rests
            mouse.x = min(max(mouse.x, 0), 1600)
            mouse.y = min(max(mouse.y, 0), 1000)
            cat.update(dt: 1.0 / 60, mouse: mouse, screen: screen)
            ticks[cat.state.rawValue, default: 0] += 1
            for s in cat.sounds { heard[s.rawValue, default: 0] += 1 }
            cat.sounds.removeAll()
            fastest = max(fastest, abs(wrapped(cat.figure.yaw - lastYaw)))
            lastYaw = cat.figure.yaw
            let deep = Rig.legOverlap(cat.figure)
            lowest = min(lowest, Rig.lowestPoint(cat.figure))
            overlap[cat.state.rawValue, default: []].append(deep)
            let values = Pose.fields.map { cat.figure.pose[keyPath: $0] } + [cat.figure.yaw, cat.figure.headYaw, cat.figure.headPitch]
            guard values.allSatisfy({ $0.isFinite && abs($0) < 400 }), screen.insetBy(dx: -120, dy: -120).contains(cat.pos) else {
                print("SOAK FAILED at tick \(i): state \(cat.state), pos \(cat.pos)")
                exit(1)
            }
        }
        print(String(format: "soak ok, largest turn in one frame %.0f°;", fastest * 180 / .pi),
              ticks.mapValues { $0 / 60 }.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)s" }.joined(separator: ", "))
        print(String(format: "legs reach %.1f below the floor at most%@", -lowest, lowest < -1 ? "  FLOOR FAILED" : ""))
        print("sounds in the hour:", heard.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        for (state, all) in overlap.sorted(by: { $0.key < $1.key }) {
            let bad = all.filter { $0 > 1 }.count
            print(String(format: "legs %@: deepest overlap %.1f, over 1 unit in %.0f%% of frames", state, all.max()!, 100 * Double(bad) / Double(all.count)))
        }
    }
}
