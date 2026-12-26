import Foundation

enum CatState: String {
    case sit, alert, follow, ignore, groom, yawn, loaf, sleep, stretch, crouch, pounce, petted, zoomies
}

struct Particle {
    enum Kind { case z, heart }
    let kind: Kind
    var x, y, age, drift: Double
    static let life = 1.8
}

/// Decides what the cat does and moves it. Knows nothing about windows.
/// The Windows version has a twin, windows/CatBrain.h: change behaviour in both.
/// `pos` is the point on the ground between the cat's paws, in screen coordinates.
final class CatBrain {
    private(set) var state = CatState.sit
    private(set) var pos: CGPoint
    private(set) var figure = Figure()
    private(set) var time = 0.0
    private(set) var particles: [Particle] = []
    private(set) var energy = 0.8

    var scale = 0.8
    var speed = 1.0
    var staying = false
    /// Sounds made since the last frame; the app plays and clears them.
    var sounds: [Sound] = []
    var isPurring: Bool { state == .petted && stateTime > 0.4 }

    private var base = Pose.sit
    private var vel = CGVector.zero
    private var side = 1.0
    private var restYaw = -0.85, headTurn = -0.3, turnSpeed = 0.0, turning = false
    private var heading: Double?           // where the cat is trying to go
    private var turnWay = 0.0             // side chosen for an about-turn, kept until it is done
    private var groomRight = true
    private static let washCycle = 2.6     // seconds
    private var quiet = 6.0                // seconds until the cat may speak again
    private var speaking = 0.0, speech = 1.0
    private var stateTime = 0.0, stateLength = 5.0
    private var stride = 0.0, gait = 0.0, run = 0.0
    private var skidding = false
    private var blinkIn = 3.0
    private var idle = 0.0
    private var lastMouse: CGPoint
    private var trail: [(t: Double, p: CGPoint)] = []
    private var pounceCooldown = 0.0, petGrace = 0.0, particleIn = 0.0
    private var leapFrom = CGPoint.zero, leapTo = CGPoint.zero
    private var zoomTarget = CGPoint.zero

    init(at point: CGPoint, mouse: CGPoint) {
        pos = point
        lastMouse = mouse
    }

    /// Frames per second worth drawing right now.
    var frameRate: Double {
        switch state {
        // Only breathing and a drifting Z.
        case .sleep: return 20
        // Full speed until it has settled and the cursor is still; then just the tail moves.
        case .loaf, .sit, .ignore: return idle < 1.5 || stateTime < 1 || speaking > 0 || turning ? 60 : 30
        default: return 60
        }
    }

    func update(dt: Double, mouse: CGPoint, screen: CGRect) {
        time += dt
        stateTime += dt
        pounceCooldown -= dt
        petGrace -= dt
        quiet -= dt
        speaking -= dt
        trackMouse(mouse, dt)

        let skull = Frame(yaw: figure.yaw).point(base.headX, base.headY, 0)
        let head = CGPoint(x: pos.x + skull.x * scale, y: pos.y + skull.y * scale)
        let toMouse = CGVector(dx: mouse.x - pos.x, dy: mouse.y - pos.y)
        if abs(toMouse.dx) > 30 * scale { side = toMouse.dx > 0 ? 1 : -1 }
        let target = clamp(CGPoint(x: mouse.x - side * 64 * scale, y: mouse.y - 42 * scale), screen)
        let gap = hypot(target.x - pos.x, target.y - pos.y)
        let bodyDistance = hypot(mouse.x - pos.x, mouse.y - (pos.y + 34 * scale))
        // Hold still while the cursor is on the cat, so it can be petted.
        let wantsToFollow = !staying && gap > 75 * scale && bodyDistance > 55 * scale
        let rubbing = bodyDistance < 48 * scale && reversals() >= 2
        if rubbing { petGrace = 1.2 }

        var moving = false
        skidding = false

        switch state {
        case .sit, .groom, .yawn, .loaf:
            if rubbing { enter(.petted) }
            else if wantsToPounce(bodyDistance) { enter(.crouch, .random(in: 0.7...1.2)) }
            else if wantsToFollow { enter(.alert, .random(in: 0.12...0.4)) }
            else if stateTime > stateLength { nextIdleAct() }

        case .alert:
            if rubbing { enter(.petted) }
            else if wantsToPounce(bodyDistance) { enter(.crouch, .random(in: 0.7...1.2)) }
            else if stateTime > stateLength {
                if gap < 600, energy < 0.95, Double.random(in: 0...1) < 0.1 {
                    enter(.ignore, .random(in: 1.5...3.5))
                } else { enter(.follow) }
            }

        case .ignore:
            if rubbing { enter(.petted) }
            else if stateTime > stateLength { wantsToFollow ? enter(.follow) : settle() }

        case .follow:
            moving = true
            steer(to: target, gap: gap, top: 950, dt)
            let v = hypot(vel.dx, vel.dy)
            if staying || (gap < 9 && v < 45) { settle() }
            else if v < 200, wantsToPounce(bodyDistance) { enter(.crouch, .random(in: 0.6...1.0)) }

        case .sleep:
            if rubbing && stateTime > 1 { enter(.petted) }
            else if wantsToFollow { enter(.stretch, 1.1) }

        case .stretch:
            if stateTime > stateLength {
                say(.meow, chance: 0.7)
                wantsToFollow ? enter(.follow) : settle()
            }

        case .crouch:
            if bodyDistance > 420 * scale { enter(.follow) }
            else if stateTime > stateLength {
                leapFrom = pos
                leapTo = clamp(CGPoint(x: mouse.x - side * 34 * scale, y: mouse.y - 12 * scale), screen)
                enter(.pounce, 0.42)
            }

        case .pounce:
            let u = min(1, stateTime / stateLength)
            pos.x = leapFrom.x + (leapTo.x - leapFrom.x) * u
            pos.y = leapFrom.y + (leapTo.y - leapFrom.y) * u
            figure.height = 4 * 34 * u * (1 - u)
            if u >= 1 {
                figure.height = 0
                pounceCooldown = .random(in: 4...9)
                sounds.append(.land)
                settle()
            }

        case .petted:
            if petGrace < 0 { settle() }

        case .zoomies:
            moving = true
            let d = hypot(zoomTarget.x - pos.x, zoomTarget.y - pos.y)
            steer(to: zoomTarget, gap: d, top: 850, dt)
            if d < 70 { zoomTarget = randomPoint(screen) }
            if stateTime > stateLength || staying { staying ? settle() : enter(.follow) }
        }

        if !moving {
            let k = exp(-dt * 12)
            vel.dx *= k; vel.dy *= k
        }

        let v = hypot(vel.dx, vel.dy)
        energy = min(1, max(0, energy + dt * (state == .sleep ? 0.02 : v > 300 ? -0.02 : 0.001)))

        updateYaw(toMouse, moving, dt)
        updateHead(from: head, mouse, moving, dt)
        updatePose(moving: moving, speed: v, dt)
        updateParticles(dt)
    }

    /// Starts in a given state, for previews.
    func pose(as s: CatState, yaw: Double) {
        figure.yaw = yaw
        restYaw = yaw
        enter(s, 60)
    }

    // MARK: Decisions

    private func enter(_ s: CatState, _ length: Double = 0) {
        state = s
        stateTime = 0
        stateLength = length
        if s == .groom { groomRight = cos(figure.yaw) > 0 }
        switch s {
        case .alert: say([.meow, .mew, .trill].randomElement()!, chance: 0.35)
        case .petted: say(Bool.random() ? .trill : .mew, chance: 0.6)
        case .yawn: say(.yawn, chance: 0.7)
        case .zoomies: say(.trill, chance: 0.8)
        default: break
        }
    }

    /// Speaks if it hasn't lately, so it stays charming rather than noisy.
    private func say(_ sound: Sound, chance: Double) {
        guard quiet < 0, .random(in: 0...1) < chance else { return }
        sounds.append(sound)
        quiet = .random(in: 14...30)
        speech = max(0.1, sound.mouthTime)
        speaking = sound.mouthTime
    }

    private func settle() { enter(.sit, .random(in: 3...7)) }

    private func nextIdleAct() {
        let tired = energy < 0.25
        if idle > (tired ? 12 : 45) { enter(.sleep); return }
        if idle > 20 { enter(.loaf, .random(in: 12...22)); return }
        let roll = Double.random(in: 0...1)
        if state != .sit { settle() }
        else if roll < 0.4 { enter(.groom, CatBrain.washCycle * Double.random(in: 2...3).rounded()) }
        else if roll < 0.6 { enter(.yawn, 1.5) }
        else if roll < 0.63, energy > 0.7, !staying {
            zoomTarget = pos
            enter(.zoomies, .random(in: 2.5...4))
        } else {
            // Asking for attention, but not once you have clearly left it alone.
            if idle < 30 { say(.random(in: 0...1) < 0.7 ? .meow : .mew, chance: 0.6) }
            settle()
        }
    }

    private func wantsToPounce(_ distance: Double) -> Bool {
        !staying && pounceCooldown < 0 && energy > 0.15
            && distance > 55 * scale && distance < 260 * scale && reversals() >= 4
    }

    // MARK: Senses

    private func trackMouse(_ mouse: CGPoint, _ dt: Double) {
        idle = hypot(mouse.x - lastMouse.x, mouse.y - lastMouse.y) > 1 ? 0 : idle + dt
        lastMouse = mouse
        trail.append((time, mouse))
        trail.removeAll { $0.t < time - 1.1 }
    }

    /// How often the cursor changed direction recently, if it stayed in a small area.
    private func reversals() -> Int {
        guard let first = trail.first?.p else { return 0 }
        var count = 0
        var lo = first, hi = first
        for axis in [\CGPoint.x, \CGPoint.y] {
            var anchor = first[keyPath: axis], direction = 0.0, turns = 0
            for (_, p) in trail {
                lo[keyPath: axis] = min(lo[keyPath: axis], p[keyPath: axis])
                hi[keyPath: axis] = max(hi[keyPath: axis], p[keyPath: axis])
                let d = p[keyPath: axis] - anchor
                if d * direction > 0 { anchor = p[keyPath: axis] }
                else if abs(d) > 5 {
                    if direction != 0 { turns += 1 }
                    direction = d > 0 ? 1 : -1
                    anchor = p[keyPath: axis]
                }
            }
            count = max(count, turns)
        }
        return max(hi.x - lo.x, hi.y - lo.y) < 170 ? count : 0
    }

    // MARK: Movement

    private func steer(to target: CGPoint, gap: Double, top: Double, _ dt: Double) {
        guard gap > 0.01 else { return }
        let course = atan2(target.y - pos.y, target.x - pos.x)
        if gap > 10 * scale { heading = course }
        // Turn first, then go: no pace until the cat faces roughly the right way.
        let facing = gap > 10 * scale ? max(0, cos(wrapped(course - figure.yaw))) : 1
        let want = min(top * speed, gap * 3.2) * facing
        let desired = CGVector(dx: (target.x - pos.x) / gap * want, dy: (target.y - pos.y) / gap * want)
        let change = CGVector(dx: desired.dx - vel.dx, dy: desired.dy - vel.dy)
        let size = hypot(change.dx, change.dy)
        // Limited grip is what makes the cat overshoot after a sprint.
        let limit = 1900 * speed * dt
        let k = size > limit ? limit / size : 1
        vel.dx += change.dx * k
        vel.dy += change.dy * k
        pos.x += vel.dx * dt
        pos.y += vel.dy * dt
        skidding = hypot(vel.dx, vel.dy) > 220 && desired.dx * vel.dx + desired.dy * vel.dy < 0
    }

    private func clamp(_ p: CGPoint, _ r: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, r.minX + 45 * scale), r.maxX - 45 * scale),
                y: min(max(p.y, r.minY + 4), r.maxY - 90 * scale))
    }

    private func randomPoint(_ r: CGRect) -> CGPoint {
        clamp(CGPoint(x: pos.x + .random(in: -450...450), y: pos.y + .random(in: -220...220)), r)
    }

    // MARK: Animation

    /// Turns the whole body. The renderer draws whatever angle results.
    private func updateYaw(_ toMouse: CGVector, _ moving: Bool, _ dt: Double) {
        var goal = figure.yaw
        if moving {
            if !skidding, let heading { goal = heading }
        } else {
            // At rest the cat sits at an angle to the viewer, on the cursor's side.
            let lean = min(1, max(-1, toMouse.dx / (80 * scale)))
            let front = -.pi / 2 + lean * 0.95
            switch state {
            case .crouch: goal = atan2(toMouse.dy, toMouse.dx)
            case .pounce: goal = atan2(leapTo.y - leapFrom.y, leapTo.x - leapFrom.x)
            case .ignore: goal = side > 0 ? 2.0 : 1.14              // back turned on you
            case .sleep, .loaf: goal = cos(restYaw) >= 0 ? -0.4 : .pi + 0.4
            case .stretch: goal = cos(restYaw) >= 0 ? -0.35 : .pi + 0.35
            default:
                // Shuffle round only when the cursor has clearly changed side.
                if abs(wrapped(front - restYaw)) > 0.6 { restYaw = front }
                goal = restYaw
            }
        }
        if moving || state == .crouch { restYaw = -.pi / 2 + (cos(figure.yaw) >= 0 ? 0.75 : -0.75) }

        var diff = wrapped(goal - figure.yaw)
        // Left and right are nearly equal in an about-turn, so choose once and stick to it.
        // Going sideways, choose the way round the front, where the face stays visible.
        if abs(diff) > 2.4 {
            if turnWay == 0 {
                let roundTheBack = sin(figure.yaw + diff / 2) > 0
                turnWay = (diff > 0) != (roundTheBack && abs(cos(goal)) > 0.7) ? 1 : -1
            }
            if diff * turnWay < 0 { diff += turnWay * 2 * .pi }
        } else { turnWay = 0 }
        let top = (moving || state == .pounce ? 12.0 : 6.5) * dt
        let step = min(top, max(-top, diff * (1 - exp(-dt * 13))))
        figure.yaw = wrapped(figure.yaw + step)
        turnSpeed = abs(step) / dt
        figure.bend += (min(1, max(-1, step / dt / 5)) - figure.bend) * (1 - exp(-dt * 9))
        turning = !moving && abs(diff) > (turning ? 0.35 : 1.0)

        let near = cos(figure.yaw) >= 0 ? 1.0 : -1.0
        figure.nearSide += (near - figure.nearSide) * (1 - exp(-dt * 9))
    }

    private func updateHead(from head: CGPoint, _ mouse: CGPoint, _ moving: Bool, _ dt: Double) {
        let d = CGVector(dx: (mouse.x - head.x) / scale, dy: (mouse.y - head.y) / scale)
        let distance = hypot(d.dx, d.dy)
        // The cursor hovers a little in front of the screen, so a nearby one gets a look at you.
        let depth = max(90, distance * 0.55)
        var turn = wrapped(atan2(-depth, d.dx) - figure.yaw)
        var pitch = min(0.55, max(-0.4, atan2(d.dy, hypot(d.dx, depth))))
        var gaze = CGVector(dx: d.dx / max(60, distance), dy: d.dy / max(60, distance))

        switch state {
        case .sleep: turn = figure.nearSide > 0 ? -1.7 : 1.7; pitch = -0.1; gaze = .zero
        case .groom: turn = groomRight ? -0.2 : 0.2; pitch = -0.1; gaze = .zero
        case .yawn, .petted: turn *= 0.6; pitch = 0.1; gaze = .zero
        case .stretch: turn *= 0.4; pitch = 0; gaze = .zero
        case .ignore: turn = side > 0 ? 0.5 : -0.5; pitch = 0.15; gaze = .zero
        default: break
        }
        let limit = moving ? 0.7 : state == .sleep ? 1.7 : 1.25
        // Walking away from the viewer, looking back would need an owl's neck.
        let away = min(1, max(0, (2.3 - abs(turn)) / 0.7))
        turn = min(limit, max(-limit, turn)) * ([.ignore, .sleep].contains(state) ? 1 : away)

        let k = 1 - exp(-dt * (state == .sleep ? 4 : 10))
        headTurn += (turn - headTurn) * k
        figure.headYaw = figure.yaw + headTurn
        figure.headPitch += (pitch - figure.headPitch) * k
        figure.gaze.dx += (gaze.dx - figure.gaze.dx) * k
        figure.gaze.dy += (gaze.dy - figure.gaze.dy) * k
    }

    private func updatePose(moving: Bool, speed v: Double, _ dt: Double) {
        var goal: Pose
        var rate = 11.0
        switch state {
        case .sit, .ignore:
            goal = .sit
            // Now and then, a curious tilt of the head.
            if state == .sit { goal.tilt = 12 * max(0, sin(time * 0.55) - 0.6) / 0.4 * (sin(time * 0.21) > 0 ? 1 : -1) }
        case .alert: goal = .sit; goal.headY += 2; goal.tilt = side * 11
        case .follow, .zoomies: goal = skidding ? .skid : .stand; rate = skidding ? 20 : 14
        case .groom:
            // Wash like a real cat: a few licks of the paw, then wipe it down over the cheek.
            goal = .sit
            let cycle = (stateTime / CatBrain.washCycle).truncatingRemainder(dividingBy: 1), toward = groomRight ? 1.0 : -1.0
            let lick = cycle < 0.5 ? sin(stateTime * 19) : 0
            goal.wipe = cycle < 0.5 ? 0 : sin((cycle - 0.5) * 2 * .pi)
            if groomRight { goal.washR = 1 } else { goal.washL = 1 }
            goal.headX = 6; goal.headY = 45 - 2 * goal.wipe
            goal.nod = -6 + 7 * lick - 8 * goal.wipe
            goal.tilt = toward * (4 + 15 * goal.wipe)
            goal.tongue = max(0, 1.5 * lick)
            goal.eyes = 0
            rate = 14
        case .yawn:
            goal = .sit
            let open = sin(min(1, stateTime / 1.5) * .pi)
            goal.mouth = open; goal.eyes = 1 - open
            goal.nod = 16 * open; goal.earsBack = 0.7 * open
        case .loaf: goal = .loaf; goal.eyes = sin(time * 0.9) > -0.3 ? -1 : 1; rate = 5   // slow, contented blinks
        case .sleep: goal = .sleep; rate = 3.5
        case .stretch: goal = .stretch; rate = 8
        case .crouch:
            goal = .crouch
            if stateTime > 0.3 {
                let wiggle = sin(stateTime * 26)
                goal.hipX += wiggle * 2; goal.tilt = wiggle * 3
            }
            rate = 16
        case .pounce: goal = .leap; rate = 24
        case .petted:
            goal = .sit
            goal.eyes = -1; goal.tilt = sin(time * 4) * 9; goal.nod = 6; goal.headY += 2
        }
        // To turn right round, a sitting cat gets up and steps.
        if turning, [.sit, .alert, .ignore].contains(state) { goal = .stand; goal.headX = 17 }
        base.ease(to: goal, amount: 1 - exp(-dt * rate))

        // Gait, driven by distance covered so the paws don't slide at walking pace.
        let ease = 1 - exp(-dt * 10)
        let walking = moving && !skidding ? min(1, v / 60) : 0
        let shuffling = moving || state == .pounce ? 0 : min(0.45, turnSpeed / 7)
        gait += (max(walking, shuffling) - gait) * ease
        run += ((v > 330 ? 1 : 0) - run) * ease
        let reach = 7 + 6 * run
        stride += max(min(2 * .pi * v / (4 * reach * scale), 23), shuffling * 30) * dt

        var pose = base
        func step(_ x: WritableKeyPath<Pose, Double>, _ y: WritableKeyPath<Pose, Double>, _ offset: Double) {
            pose[keyPath: x] += cos(stride + offset) * reach * gait
            pose[keyPath: y] += max(0, -sin(stride + offset)) * (6 + 5 * run) * gait
        }
        // Trot moves diagonal pairs together; a gallop moves front and hind pairs.
        step(\.frontRX, \.frontRY, 0)
        step(\.frontLX, \.frontLY, .pi - (.pi - 0.6) * run)
        step(\.hindRX, \.hindRY, .pi)
        step(\.hindLX, \.hindLY, (.pi + 0.6) * run)
        // At a gallop the feet land further apart, front to back.
        for x in [\Pose.frontRX, \Pose.frontLX] { pose[keyPath: x] += 3 * run * gait }
        for x in [\Pose.hindRX, \Pose.hindLX] { pose[keyPath: x] -= 2 * run * gait }
        let bob = sin(stride * 2) * 1.2 * (1 - run) * gait
        let rock = sin(stride) * 4 * run * gait
        pose.hipY += bob - rock
        pose.chestY += bob + rock
        pose.headY += bob * 0.6 + rock * 0.6 - 5 * run
        pose.headX += 4 * run
        pose.tailAngle += 28 * run

        // Breathing, and blinking.
        let breath = sin(time * (state == .sleep ? 1.7 : 2.6)) * (state == .sleep ? 1.1 : 0.5) * (1 - gait)
        pose.hipY += breath
        pose.chestY += breath
        blinkIn -= dt
        if blinkIn < 0 { blinkIn = .random(in: 2...6) }
        if blinkIn < 0.13 { pose.eyes = min(0, pose.eyes) }
        if speaking > 0 { pose.mouth = max(pose.mouth, 0.75 * sin(.pi * (1 - speaking / speech))) }
        figure.pose = pose
        figure.time = time
    }

    private func updateParticles(_ dt: Double) {
        for i in particles.indices { particles[i].age += dt }
        particles.removeAll { $0.age > Particle.life }
        particleIn -= dt
        guard particleIn < 0 else { return }
        let p = figure.pose
        let head = Frame(yaw: figure.yaw).point(p.headX, p.headY, p.headZ * figure.nearSide)
        if state == .sleep, stateTime > 2 {
            particleIn = 1.5
            particles.append(Particle(kind: .z, x: head.x + 12, y: head.y + 24, age: 0, drift: 10))
        } else if state == .petted {
            particleIn = 0.55
            particles.append(Particle(kind: .heart, x: head.x + .random(in: -16...16), y: head.y + 24, age: 0, drift: .random(in: -6...6)))
        }
    }
}
