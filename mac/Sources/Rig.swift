import Foundation

/// Turns a pose into joint positions for the shader. Field order and types must
/// match `struct Cat` in CatShader.swift; everything is float4. Twin: windows/Rig.h.
struct Rig {
    private(set) var data: [SIMD4<Float>] = []

    /// `ground` and `size` are in pixels, `zoom` is pixels per local unit.
    init(_ fig: Figure, _ particles: [Particle], coat: Coat, zoom: Double, ground: CGPoint, size: CGSize) {
        let p = fig.pose, side = fig.nearSide
        let body = Frame(yaw: fig.yaw, origin: Frame.view(0, fig.height, 0))
        func at(_ m: Vec) -> Vec { body.point(m.x, m.y, m.z) }

        // Spine, in model space.
        let (pelvis, ribs) = Rig.trunk(fig)
        let skull = Vec(p.headX, p.headY, p.headZ * side - fig.bend * 7)
        let along = (ribs - pelvis).unit
        let loin = (pelvis + ribs) / 2 + Vec(-along.y, along.x, 0) * p.arch - Vec(0, 0, p.curl * 0.75 * side) + Vec(0, 0, fig.bend * 1.5)
        let neck = ribs + (skull - ribs) * 0.5 + Vec(1, -1, 0)

        // Tipped up a little so the face meets the raised camera; level from behind, so the ears show.
        let towards = 0.5 - 0.5 * sin(fig.headYaw)
        let head = Frame(yaw: fig.headYaw, pitch: (fig.headPitch * 0.8 + (p.nod + 7) * .pi / 180) * towards - 0.1 * (1 - towards),
                         roll: p.tilt * .pi / 180, origin: at(skull))
        let headScale = 1.55

        // A washing paw follows the face itself, so it stays on it however the head moves.
        func face(_ x: Double, _ y: Double, _ z: Double) -> Vec {
            let v = head.point(x * headScale, y * headScale, z * headScale) - body.o
            return Vec((v * body.f).sum(), (v * body.u).sum(), (v * body.r).sum())
        }
        let washing = [1.0, -1.0].map { s -> Vec in
            let a = face(12.6, -9.6, 1.5 * s), b = face(13.0, -4.5, 8.0 * s), c = face(9.2, 2.5, 9.6 * s), k = p.wipe
            return a * (1 - k) * (1 - k) + b * 2 * k * (1 - k) + c * k * k
        }
        let legs = Rig.legs(p, side: side, pelvis: pelvis, ribs: ribs, washing: washing)

        let tail = Rig.tail(fig, pelvis)

        // The screen half of the gaze, expressed along the head's own axes.
        let gaze = Vec(fig.gaze.dx, fig.gaze.dy, 0)
        let gazeSide = (gaze * head.r).sum(), gazeUp = (gaze * head.u).sum()

        func add(_ v: Vec, _ w: Double) { data.append(SIMD4(Float(v.x), Float(v.y), Float(v.z), Float(w))) }
        func add(_ c: RGB) { let l = c.linear; data.append(SIMD4(Float(l.x), Float(l.y), Float(l.z), 1)) }

        add(Vec(size.width, size.height, 1 / zoom), fig.time)
        add(Vec(ground.x, ground.y, p.eyes), min(1, max(0, p.mouth)))
        add(body.f, Double(coat.pattern.rawValue)); add(body.u, p.earsBack); add(body.r, p.tongue)
        add(head.f, gazeSide); add(head.u, gazeUp); add(head.r, 0)
        add(head.o, headScale)

        let spine = [(at(pelvis), 11), (at(loin), 12), (at(ribs), 11.8), (at(neck), 9.5)]
        let joints = legs.map { (at($0.0), $0.1) }, tailView = tail.map { (at($0.0), $0.1) }
        let headBall = (head.o + head.u * 4 * headScale, 17.5 * headScale)
        let tailBall = Rig.bounds(tailView)
        let all = Rig.bounds(spine + joints + tailView + [headBall])
        add(all.0, all.1 + 14)   // room for the whiskers
        add(headBall.0, headBall.1); add(tailBall.0, tailBall.1)
        for j in spine + joints { add(j.0, j.1) }
        // Paws point forward, except a raised one, which carries on along the forearm.
        let raise = [p.washR, p.washL, 0, 0]
        let points = (0..<4).map { i -> Vec in
            let arm = (joints[i * 4 + 3].0 - joints[i * 4 + 2].0).unit
            return (body.f * (1 - raise[i]) + arm * raise[i]).unit
        }
        for i in 0..<4 { add(points[i], raise[i]) }
        for f in points {
            let r = body.r
            add(Vec(r.y * f.z - r.z * f.y, r.z * f.x - r.x * f.z, r.x * f.y - r.y * f.x).unit, 0)
        }
        for j in tailView { add(j.0, j.1) }
        for i in 0..<4 {
            // The paw's pad reaches further than its joint.
            let ball = Rig.bounds(Array(joints[(i * 4)..<(i * 4 + 3)]) + [(joints[i * 4 + 3].0, 7)])
            add(ball.0, ball.1)
        }
        for c in [coat.base, coat.mark, coat.light, coat.dark, coat.eye, coat.nose] { add(c) }
        for s in [1.0, -1.0] {
            for (y, drop) in [(-4.0, 1.6), (-4.9, -0.4), (-5.8, -2.4)] {
                add(head.point(9.2 * headScale, y * headScale, s * 3.6 * headScale), 0)
                add(head.point(5.5 * headScale, (y + drop) * headScale, s * 16.5 * headScale), 0)
            }
        }
        for i in 0..<4 {
            guard i < particles.count else { add(.zero, 0); continue }
            let q = particles[particles.count - 1 - i], k = q.age / Particle.life
            let alpha = min(1, min(k * 6, (1 - k) * 2.5))
            add(Vec(q.x + q.drift * k, q.y + 26 * k, 0.7 + 0.5 * k), q.kind == .heart ? -alpha : alpha)
        }
    }

    /// A turning cat bends into the turn; a sleeping one curls up.
    private static func trunk(_ fig: Figure) -> (pelvis: Vec, ribs: Vec) {
        let p = fig.pose
        return (Vec(p.hipX, p.hipY, p.curl * 0.35 * fig.nearSide - fig.bend * 3),
                Vec(p.chestX, p.chestY, p.curl * 0.2 * fig.nearSide - fig.bend * 1.5))
    }

    /// Four legs of four joints each: front right, front left, hind right, hind left.
    private static func legs(_ p: Pose, side: Double, pelvis: Vec, ribs: Vec, washing: [Vec] = []) -> [(Vec, Double)] {
        // Legs. Knees point forward, elbows and hocks back.
        var legs: [(Vec, Double)] = []
        for s in [1.0, -1.0] {
            let paw = Vec(s > 0 ? p.frontRX : p.frontLX, (s > 0 ? p.frontRY : p.frontLY) + 3.2, s * p.frontZ + p.feetZ * side)
            let up = washing.isEmpty ? 0 : s > 0 ? p.washR : p.washL
            let shoulder = ribs + Vec(2.5, -3, s * 5.2) + Vec(2, 2.5, s) * up
            var hand = paw, wrist = paw + Vec(-1.2, 4.8, 0)
            if up > 0 {
                // Lifted: the wrist hangs below the paw and the elbow points at the ground.
                hand = paw * (1 - up) + washing[s > 0 ? 0 : 1] * up
                let below = hand + (shoulder + Vec(4, -9, 0) - hand).unit * 4.6
                wrist = wrist * (1 - up) + below * up
            }
            let elbow = Rig.grounded(Rig.joint(shoulder, wrist, 10.5, 10.5, towards: Vec(-1 + 0.8 * up, -0.25 - 0.75 * up, s * (0.12 + 0.3 * up))), 5.0)
            legs += [(shoulder, 6.6), (elbow, 5.0), (Rig.grounded(wrist, 4.2), 4.2), (hand, 3.6)]
        }
        for s in [1.0, -1.0] {
            let paw = Vec(s > 0 ? p.hindRX : p.hindLX, (s > 0 ? p.hindRY : p.hindLY) + 3.2, s * p.hindZ + p.feetZ * side)
            let hip = pelvis + Vec(1.5, -0.5, s * 4.6)
            let hock = paw + Vec(-4.5 - 4.5 * p.plant, 7 - 5.6 * p.plant, -s * 0.6)
            let knee = Rig.joint(hip, hock, 11.5 - 3.5 * p.plant, 12 - 3 * p.plant, towards: Vec(1, 0.35 * p.plant, s * (0.3 + 0.2 * p.plant)))
            let low = Rig.grounded(knee, 6.2 + 0.8 * p.plant)
            let fore = Array(legs[(s > 0 ? 0 : 4)..<(s > 0 ? 4 : 8)])
            legs += [(hip, 9.0 + p.plant)] + [(low, 6.2 + 0.8 * p.plant), (hock, 3.8), (paw, 3.6)].map { (Rig.clear($0.0, $0.1, of: fore, side: s), $0.1) }
        }
        return legs
    }

    /// Folded legs spread along the floor instead of poking through it.
    private static func grounded(_ q: Vec, _ r: Double) -> Vec { Vec(q.x, max(q.y, r - 0.2), q.z) }

    /// The lowest any leg reaches; the floor is 0.
    static func lowestPoint(_ fig: Figure) -> Double {
        let (pelvis, ribs) = trunk(fig)
        return legs(fig.pose, side: fig.nearSide, pelvis: pelvis, ribs: ribs).map { $0.0.y - $0.1 }.min() ?? 0
    }

    /// Moves a hind-leg joint outwards just enough to pass beside the foreleg.
    private static func clear(_ q: Vec, _ r: Double, of fore: [(Vec, Double)], side s: Double) -> Vec {
        var out = q.z * s
        let paw = fore[3].0
        let bones = [(fore[1], fore[2]), (fore[2], fore[3]), ((paw + Vec(-1, 0, 0), 4.6), (paw + Vec(3, 0, 0), 4.6))]
        let isPaw = r < 3.7
        for shift in isPaw ? [-0.5, 1.2, 3.0] : [0] {
            let at = q + Vec(shift, 0, 0), radius = isPaw ? 4.6 : r
            for (a, b) in bones {
                for i in 0...6 {
                    let k = Double(i) / 6, m = a.0 + (b.0 - a.0) * k
                    let reach = a.1 + (b.1 - a.1) * k + radius
                    let flat = hypot(at.x - m.x, at.y - m.y)
                    if flat < reach { out = max(out, m.z * s + (reach * reach - flat * flat).squareRoot()) }
                }
            }
        }
        return Vec(q.x, q.y, out * s)
    }

    /// How deep the front legs sink into the hind legs, in local units; 0 or less means clear.
    static func legOverlap(_ fig: Figure) -> Double {
        let (pelvis, ribs) = trunk(fig)
        let j = legs(fig.pose, side: fig.nearSide, pelvis: pelvis, ribs: ribs)
        typealias Bone = (a: Vec, b: Vec, ra: Double, rb: Double)
        func bones(_ leg: Int, from first: Int) -> [Bone] {
            let l = Array(j[(leg * 4)..<(leg * 4 + 4)]), paw = l[3].0
            return (first..<3).map { (l[$0].0, l[$0 + 1].0, l[$0].1, l[$0 + 1].1) } + [(paw + Vec(-0.4, 0, 0), paw + Vec(2.6, 0, 0), 4.3, 4.3)]
        }
        var worst = -100.0
        for f in 0..<2 { for h in 2..<4 { for a in bones(f, from: 1) { for b in bones(h, from: 0) {
            for i in 0...8 {
                let u = Double(i) / 8, q = a.a + (a.b - a.a) * u, d = b.b - b.a
                let v = min(1, max(0, ((q - b.a) * d).sum() / max(1e-6, (d * d).sum())))
                worst = max(worst, a.ra + (a.rb - a.ra) * u + b.ra + (b.rb - b.ra) * v - (q - b.a - d * v).length)
            }
        } } } }
        return worst
    }

    /// Where the middle joint of a two-bone limb goes.
    private static func joint(_ a: Vec, _ b: Vec, _ l1: Double, _ l2: Double, towards: Vec) -> Vec {
        let ab = b - a, d = max(0.5, ab.length), dir = ab / d
        // Out of reach: spread the stretch over both bones.
        guard d < l1 + l2 - 0.05 else { return a + ab * (l1 / (l1 + l2)) }
        let x = min(l1, max(-l1, (d * d + l1 * l1 - l2 * l2) / (2 * d)))
        let bend = (towards - dir * (towards * dir).sum()).unit
        return a + dir * x + bend * max(0, l1 * l1 - x * x).squareRoot()
    }

    private static func tail(_ fig: Figure, _ pelvis: Vec) -> [(Vec, Double)] {
        let p = fig.pose, count = 10
        var at = pelvis + Vec(-8, p.tailBase, 0)
        at.y = max(4.2, at.y)
        var points = [(at, 4.4)]
        for i in 0..<(count - 1) {
            let k = Double(i) / Double(count - 1)
            let sway = sin(fig.time * 2.4 - k * 3) * p.tailSway * k * 2
            let a = (p.tailAngle + p.tailCurl * Double(i) + sway * 0.6) * .pi / 180
            let free = Vec(cos(a), sin(a), sin(sway * .pi / 180) * 0.9)
            let b = (150 - 21 * Double(i) + sway) * .pi / 180
            let lying = Vec(cos(b), 0, sin(b) * fig.nearSide)
            at += (free * (1 - p.tailWrap) + lying * p.tailWrap).unit * 4.7
            at.y = max(3.8, at.y)
            points.append((at, 4.4 - 0.7 * k))
        }
        return points
    }

    private static func bounds(_ balls: [(Vec, Double)]) -> (Vec, Double) {
        let centre = balls.reduce(Vec.zero) { $0 + $1.0 } / Double(balls.count)
        return (centre, balls.map { ($0.0 - centre).length + $0.1 }.max() ?? 0)
    }
}

extension Vec {
    var length: Double { (self * self).sum().squareRoot() }
    var unit: Vec { self / Swift.max(1e-6, length) }
}
