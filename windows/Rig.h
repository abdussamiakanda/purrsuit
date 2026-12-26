// Turns a pose into joint positions for the shader. A twin of mac/Sources/Rig.swift.
// Field order must match `cbuffer` in Cat.hlsl; everything is float4.
#pragma once
#include <array>
#include "Pose.h"

struct Float4 { float x, y, z, w; };

class Rig {
public:
    std::vector<Float4> data;

    /// `ground`, `width` and `height` are in pixels, `zoom` is pixels per local unit.
    Rig(const Figure &fig, const std::vector<Particle> &particles, const Coat &coat, double zoom, Point ground, double width, double height) {
        const Pose &p = fig.pose;
        const double side = fig.nearSide;
        const Frame body(fig.yaw, 0, 0, Frame::view(0, fig.height, 0));
        auto at = [&](Vec m) { return body.point(m.x, m.y, m.z); };

        // Spine, in model space.
        Vec pelvis, ribs;
        trunk(fig, pelvis, ribs);
        const Vec skull{p.headX, p.headY, p.headZ * side - fig.bend * 7};
        const Vec along = unit(ribs - pelvis);
        const Vec loin = (pelvis + ribs) / 2 + Vec{-along.y, along.x, 0} * p.arch - Vec{0, 0, p.curl * 0.75 * side} + Vec{0, 0, fig.bend * 1.5};
        const Vec neck = ribs + (skull - ribs) * 0.5 + Vec{1, -1, 0};

        // Tipped up a little so the face meets the raised camera; level from behind, so the ears show.
        const double towards = 0.5 - 0.5 * std::sin(fig.headYaw);
        const Frame head(fig.headYaw, (fig.headPitch * 0.8 + (p.nod + 7) * pi / 180) * towards - 0.1 * (1 - towards), p.tilt * pi / 180, at(skull));
        const double headScale = 1.55;

        // A washing paw follows the face itself, so it stays on it however the head moves.
        auto face = [&](double x, double y, double z) {
            const Vec v = head.point(x * headScale, y * headScale, z * headScale) - body.o;
            return Vec{dot(v, body.f), dot(v, body.u), dot(v, body.r)};
        };
        std::vector<Vec> washing;
        for (double s : {1.0, -1.0}) {
            const Vec a = face(12.6, -9.6, 1.5 * s), b = face(13.0, -4.5, 8.0 * s), c = face(9.2, 2.5, 9.6 * s);
            const double k = p.wipe;
            washing.push_back(a * (1 - k) * (1 - k) + b * 2 * k * (1 - k) + c * k * k);
        }

        std::vector<Ball> joints = legs(p, side, pelvis, ribs, washing), tailView = tail(fig, pelvis);
        for (auto &j : joints) j.at = at(j.at);
        for (auto &j : tailView) j.at = at(j.at);

        // The screen half of the gaze, expressed along the head's own axes.
        const Vec gaze{fig.gaze.x, fig.gaze.y, 0};

        add({width, height, 1 / zoom}, fig.time);
        add({ground.x, ground.y, p.eyes}, clampTo(p.mouth, 0, 1));
        add(body.f, double(int(coat.pattern))); add(body.u, p.earsBack); add(body.r, p.tongue);
        add(head.f, dot(gaze, head.r)); add(head.u, dot(gaze, head.u)); add(head.r, 0);
        add(head.o, headScale);

        const std::vector<Ball> spine = {{at(pelvis), 11}, {at(loin), 12}, {at(ribs), 11.8}, {at(neck), 9.5}};
        const Ball headBall{head.o + head.u * 4 * headScale, 17.5 * headScale}, tailBall = bounds(tailView);
        std::vector<Ball> all = spine;
        all.insert(all.end(), joints.begin(), joints.end());
        all.insert(all.end(), tailView.begin(), tailView.end());
        all.push_back(headBall);
        const Ball whole = bounds(all);
        add(whole.at, whole.r + 14);   // room for the whiskers
        add(headBall.at, headBall.r); add(tailBall.at, tailBall.r);
        for (auto &j : spine) add(j.at, j.r);
        for (auto &j : joints) add(j.at, j.r);
        // Paws point forward, except a raised one, which carries on along the forearm.
        const double raise[4] = {p.washR, p.washL, 0, 0};
        Vec points[4];
        for (int i = 0; i < 4; i++) {
            const Vec arm = unit(joints[i * 4 + 3].at - joints[i * 4 + 2].at);
            points[i] = unit(body.f * (1 - raise[i]) + arm * raise[i]);
            add(points[i], raise[i]);
        }
        for (const Vec &f : points) {
            const Vec r = body.r;
            add(unit({r.y * f.z - r.z * f.y, r.z * f.x - r.x * f.z, r.x * f.y - r.y * f.x}), 0);
        }
        for (auto &j : tailView) add(j.at, j.r);
        for (int i = 0; i < 4; i++) {
            // The paw's pad reaches further than its joint.
            const Ball b = bounds({joints[i * 4], joints[i * 4 + 1], joints[i * 4 + 2], {joints[i * 4 + 3].at, 7}});
            add(b.at, b.r);
        }
        for (uint32_t c : {coat.base, coat.mark, coat.light, coat.dark, coat.eye, coat.nose}) {
            auto linear = [&](int shift) { return std::pow(((c >> shift) & 255) / 255.0, 2.2); };
            add({linear(16), linear(8), linear(0)}, 1);
        }
        for (double s : {1.0, -1.0}) {
            const double lines[3][2] = {{-4.0, 1.6}, {-4.9, -0.4}, {-5.8, -2.4}};
            for (auto &l : lines) {
                add(head.point(9.2 * headScale, l[0] * headScale, s * 3.6 * headScale), 0);
                add(head.point(5.5 * headScale, (l[0] + l[1]) * headScale, s * 16.5 * headScale), 0);
            }
        }
        for (size_t i = 0; i < 4; i++) {
            if (i >= particles.size()) { add({}, 0); continue; }
            const Particle &q = particles[particles.size() - 1 - i];
            const double k = q.age / Particle::life, alpha = std::min(1.0, std::min(k * 6, (1 - k) * 2.5));
            add({q.x + q.drift * k, q.y + 26 * k, 0.7 + 0.5 * k}, q.heart ? -alpha : alpha);
        }
    }

    /// The lowest any leg reaches; the floor is 0.
    static double lowestPoint(const Figure &fig) {
        Vec pelvis, ribs;
        trunk(fig, pelvis, ribs);
        double low = 1e9;
        for (auto &j : legs(fig.pose, fig.nearSide, pelvis, ribs, {})) low = std::min(low, j.at.y - j.r);
        return low;
    }

private:
    struct Ball { Vec at; double r; };

    void add(Vec v, double w) { data.push_back({float(v.x), float(v.y), float(v.z), float(w)}); }

    /// A turning cat bends into the turn; a sleeping one curls up.
    static void trunk(const Figure &fig, Vec &pelvis, Vec &ribs) {
        const Pose &p = fig.pose;
        pelvis = {p.hipX, p.hipY, p.curl * 0.35 * fig.nearSide - fig.bend * 3};
        ribs = {p.chestX, p.chestY, p.curl * 0.2 * fig.nearSide - fig.bend * 1.5};
    }

    /// Four legs of four joints each: front right, front left, hind right, hind left.
    static std::vector<Ball> legs(const Pose &p, double side, Vec pelvis, Vec ribs, const std::vector<Vec> &washing) {
        // Knees point forward, elbows and hocks back.
        std::vector<Ball> legs;
        for (double s : {1.0, -1.0}) {
            const Vec paw{s > 0 ? p.frontRX : p.frontLX, (s > 0 ? p.frontRY : p.frontLY) + 3.2, s * p.frontZ + p.feetZ * side};
            const double up = washing.empty() ? 0 : s > 0 ? p.washR : p.washL;
            const Vec shoulder = ribs + Vec{2.5, -3, s * 5.2} + Vec{2, 2.5, s} * up;
            Vec hand = paw, wrist = paw + Vec{-1.2, 4.8, 0};
            if (up > 0) {
                // Lifted: the wrist hangs below the paw and the elbow points at the ground.
                hand = paw * (1 - up) + washing[s > 0 ? 0 : 1] * up;
                const Vec below = hand + unit(shoulder + Vec{4, -9, 0} - hand) * 4.6;
                wrist = wrist * (1 - up) + below * up;
            }
            const Vec elbow = grounded(joint(shoulder, wrist, 10.5, 10.5, {-1 + 0.8 * up, -0.25 - 0.75 * up, s * (0.12 + 0.3 * up)}), 5.0);
            legs.insert(legs.end(), {{shoulder, 6.6}, {elbow, 5.0}, {grounded(wrist, 4.2), 4.2}, {hand, 3.6}});
        }
        for (double s : {1.0, -1.0}) {
            const Vec paw{s > 0 ? p.hindRX : p.hindLX, (s > 0 ? p.hindRY : p.hindLY) + 3.2, s * p.hindZ + p.feetZ * side};
            const Vec hip = pelvis + Vec{1.5, -0.5, s * 4.6};
            const Vec hock = paw + Vec{-4.5 - 4.5 * p.plant, 7 - 5.6 * p.plant, -s * 0.6};
            const Vec knee = joint(hip, hock, 11.5 - 3.5 * p.plant, 12 - 3 * p.plant, {1, 0.35 * p.plant, s * (0.3 + 0.2 * p.plant)});
            const double kneeR = 6.2 + 0.8 * p.plant;
            const size_t f = s > 0 ? 0 : 4;
            const std::vector<Ball> fore(legs.begin() + f, legs.begin() + f + 4);
            const Vec low = clear(grounded(knee, kneeR), kneeR, fore, s), mid = clear(hock, 3.8, fore, s), end = clear(paw, 3.6, fore, s);
            legs.insert(legs.end(), {{hip, 9.0 + p.plant}, {low, kneeR}, {mid, 3.8}, {end, 3.6}});
        }
        return legs;
    }

    /// Folded legs spread along the floor instead of poking through it.
    static Vec grounded(Vec q, double r) { return {q.x, std::max(q.y, r - 0.2), q.z}; }

    /// Moves a hind-leg joint outwards just enough to pass beside the foreleg.
    static Vec clear(Vec q, double r, const std::vector<Ball> &fore, double s) {
        double out = q.z * s;
        const Vec paw = fore[3].at;
        const Ball bones[3][2] = {{fore[1], fore[2]}, {fore[2], fore[3]}, {{paw + Vec{-1, 0, 0}, 4.6}, {paw + Vec{3, 0, 0}, 4.6}}};
        const bool isPaw = r < 3.7;
        const std::vector<double> shifts = isPaw ? std::vector<double>{-0.5, 1.2, 3.0} : std::vector<double>{0};
        for (double shift : shifts) {
            const Vec at = q + Vec{shift, 0, 0};
            const double radius = isPaw ? 4.6 : r;
            for (auto &b : bones) {
                for (int i = 0; i <= 6; i++) {
                    const double k = i / 6.0, reach = b[0].r + (b[1].r - b[0].r) * k + radius;
                    const Vec m = b[0].at + (b[1].at - b[0].at) * k;
                    const double flat = std::hypot(at.x - m.x, at.y - m.y);
                    if (flat < reach) out = std::max(out, m.z * s + std::sqrt(reach * reach - flat * flat));
                }
            }
        }
        return {q.x, q.y, out * s};
    }

    /// Where the middle joint of a two-bone limb goes.
    static Vec joint(Vec a, Vec b, double l1, double l2, Vec towards) {
        const Vec ab = b - a;
        const double d = std::max(0.5, length(ab));
        const Vec dir = ab / d;
        // Out of reach: spread the stretch over both bones.
        if (d >= l1 + l2 - 0.05) return a + ab * (l1 / (l1 + l2));
        const double x = clampTo((d * d + l1 * l1 - l2 * l2) / (2 * d), -l1, l1);
        const Vec bend = unit(towards - dir * dot(towards, dir));
        return a + dir * x + bend * std::sqrt(std::max(0.0, l1 * l1 - x * x));
    }

    static std::vector<Ball> tail(const Figure &fig, Vec pelvis) {
        const Pose &p = fig.pose;
        const int count = 10;
        Vec at = pelvis + Vec{-8, p.tailBase, 0};
        at.y = std::max(4.2, at.y);
        std::vector<Ball> points = {{at, 4.4}};
        for (int i = 0; i < count - 1; i++) {
            const double k = double(i) / (count - 1), sway = std::sin(fig.time * 2.4 - k * 3) * p.tailSway * k * 2;
            const double a = (p.tailAngle + p.tailCurl * i + sway * 0.6) * pi / 180;
            const Vec free{std::cos(a), std::sin(a), std::sin(sway * pi / 180) * 0.9};
            const double b = (150 - 21.0 * i + sway) * pi / 180;
            const Vec lying{std::cos(b), 0, std::sin(b) * fig.nearSide};
            at = at + unit(free * (1 - p.tailWrap) + lying * p.tailWrap) * 4.7;
            at.y = std::max(3.8, at.y);
            points.push_back({at, 4.4 - 0.7 * k});
        }
        return points;
    }

    static Ball bounds(const std::vector<Ball> &balls) {
        Vec centre;
        for (auto &b : balls) centre = centre + b.at;
        centre = centre / double(balls.size());
        double r = 0;
        for (auto &b : balls) r = std::max(r, length(b.at - centre) + b.r);
        return {centre, r};
    }
};
