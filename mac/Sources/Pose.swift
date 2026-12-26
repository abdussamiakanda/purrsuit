import Foundation

// Twin of this file and Coat.swift: windows/Pose.h.

typealias Vec = SIMD3<Double>

/// One skeleton configuration in model space: x forward, y up, z to the cat's
/// right. Paws rest on y = 0. Every state is a target pose the cat eases towards.
struct Pose {
    var hipX = -16.0, hipY = 29.0, chestX = 9.0, chestY = 29.5
    var headX = 20.0, headY = 46.0, headZ = 0.0
    var arch = 1.0                            // how far the back bows out
    var curl = 0.0                            // sideways curl of the spine
    var nod = 0.0, tilt = 0.0                 // degrees
    var frontRX = 12.0, frontRY = 0.0, frontLX = 12.0, frontLY = 0.0
    var hindRX = -17.0, hindRY = 0.0, hindLX = -17.0, hindLY = 0.0
    var frontZ = 5.6, hindZ = 6.8             // distance of the paws from the midline
    var feetZ = 0.0                           // shifts all paws to one side
    var plant = 0.0                           // 0 = up on the toes, 1 = hind foot flat
    var tailBase = 4.0                        // height relative to the hip
    var tailAngle = 135.0, tailCurl = -5.0    // degrees: direction at the base, bend per segment
    var tailWrap = 0.0                        // 1 = lying on the ground, curled round the body
    var tailSway = 6.0
    var washR = 0.0, washL = 0.0              // 1 = that front paw is up at the face
    var wipe = 0.0                            // where it is: 0 = at the mouth, 1 = up on the cheek
    var tongue = 0.0
    var eyes = 1.0                            // 1 = open, 0 = asleep, -1 = happily shut
    var mouth = 0.0, earsBack = 0.0

    static let fields: [WritableKeyPath<Pose, Double>] = [
        \.hipX, \.hipY, \.chestX, \.chestY, \.headX, \.headY, \.headZ, \.arch, \.curl, \.nod, \.tilt,
        \.frontRX, \.frontRY, \.frontLX, \.frontLY, \.hindRX, \.hindRY, \.hindLX, \.hindLY,
        \.frontZ, \.hindZ, \.feetZ, \.plant, \.tailBase, \.tailAngle, \.tailCurl, \.tailWrap, \.tailSway,
        \.washR, \.washL, \.wipe, \.tongue, \.eyes, \.mouth, \.earsBack,
    ]

    mutating func ease(to target: Pose, amount: Double) {
        for f in Pose.fields { self[keyPath: f] += (target[keyPath: f] - self[keyPath: f]) * amount }
    }

    private static func make(_ change: (inout Pose) -> Void) -> Pose {
        var p = Pose()
        change(&p)
        return p
    }

    static let stand = Pose()

    /// Upright on the haunches, hind feet flat, front legs straight down from the shoulder.
    static let sit = make {
        $0.hipX = -11; $0.hipY = 12.5; $0.chestX = 1; $0.chestY = 30; $0.arch = 2.5
        $0.headX = 6; $0.headY = 49
        $0.frontRX = 13; $0.frontLX = 13; $0.hindRX = 1; $0.hindLX = 1
        $0.frontZ = 4.8; $0.hindZ = 12; $0.plant = 1
        $0.tailBase = -6; $0.tailWrap = 1; $0.tailSway = 5
    }

    static let loaf = make {
        $0.hipX = -13; $0.hipY = 13; $0.chestX = 7; $0.chestY = 13.5; $0.arch = 2.5
        $0.headX = 13; $0.headY = 29
        $0.frontRX = 15; $0.frontLX = 15; $0.hindRX = -3; $0.hindLX = -3
        $0.frontZ = 4.8; $0.hindZ = 10; $0.plant = 1
        $0.tailBase = -7; $0.tailWrap = 1; $0.tailSway = 2; $0.eyes = -1
    }

    static let sleep = make {
        $0.hipX = -12; $0.hipY = 12; $0.chestX = 11; $0.chestY = 11.5; $0.arch = 0; $0.curl = 11
        $0.headX = 9; $0.headY = 15.5; $0.headZ = 17; $0.tilt = 9
        $0.frontRX = 3; $0.frontLX = 5; $0.hindRX = -3; $0.hindLX = -5
        $0.frontZ = 2; $0.hindZ = 3; $0.feetZ = 9; $0.plant = 1
        $0.tailBase = -6; $0.tailWrap = 1; $0.tailSway = 0.5; $0.eyes = 0
    }

    static let crouch = make {
        $0.hipX = -14; $0.hipY = 22; $0.chestX = 8; $0.chestY = 15.5; $0.arch = 2
        $0.headX = 20; $0.headY = 25
        $0.frontRX = 19; $0.frontLX = 16; $0.hindRX = -9; $0.hindLX = -11; $0.hindZ = 8.5; $0.plant = 0.5
        $0.tailAngle = 175; $0.tailCurl = -4; $0.tailSway = 14; $0.earsBack = 0.25
    }

    static let leap = make {
        $0.hipX = -15; $0.hipY = 29; $0.chestX = 10; $0.chestY = 35; $0.arch = 0
        $0.headX = 23; $0.headY = 48; $0.nod = 4
        $0.frontRX = 29; $0.frontRY = 24; $0.frontLX = 26; $0.frontLY = 20
        $0.hindRX = -33; $0.hindRY = 12; $0.hindLX = -30; $0.hindLY = 9
        $0.tailAngle = 165; $0.tailCurl = 3; $0.tailSway = 3; $0.earsBack = 0.25
    }

    static let stretch = make {
        $0.hipX = -14; $0.hipY = 31; $0.chestX = 9; $0.chestY = 16; $0.arch = -2
        $0.headX = 21; $0.headY = 27; $0.nod = 8
        $0.frontRX = 28; $0.frontLX = 25
        $0.tailAngle = 115; $0.tailCurl = -9; $0.tailSway = 4; $0.eyes = 0; $0.mouth = 0.8; $0.earsBack = 0.45
    }

    static let skid = make {
        $0.hipX = -12; $0.hipY = 21; $0.chestX = 8; $0.chestY = 29; $0.arch = 3
        $0.headX = 16; $0.headY = 47; $0.nod = 6
        $0.frontRX = 22; $0.frontLX = 18; $0.hindRX = -2; $0.hindLX = 2; $0.hindZ = 9; $0.plant = 0.7
        $0.tailAngle = 125; $0.tailCurl = 4; $0.tailSway = 10; $0.earsBack = 0.6
    }
}

/// Everything needed to draw one frame.
/// Yaw is the heading on screen: 0 = right, π/2 = away from the viewer,
/// -π/2 = towards the viewer.
struct Figure {
    var pose = Pose.sit
    var yaw = -0.85, headYaw = -1.15, headPitch = 0.0
    var gaze = CGVector.zero      // where the pupils point, screen directions
    var nearSide = 1.0            // which side (z) the tail and resting head go to
    var bend = 0.0                // -1...1, the spine curving into a turn
    var height = 0.0, time = 0.0
}

/// Three axes and an origin, already in view space: x right, y up, z towards the viewer.
struct Frame {
    var o: Vec, f: Vec, u: Vec, r: Vec

    /// The screen is treated as a floor seen from slightly above.
    static let cameraTilt = 17.0 * .pi / 180
    static func view(_ right: Double, _ up: Double, _ near: Double) -> Vec {
        let s = sin(cameraTilt), c = cos(cameraTilt)
        return Vec(right, up * c - near * s, near * c + up * s)
    }

    init(yaw: Double, pitch: Double = 0, roll: Double = 0, origin: Vec = .zero) {
        let f0 = Frame.view(cos(yaw), 0, -sin(yaw)), u0 = Frame.view(0, 1, 0), r0 = Frame.view(sin(yaw), 0, cos(yaw))
        f = f0 * cos(pitch) + u0 * sin(pitch)
        let u1 = u0 * cos(pitch) - f0 * sin(pitch)
        u = u1 * cos(roll) + r0 * sin(roll)
        r = r0 * cos(roll) - u1 * sin(roll)
        o = origin
    }

    func point(_ x: Double, _ y: Double, _ z: Double) -> Vec { o + direction(x, y, z) }
    func direction(_ x: Double, _ y: Double, _ z: Double) -> Vec { f * x + u * y + r * z }
}

/// Wraps an angle to -π...π.
func wrapped(_ a: Double) -> Double { atan2(sin(a), cos(a)) }
