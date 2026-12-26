// Poses, coats and small maths. A twin of mac/Sources/Pose.swift and Coat.swift:
// keep the numbers the same in both.
#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <string>
#include <vector>

constexpr double pi = 3.14159265358979323846;

struct Vec { double x = 0, y = 0, z = 0; };
inline Vec operator+(Vec a, Vec b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
inline Vec operator-(Vec a, Vec b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
inline Vec operator*(Vec a, double k) { return {a.x * k, a.y * k, a.z * k}; }
inline Vec operator/(Vec a, double k) { return {a.x / k, a.y / k, a.z / k}; }
inline double dot(Vec a, Vec b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline double length(Vec a) { return std::sqrt(dot(a, a)); }
inline Vec unit(Vec a) { return a / std::max(1e-6, length(a)); }

struct Point { double x = 0, y = 0; };
struct Rect { double minX, minY, maxX, maxY; };

inline double clampTo(double v, double lo, double hi) { return std::min(hi, std::max(lo, v)); }
/// Wraps an angle to -pi...pi.
inline double wrapped(double a) { return std::atan2(std::sin(a), std::cos(a)); }

/// One skeleton configuration in model space: x forward, y up, z to the cat's
/// right. Paws rest on y = 0. Every state is a target pose the cat eases towards.
struct Pose {
    double hipX = -16, hipY = 29, chestX = 9, chestY = 29.5;
    double headX = 20, headY = 46, headZ = 0;
    double arch = 1;                            // how far the back bows out
    double curl = 0;                            // sideways curl of the spine
    double nod = 0, tilt = 0;                   // degrees
    double frontRX = 12, frontRY = 0, frontLX = 12, frontLY = 0;
    double hindRX = -17, hindRY = 0, hindLX = -17, hindLY = 0;
    double frontZ = 5.6, hindZ = 6.8;           // distance of the paws from the midline
    double feetZ = 0;                           // shifts all paws to one side
    double plant = 0;                           // 0 = up on the toes, 1 = hind foot flat
    double tailBase = 4;                        // height relative to the hip
    double tailAngle = 135, tailCurl = -5;      // degrees: direction at the base, bend per segment
    double tailWrap = 0;                        // 1 = lying on the ground, curled round the body
    double tailSway = 6;
    double washR = 0, washL = 0;                // 1 = that front paw is up at the face
    double wipe = 0;                            // where it is: 0 = at the mouth, 1 = up on the cheek
    double tongue = 0;
    double eyes = 1;                            // 1 = open, 0 = asleep, -1 = happily shut
    double mouth = 0, earsBack = 0;

    void ease(const Pose &target, double amount) {
        // Every member is a double, so the pose can be walked as an array.
        auto *a = reinterpret_cast<double *>(this);
        auto *b = reinterpret_cast<const double *>(&target);
        for (size_t i = 0; i < sizeof(Pose) / sizeof(double); i++) a[i] += (b[i] - a[i]) * amount;
    }
};

namespace poses {
inline Pose stand() { return {}; }

/// Upright on the haunches, hind feet flat, front legs straight down from the shoulder.
inline Pose sit() {
    Pose p;
    p.hipX = -11; p.hipY = 12.5; p.chestX = 1; p.chestY = 30; p.arch = 2.5;
    p.headX = 6; p.headY = 49;
    p.frontRX = 13; p.frontLX = 13; p.hindRX = 1; p.hindLX = 1;
    p.frontZ = 4.8; p.hindZ = 12; p.plant = 1;
    p.tailBase = -6; p.tailWrap = 1; p.tailSway = 5;
    return p;
}
inline Pose loaf() {
    Pose p;
    p.hipX = -13; p.hipY = 13; p.chestX = 7; p.chestY = 13.5; p.arch = 2.5;
    p.headX = 13; p.headY = 29;
    p.frontRX = 15; p.frontLX = 15; p.hindRX = -3; p.hindLX = -3;
    p.frontZ = 4.8; p.hindZ = 10; p.plant = 1;
    p.tailBase = -7; p.tailWrap = 1; p.tailSway = 2; p.eyes = -1;
    return p;
}
inline Pose sleep() {
    Pose p;
    p.hipX = -12; p.hipY = 12; p.chestX = 11; p.chestY = 11.5; p.arch = 0; p.curl = 11;
    p.headX = 9; p.headY = 15.5; p.headZ = 17; p.tilt = 9;
    p.frontRX = 3; p.frontLX = 5; p.hindRX = -3; p.hindLX = -5;
    p.frontZ = 2; p.hindZ = 3; p.feetZ = 9; p.plant = 1;
    p.tailBase = -6; p.tailWrap = 1; p.tailSway = 0.5; p.eyes = 0;
    return p;
}
inline Pose crouch() {
    Pose p;
    p.hipX = -14; p.hipY = 22; p.chestX = 8; p.chestY = 15.5; p.arch = 2;
    p.headX = 20; p.headY = 25;
    p.frontRX = 19; p.frontLX = 16; p.hindRX = -9; p.hindLX = -11; p.hindZ = 8.5; p.plant = 0.5;
    p.tailAngle = 175; p.tailCurl = -4; p.tailSway = 14; p.earsBack = 0.25;
    return p;
}
inline Pose leap() {
    Pose p;
    p.hipX = -15; p.hipY = 29; p.chestX = 10; p.chestY = 35; p.arch = 0;
    p.headX = 23; p.headY = 48; p.nod = 4;
    p.frontRX = 29; p.frontRY = 24; p.frontLX = 26; p.frontLY = 20;
    p.hindRX = -33; p.hindRY = 12; p.hindLX = -30; p.hindLY = 9;
    p.tailAngle = 165; p.tailCurl = 3; p.tailSway = 3; p.earsBack = 0.25;
    return p;
}
inline Pose stretch() {
    Pose p;
    p.hipX = -14; p.hipY = 31; p.chestX = 9; p.chestY = 16; p.arch = -2;
    p.headX = 21; p.headY = 27; p.nod = 8;
    p.frontRX = 28; p.frontLX = 25;
    p.tailAngle = 115; p.tailCurl = -9; p.tailSway = 4; p.eyes = 0; p.mouth = 0.8; p.earsBack = 0.45;
    return p;
}
inline Pose skid() {
    Pose p;
    p.hipX = -12; p.hipY = 21; p.chestX = 8; p.chestY = 29; p.arch = 3;
    p.headX = 16; p.headY = 47; p.nod = 6;
    p.frontRX = 22; p.frontLX = 18; p.hindRX = -2; p.hindLX = 2; p.hindZ = 9; p.plant = 0.7;
    p.tailAngle = 125; p.tailCurl = 4; p.tailSway = 10; p.earsBack = 0.6;
    return p;
}
}

/// Everything needed to draw one frame.
/// Yaw is the heading on screen: 0 = right, pi/2 = away from the viewer,
/// -pi/2 = towards the viewer.
struct Figure {
    Pose pose = poses::sit();
    double yaw = -0.85, headYaw = -1.15, headPitch = 0;
    Point gaze;                  // where the pupils point, screen directions
    double nearSide = 1;         // which side (z) the tail and resting head go to
    double bend = 0;             // -1...1, the spine curving into a turn
    double height = 0, time = 0;
};

struct Particle {
    bool heart;                  // otherwise a Z
    double x, y, age, drift;
    static constexpr double life = 1.8;
};

/// Three axes and an origin, already in view space: x right, y up, z towards the viewer.
struct Frame {
    Vec o, f, u, r;

    /// The screen is treated as a floor seen from slightly above.
    static Vec view(double right, double up, double near_) {
        const double tilt = 17.0 * pi / 180, s = std::sin(tilt), c = std::cos(tilt);
        return {right, up * c - near_ * s, near_ * c + up * s};
    }
    explicit Frame(double yaw, double pitch = 0, double roll = 0, Vec origin = {}) {
        Vec f0 = view(std::cos(yaw), 0, -std::sin(yaw)), u0 = view(0, 1, 0), r0 = view(std::sin(yaw), 0, std::cos(yaw));
        f = f0 * std::cos(pitch) + u0 * std::sin(pitch);
        Vec u1 = u0 * std::cos(pitch) - f0 * std::sin(pitch);
        u = u1 * std::cos(roll) + r0 * std::sin(roll);
        r = r0 * std::cos(roll) - u1 * std::sin(roll);
        o = origin;
    }
    Vec point(double x, double y, double z) const { return o + f * x + u * y + r * z; }
};

/// Numbers match the patterns in Cat.hlsl.
enum class Pattern { solid, tabby, tuxedo, calico, tortie, points };

struct Coat {
    const char *id;
    const wchar_t *name;
    Pattern pattern;
    uint32_t base;
    uint32_t mark;       // stripes, patches or points
    uint32_t light;      // muzzle, chest, belly and paws
    uint32_t eye;
    uint32_t nose;
    uint32_t dark = 0x2A2422;   // a calico's black patches

    static const std::vector<Coat> &all() {
        static const std::vector<Coat> coats = {
            {"orange", L"Orange Tabby", Pattern::tabby, 0xEBAF74, 0xCB7C3E, 0xFDF0DE, 0x9FB552, 0xD98C80},
            {"brown", L"Brown Tabby", Pattern::tabby, 0xAF9475, 0x54402F, 0xDCCBB2, 0xA9B24A, 0xB56B60},
            {"silver", L"Silver Tabby", Pattern::tabby, 0xB4B7BA, 0x46494E, 0xF0F0F0, 0x86B562, 0xC98078},
            {"black", L"Black", Pattern::solid, 0x2C2A2C, 0x2C2A2C, 0x2C2A2C, 0xD9A829, 0x2A2426},
            {"white", L"White", Pattern::solid, 0xF1EEE9, 0xF1EEE9, 0xF7F5F2, 0x6AA6CF, 0xE6A09A},
            {"tuxedo", L"Tuxedo", Pattern::tuxedo, 0x2A292B, 0x2A292B, 0xF3F1EE, 0xB4B845, 0xC98A84},
            {"grey", L"Blue-Grey", Pattern::solid, 0x7F8790, 0x7F8790, 0x8B939B, 0xCC8F2C, 0x555A62},
            {"calico", L"Calico", Pattern::calico, 0xF3EEE7, 0xCF8142, 0xF7F4F0, 0xB0A840, 0xE39C94},
            {"tortie", L"Tortoiseshell", Pattern::tortie, 0x2F2826, 0x9A6238, 0x2F2826, 0xCFA030, 0x5B4340},
            {"siamese", L"Siamese", Pattern::points, 0xE6D8C3, 0x45332A, 0xEEE4D4, 0x4B93D6, 0x3A2A24},
            {"cream", L"Cream", Pattern::solid, 0xE2CDAF, 0xE2CDAF, 0xF7EBD8, 0xC58A2F, 0xDC938A},
        };
        return coats;
    }
    static const Coat &named(const std::string &id) {
        for (auto &c : all()) if (id == c.id) return c;
        return all()[0];
    }
};
