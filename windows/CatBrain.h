// Decides what the cat does and moves it. Knows nothing about windows.
// A twin of mac/Sources/CatBrain.swift: change behaviour in both.
#pragma once
#include <random>
#include "Pose.h"

enum class Sound { meow, mew, trill, yawn, land };
constexpr int soundCount = 5;

/// How long the mouth stays open for it, in seconds.
inline double mouthTime(Sound s) { return s == Sound::meow ? 0.62 : s == Sound::mew ? 0.30 : 0; }

inline double randomIn(double lo, double hi) {
    static std::mt19937_64 engine{std::random_device{}()};
    return std::uniform_real_distribution<double>(lo, hi)(engine);
}

enum class CatState { sit, alert, follow, ignore, groom, yawn, loaf, sleep, stretch, crouch, pounce, petted, zoomies };

/// Positions are in screen coordinates with y pointing up. `pos` is the point on
/// the ground between the cat's paws.
class CatBrain {
public:
    CatState state = CatState::sit;
    Point pos;
    Figure figure;
    double time = 0;
    std::vector<Particle> particles;
    double energy = 0.8;

    double scale = 0.8, speed = 1;
    bool staying = false;
    /// Sounds made since the last frame; the app plays and clears them.
    std::vector<Sound> sounds;
    bool isPurring() const { return state == CatState::petted && stateTime > 0.4; }

    CatBrain(Point at, Point mouse) : pos(at), lastMouse(mouse) {}

    /// Frames per second worth drawing right now.
    double frameRate() const {
        switch (state) {
        // Only breathing and a drifting Z.
        case CatState::sleep: return 20;
        // Full speed until it has settled and the cursor is still; then just the tail moves.
        case CatState::loaf: case CatState::sit: case CatState::ignore:
            return idle < 1.5 || stateTime < 1 || speaking > 0 || turning ? 60 : 30;
        default: return 60;
        }
    }

    void update(double dt, Point mouse, const Rect &screen) {
        time += dt;
        stateTime += dt;
        pounceCooldown -= dt;
        petGrace -= dt;
        quiet -= dt;
        speaking -= dt;
        trackMouse(mouse, dt);

        const Vec skull = Frame(figure.yaw).point(base.headX, base.headY, 0);
        const Point head{pos.x + skull.x * scale, pos.y + skull.y * scale};
        const Point toMouse{mouse.x - pos.x, mouse.y - pos.y};
        if (std::abs(toMouse.x) > 30 * scale) side = toMouse.x > 0 ? 1 : -1;
        const Point target = clamp({mouse.x - side * 64 * scale, mouse.y - 42 * scale}, screen);
        const double gap = std::hypot(target.x - pos.x, target.y - pos.y);
        const double bodyDistance = std::hypot(mouse.x - pos.x, mouse.y - (pos.y + 34 * scale));
        // Hold still while the cursor is on the cat, so it can be petted.
        const bool wantsToFollow = !staying && gap > 75 * scale && bodyDistance > 55 * scale;
        const bool rubbing = bodyDistance < 48 * scale && reversals() >= 2;
        if (rubbing) petGrace = 1.2;

        bool moving = false;
        skidding = false;

        switch (state) {
        case CatState::sit: case CatState::groom: case CatState::yawn: case CatState::loaf:
            if (rubbing) enter(CatState::petted);
            else if (wantsToPounce(bodyDistance)) enter(CatState::crouch, randomIn(0.7, 1.2));
            else if (wantsToFollow) enter(CatState::alert, randomIn(0.12, 0.4));
            else if (stateTime > stateLength) nextIdleAct();
            break;

        case CatState::alert:
            if (rubbing) enter(CatState::petted);
            else if (wantsToPounce(bodyDistance)) enter(CatState::crouch, randomIn(0.7, 1.2));
            else if (stateTime > stateLength) {
                if (gap < 600 && energy < 0.95 && randomIn(0, 1) < 0.1) enter(CatState::ignore, randomIn(1.5, 3.5));
                else enter(CatState::follow);
            }
            break;

        case CatState::ignore:
            if (rubbing) enter(CatState::petted);
            else if (stateTime > stateLength) { if (wantsToFollow) enter(CatState::follow); else settle(); }
            break;

        case CatState::follow: {
            moving = true;
            steer(target, gap, 950, dt);
            const double v = std::hypot(vel.x, vel.y);
            if (staying || (gap < 9 && v < 45)) settle();
            else if (v < 200 && wantsToPounce(bodyDistance)) enter(CatState::crouch, randomIn(0.6, 1.0));
            break;
        }

        case CatState::sleep:
            if (rubbing && stateTime > 1) enter(CatState::petted);
            else if (wantsToFollow) enter(CatState::stretch, 1.1);
            break;

        case CatState::stretch:
            if (stateTime > stateLength) {
                say(Sound::meow, 0.7);
                if (wantsToFollow) enter(CatState::follow); else settle();
            }
            break;

        case CatState::crouch:
            if (bodyDistance > 420 * scale) enter(CatState::follow);
            else if (stateTime > stateLength) {
                leapFrom = pos;
                leapTo = clamp({mouse.x - side * 34 * scale, mouse.y - 12 * scale}, screen);
                enter(CatState::pounce, 0.42);
            }
            break;

        case CatState::pounce: {
            const double u = std::min(1.0, stateTime / stateLength);
            pos.x = leapFrom.x + (leapTo.x - leapFrom.x) * u;
            pos.y = leapFrom.y + (leapTo.y - leapFrom.y) * u;
            figure.height = 4 * 34 * u * (1 - u);
            if (u >= 1) {
                figure.height = 0;
                pounceCooldown = randomIn(4, 9);
                sounds.push_back(Sound::land);
                settle();
            }
            break;
        }

        case CatState::petted:
            if (petGrace < 0) settle();
            break;

        case CatState::zoomies: {
            moving = true;
            const double d = std::hypot(zoomTarget.x - pos.x, zoomTarget.y - pos.y);
            steer(zoomTarget, d, 850, dt);
            if (d < 70) zoomTarget = randomPoint(screen);
            if (stateTime > stateLength || staying) { if (staying) settle(); else enter(CatState::follow); }
            break;
        }
        }

        if (!moving) {
            const double k = std::exp(-dt * 12);
            vel.x *= k; vel.y *= k;
        }

        const double v = std::hypot(vel.x, vel.y);
        energy = clampTo(energy + dt * (state == CatState::sleep ? 0.02 : v > 300 ? -0.02 : 0.001), 0, 1);

        updateYaw(toMouse, moving, dt);
        updateHead(head, mouse, moving, dt);
        updatePose(moving, v, dt);
        updateParticles(dt);
    }

    /// Starts in a given state, for previews.
    void poseAs(CatState s, double yaw) {
        figure.yaw = yaw;
        restYaw = yaw;
        enter(s, 60);
    }

private:
    Pose base = poses::sit();
    Point vel;
    double side = 1;
    double restYaw = -0.85, headTurn = -0.3, turnSpeed = 0;
    bool turning = false;
    bool hasHeading = false;
    double heading = 0;                      // where the cat is trying to go
    double turnWay = 0;                      // side chosen for an about-turn, kept until it is done
    bool groomRight = true;
    static constexpr double washCycle = 2.6; // seconds
    double quiet = 6;                        // seconds until the cat may speak again
    double speaking = 0, speech = 1;
    double stateTime = 0, stateLength = 5;
    double stride = 0, gait = 0, run = 0;
    bool skidding = false;
    double blinkIn = 3;
    double idle = 0;
    Point lastMouse;
    struct Seen { double t; Point p; };
    std::vector<Seen> trail;
    double pounceCooldown = 0, petGrace = 0, particleIn = 0;
    Point leapFrom, leapTo, zoomTarget;

    // Decisions

    void enter(CatState s, double seconds = 0) {
        state = s;
        stateTime = 0;
        stateLength = seconds;
        if (s == CatState::groom) groomRight = std::cos(figure.yaw) > 0;
        switch (s) {
        case CatState::alert: say(Sound(std::min(2, int(randomIn(0, 3)))), 0.35); break;   // meow, mew or trill
        case CatState::petted: say(randomIn(0, 1) < 0.5 ? Sound::trill : Sound::mew, 0.6); break;
        case CatState::yawn: say(Sound::yawn, 0.7); break;
        case CatState::zoomies: say(Sound::trill, 0.8); break;
        default: break;
        }
    }

    /// Speaks if it hasn't lately, so it stays charming rather than noisy.
    void say(Sound sound, double chance) {
        if (quiet >= 0 || randomIn(0, 1) >= chance) return;
        sounds.push_back(sound);
        quiet = randomIn(14, 30);
        speech = std::max(0.1, mouthTime(sound));
        speaking = mouthTime(sound);
    }

    void settle() { enter(CatState::sit, randomIn(3, 7)); }

    void nextIdleAct() {
        const bool tired = energy < 0.25;
        if (idle > (tired ? 12 : 45)) { enter(CatState::sleep); return; }
        if (idle > 20) { enter(CatState::loaf, randomIn(12, 22)); return; }
        const double roll = randomIn(0, 1);
        if (state != CatState::sit) settle();
        else if (roll < 0.4) enter(CatState::groom, washCycle * std::round(randomIn(2, 3)));
        else if (roll < 0.6) enter(CatState::yawn, 1.5);
        else if (roll < 0.63 && energy > 0.7 && !staying) {
            zoomTarget = pos;
            enter(CatState::zoomies, randomIn(2.5, 4));
        } else {
            // Asking for attention, but not once you have clearly left it alone.
            if (idle < 30) say(randomIn(0, 1) < 0.7 ? Sound::meow : Sound::mew, 0.6);
            settle();
        }
    }

    bool wantsToPounce(double distance) const {
        return !staying && pounceCooldown < 0 && energy > 0.15
            && distance > 55 * scale && distance < 260 * scale && reversals() >= 4;
    }

    // Senses

    void trackMouse(Point mouse, double dt) {
        idle = std::hypot(mouse.x - lastMouse.x, mouse.y - lastMouse.y) > 1 ? 0 : idle + dt;
        lastMouse = mouse;
        trail.push_back({time, mouse});
        const double old = time - 1.1;
        trail.erase(std::remove_if(trail.begin(), trail.end(), [&](const Seen &s) { return s.t < old; }), trail.end());
    }

    /// How often the cursor changed direction recently, if it stayed in a small area.
    int reversals() const {
        if (trail.empty()) return 0;
        int count = 0;
        double widest = 0;
        for (double Point::*axis : {&Point::x, &Point::y}) {
            const double first = trail.front().p.*axis;
            double lo = first, hi = first, anchor = first, direction = 0;
            int turns = 0;
            for (auto &s : trail) {
                const double at = s.p.*axis, d = at - anchor;
                lo = std::min(lo, at);
                hi = std::max(hi, at);
                if (d * direction > 0) anchor = at;
                else if (std::abs(d) > 5) {
                    if (direction != 0) turns++;
                    direction = d > 0 ? 1 : -1;
                    anchor = at;
                }
            }
            count = std::max(count, turns);
            widest = std::max(widest, hi - lo);
        }
        return widest < 170 ? count : 0;
    }

    // Movement

    void steer(Point target, double gap, double top, double dt) {
        if (gap <= 0.01) return;
        const double course = std::atan2(target.y - pos.y, target.x - pos.x);
        if (gap > 10 * scale) { heading = course; hasHeading = true; }
        // Turn first, then go: no pace until the cat faces roughly the right way.
        const double facing = gap > 10 * scale ? std::max(0.0, std::cos(wrapped(course - figure.yaw))) : 1;
        const double want = std::min(top * speed, gap * 3.2) * facing;
        const Point desired{(target.x - pos.x) / gap * want, (target.y - pos.y) / gap * want};
        const Point change{desired.x - vel.x, desired.y - vel.y};
        const double size = std::hypot(change.x, change.y);
        // Limited grip is what makes the cat overshoot after a sprint.
        const double limit = 1900 * speed * dt, k = size > limit ? limit / size : 1;
        vel.x += change.x * k;
        vel.y += change.y * k;
        pos.x += vel.x * dt;
        pos.y += vel.y * dt;
        skidding = std::hypot(vel.x, vel.y) > 220 && desired.x * vel.x + desired.y * vel.y < 0;
    }

    Point clamp(Point p, const Rect &r) const {
        return {std::min(std::max(p.x, r.minX + 45 * scale), r.maxX - 45 * scale),
                std::min(std::max(p.y, r.minY + 4), r.maxY - 90 * scale)};
    }

    Point randomPoint(const Rect &r) const {
        const double x = pos.x + randomIn(-450, 450), y = pos.y + randomIn(-220, 220);
        return clamp({x, y}, r);
    }

    // Animation

    /// Turns the whole body. The renderer draws whatever angle results.
    void updateYaw(Point toMouse, bool moving, double dt) {
        double goal = figure.yaw;
        if (moving) {
            if (!skidding && hasHeading) goal = heading;
        } else {
            // At rest the cat sits at an angle to the viewer, on the cursor's side.
            const double lean = clampTo(toMouse.x / (80 * scale), -1, 1), front = -pi / 2 + lean * 0.95;
            switch (state) {
            case CatState::crouch: goal = std::atan2(toMouse.y, toMouse.x); break;
            case CatState::pounce: goal = std::atan2(leapTo.y - leapFrom.y, leapTo.x - leapFrom.x); break;
            case CatState::ignore: goal = side > 0 ? 2.0 : 1.14; break;              // back turned on you
            case CatState::sleep: case CatState::loaf: goal = std::cos(restYaw) >= 0 ? -0.4 : pi + 0.4; break;
            case CatState::stretch: goal = std::cos(restYaw) >= 0 ? -0.35 : pi + 0.35; break;
            default:
                // Shuffle round only when the cursor has clearly changed side.
                if (std::abs(wrapped(front - restYaw)) > 0.6) restYaw = front;
                goal = restYaw;
            }
        }
        if (moving || state == CatState::crouch) restYaw = -pi / 2 + (std::cos(figure.yaw) >= 0 ? 0.75 : -0.75);

        double diff = wrapped(goal - figure.yaw);
        // Left and right are nearly equal in an about-turn, so choose once and stick to it.
        // Going sideways, choose the way round the front, where the face stays visible.
        if (std::abs(diff) > 2.4) {
            if (turnWay == 0) {
                const bool roundTheBack = std::sin(figure.yaw + diff / 2) > 0;
                turnWay = (diff > 0) != (roundTheBack && std::abs(std::cos(goal)) > 0.7) ? 1 : -1;
            }
            if (diff * turnWay < 0) diff += turnWay * 2 * pi;
        } else turnWay = 0;
        const double top = (moving || state == CatState::pounce ? 12.0 : 6.5) * dt;
        const double step = clampTo(diff * (1 - std::exp(-dt * 13)), -top, top);
        figure.yaw = wrapped(figure.yaw + step);
        turnSpeed = std::abs(step) / dt;
        figure.bend += (clampTo(step / dt / 5, -1, 1) - figure.bend) * (1 - std::exp(-dt * 9));
        turning = !moving && std::abs(diff) > (turning ? 0.35 : 1.0);

        const double nearest = std::cos(figure.yaw) >= 0 ? 1 : -1;
        figure.nearSide += (nearest - figure.nearSide) * (1 - std::exp(-dt * 9));
    }

    void updateHead(Point head, Point mouse, bool moving, double dt) {
        const Point d{(mouse.x - head.x) / scale, (mouse.y - head.y) / scale};
        const double distance = std::hypot(d.x, d.y);
        // The cursor hovers a little in front of the screen, so a nearby one gets a look at you.
        const double depth = std::max(90.0, distance * 0.55);
        double turn = wrapped(std::atan2(-depth, d.x) - figure.yaw);
        double pitch = clampTo(std::atan2(d.y, std::hypot(d.x, depth)), -0.4, 0.55);
        Point gaze{d.x / std::max(60.0, distance), d.y / std::max(60.0, distance)};

        switch (state) {
        case CatState::sleep: turn = figure.nearSide > 0 ? -1.7 : 1.7; pitch = -0.1; gaze = {}; break;
        case CatState::groom: turn = groomRight ? -0.2 : 0.2; pitch = -0.1; gaze = {}; break;
        case CatState::yawn: case CatState::petted: turn *= 0.6; pitch = 0.1; gaze = {}; break;
        case CatState::stretch: turn *= 0.4; pitch = 0; gaze = {}; break;
        case CatState::ignore: turn = side > 0 ? 0.5 : -0.5; pitch = 0.15; gaze = {}; break;
        default: break;
        }
        const double limit = moving ? 0.7 : state == CatState::sleep ? 1.7 : 1.25;
        // Walking away from the viewer, looking back would need an owl's neck.
        const double away = clampTo((2.3 - std::abs(turn)) / 0.7, 0, 1);
        turn = clampTo(turn, -limit, limit) * (state == CatState::ignore || state == CatState::sleep ? 1 : away);

        const double k = 1 - std::exp(-dt * (state == CatState::sleep ? 4 : 10));
        headTurn += (turn - headTurn) * k;
        figure.headYaw = figure.yaw + headTurn;
        figure.headPitch += (pitch - figure.headPitch) * k;
        figure.gaze.x += (gaze.x - figure.gaze.x) * k;
        figure.gaze.y += (gaze.y - figure.gaze.y) * k;
    }

    void updatePose(bool moving, double v, double dt) {
        Pose goal;
        double rate = 11;
        switch (state) {
        case CatState::sit: case CatState::ignore:
            goal = poses::sit();
            // Now and then, a curious tilt of the head.
            if (state == CatState::sit) goal.tilt = 12 * std::max(0.0, std::sin(time * 0.55) - 0.6) / 0.4 * (std::sin(time * 0.21) > 0 ? 1 : -1);
            break;
        case CatState::alert: goal = poses::sit(); goal.headY += 2; goal.tilt = side * 11; break;
        case CatState::follow: case CatState::zoomies:
            goal = skidding ? poses::skid() : poses::stand();
            rate = skidding ? 20 : 14;
            break;
        case CatState::groom: {
            // Wash like a real cat: a few licks of the paw, then wipe it down over the cheek.
            goal = poses::sit();
            const double cycle = std::fmod(stateTime / washCycle, 1.0), toward = groomRight ? 1 : -1;
            const double lick = cycle < 0.5 ? std::sin(stateTime * 19) : 0;
            goal.wipe = cycle < 0.5 ? 0 : std::sin((cycle - 0.5) * 2 * pi);
            if (groomRight) goal.washR = 1; else goal.washL = 1;
            goal.headX = 6; goal.headY = 45 - 2 * goal.wipe;
            goal.nod = -6 + 7 * lick - 8 * goal.wipe;
            goal.tilt = toward * (4 + 15 * goal.wipe);
            goal.tongue = std::max(0.0, 1.5 * lick);
            goal.eyes = 0;
            rate = 14;
            break;
        }
        case CatState::yawn: {
            goal = poses::sit();
            const double open = std::sin(std::min(1.0, stateTime / 1.5) * pi);
            goal.mouth = open; goal.eyes = 1 - open;
            goal.nod = 16 * open; goal.earsBack = 0.7 * open;
            break;
        }
        case CatState::loaf: goal = poses::loaf(); goal.eyes = std::sin(time * 0.9) > -0.3 ? -1 : 1; rate = 5; break;   // slow, contented blinks
        case CatState::sleep: goal = poses::sleep(); rate = 3.5; break;
        case CatState::stretch: goal = poses::stretch(); rate = 8; break;
        case CatState::crouch:
            goal = poses::crouch();
            if (stateTime > 0.3) {
                const double wiggle = std::sin(stateTime * 26);
                goal.hipX += wiggle * 2; goal.tilt = wiggle * 3;
            }
            rate = 16;
            break;
        case CatState::pounce: goal = poses::leap(); rate = 24; break;
        case CatState::petted:
            goal = poses::sit();
            goal.eyes = -1; goal.tilt = std::sin(time * 4) * 9; goal.nod = 6; goal.headY += 2;
            break;
        }
        // To turn right round, a sitting cat gets up and steps.
        if (turning && (state == CatState::sit || state == CatState::alert || state == CatState::ignore)) { goal = poses::stand(); goal.headX = 17; }
        base.ease(goal, 1 - std::exp(-dt * rate));

        // Gait, driven by distance covered so the paws don't slide at walking pace.
        const double ease = 1 - std::exp(-dt * 10);
        const double walking = moving && !skidding ? std::min(1.0, v / 60) : 0;
        const double shuffling = moving || state == CatState::pounce ? 0 : std::min(0.45, turnSpeed / 7);
        gait += (std::max(walking, shuffling) - gait) * ease;
        run += ((v > 330 ? 1 : 0) - run) * ease;
        const double reach = 7 + 6 * run;
        stride += std::max(std::min(2 * pi * v / (4 * reach * scale), 23.0), shuffling * 30) * dt;

        Pose pose = base;
        auto step = [&](double Pose::*x, double Pose::*y, double offset) {
            pose.*x += std::cos(stride + offset) * reach * gait;
            pose.*y += std::max(0.0, -std::sin(stride + offset)) * (6 + 5 * run) * gait;
        };
        // Trot moves diagonal pairs together; a gallop moves front and hind pairs.
        step(&Pose::frontRX, &Pose::frontRY, 0);
        step(&Pose::frontLX, &Pose::frontLY, pi - (pi - 0.6) * run);
        step(&Pose::hindRX, &Pose::hindRY, pi);
        step(&Pose::hindLX, &Pose::hindLY, (pi + 0.6) * run);
        // At a gallop the feet land further apart, front to back.
        pose.frontRX += 3 * run * gait; pose.frontLX += 3 * run * gait;
        pose.hindRX -= 2 * run * gait; pose.hindLX -= 2 * run * gait;
        const double bob = std::sin(stride * 2) * 1.2 * (1 - run) * gait;
        const double rock = std::sin(stride) * 4 * run * gait;
        pose.hipY += bob - rock;
        pose.chestY += bob + rock;
        pose.headY += bob * 0.6 + rock * 0.6 - 5 * run;
        pose.headX += 4 * run;
        pose.tailAngle += 28 * run;

        // Breathing, and blinking.
        const bool asleep = state == CatState::sleep;
        const double breath = std::sin(time * (asleep ? 1.7 : 2.6)) * (asleep ? 1.1 : 0.5) * (1 - gait);
        pose.hipY += breath;
        pose.chestY += breath;
        blinkIn -= dt;
        if (blinkIn < 0) blinkIn = randomIn(2, 6);
        if (blinkIn < 0.13) pose.eyes = std::min(0.0, pose.eyes);
        if (speaking > 0) pose.mouth = std::max(pose.mouth, 0.75 * std::sin(pi * (1 - speaking / speech)));
        figure.pose = pose;
        figure.time = time;
    }

    void updateParticles(double dt) {
        for (auto &p : particles) p.age += dt;
        particles.erase(std::remove_if(particles.begin(), particles.end(), [](const Particle &p) { return p.age > Particle::life; }), particles.end());
        particleIn -= dt;
        if (particleIn >= 0) return;
        const Pose &p = figure.pose;
        const Vec head = Frame(figure.yaw).point(p.headX, p.headY, p.headZ * figure.nearSide);
        if (state == CatState::sleep && stateTime > 2) {
            particleIn = 1.5;
            particles.push_back({false, head.x + 12, head.y + 24, 0, 10});
        } else if (state == CatState::petted) {
            particleIn = 0.55;
            const double x = head.x + randomIn(-16, 16), drift = randomIn(-6, 6);
            particles.push_back({true, x, head.y + 24, 0, drift});
        }
    }
};
