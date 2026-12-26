/// The cat as a signed distance field, ray-marched per pixel. Compiled at launch,
/// since the offline Metal compiler only ships with Xcode. Twin: windows/Cat.hlsl.
/// All positions are in view space: x right, y up, z towards the viewer.
let catShader = """
#include <metal_stdlib>
using namespace metal;

struct Cat {
    float4 screen;      // width px, height px, units per px, time
    float4 ground;      // paws px x, y (from the bottom), eyes open, mouth open
    float4 bodyF, bodyU, bodyR;   // w: pattern, ears back, -
    float4 headF, headU, headR;   // w: gaze side, gaze up, -
    float4 head;        // centre, scale
    float4 bounds;      // sphere round everything
    float4 headBounds, tailBounds;
    float4 spine[4];    // pelvis, loin, ribs, neck; w: radius
    float4 leg[16];     // 4 x (root, middle, low, paw)
    float4 pawF[4], pawU[4];      // which way each paw points and its top; w: raised to the face
    float4 tail[10];
    float4 legBounds[4];
    float4 base, mark, light, dark, eye, nose;
    float4 whisker[12];
    float4 puff[4];     // x, y, scale, alpha (negative: heart)
};

// MARK: Noise

static float hash(float3 p) {
    p = fract(p * 0.3183099 + 0.1);
    p *= 17.0;
    return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}
/// The random lattice is worked out once, at launch, and then only looked up.
kernel void catNoise(texture3d<float, access::write> out [[texture(0)]], uint3 i [[thread_position_in_grid]]) {
    out.write(hash(float3((int3(i) + 32) % 64 - 32)), i);
}
typedef texture3d<float> Noise;
static float noise(Noise z, float3 x) {
    constexpr sampler smooth(filter::linear, address::repeat, coord::normalized);
    float3 i = floor(x), f = x - i;
    return z.sample(smooth, (i + f * f * (3 - 2 * f) + 0.5) / 64, level(0)).r;
}

// MARK: Shape

static float smin(float a, float b, float k) {
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}
/// Capsule whose radius changes along its length. y: position along it.
static float2 bone(float3 p, float4 a, float4 b) {
    float3 pa = p - a.xyz, ba = b.xyz - a.xyz;
    float h = saturate(dot(pa, ba) / max(dot(ba, ba), 1e-4));
    return float2(length(pa - ba * h) - mix(a.w, b.w, h), h);
}
static float ball(float3 p, float3 c, float r) { return length(p - c) - r; }

constant float3 eyeAt = float3(5.3, -0.7, 4.7);
constant float eyeR = 4.2;

static float3 toHead(float3 p, constant Cat &c) {
    float3 q = p - c.head.xyz;
    return float3(dot(q, c.headF.xyz), dot(q, c.headU.xyz), dot(q, c.headR.xyz)) / c.head.w;
}

/// x: distance, y: distance to the hollow inside.
static float2 earShape(float3 q, float back) {
    float3 base = float3(-1.6, 6.4, 6.7), tip = float3(-2.0 - 6 * back, 16.4 - 5 * back, 10.6 + 3 * back);
    float3 a = tip - base;
    float L = length(a); a /= L;
    float3 n = normalize(float3(0.86, 0, 0.5) - a * dot(float3(0.86, 0, 0.5), a)), w = cross(a, n);
    float3 e = q - base;
    float h = dot(e, a), x = dot(e, w), y = dot(e, n);
    float k = saturate(1 - h / L), r = 5.9 * pow(k, 0.72) + 0.2;
    float outer = (length(float2(x, y * 1.7)) - r) * 0.62;
    float inner = (length(float2(x, (y - 2.3) * 1.45)) - r * 0.84) * 0.66;
    outer = max(outer, max(h - L, -h - 2.0));
    return float2(max(outer, -inner), max(inner, 1.2 - h));
}

static float tongueShape(float3 q, float out) {
    float3 e = (q - float3(8.6 + 2.6 * out, -7.2 - 0.9 * out, 0)) / float3(2.6, 0.75, 1.55);
    return (length(e) - 1) * 0.75;
}

static float headShape(float3 q, constant Cat &c) {
    float mouth = c.ground.w;
    q.z = abs(q.z);
    float d = (length((q - float3(-1, 0.8, 0)) / float3(10.4, 9.9, 11.2)) - 1) * 9.9;
    d = smin(d, ball(q, float3(2.4, -4.0, 5.6), 5.7), 3.5);
    d = smin(d, bone(q, float4(3.5, 1.5, 0, 3.4), float4(9.0, -2.6, 0, 1.9)).x, 2.5);
    d = smin(d, ball(q, float3(8.3, -4.9, 1.7), 2.8), 1.6);
    d = smin(d, ball(q, float3(7.2, -7.0 - 2.2 * mouth, 0), 2.3), 1.6);
    d = smin(d, ball(q, float3(10.4, -3.0, 0), 1.0), 0.8);
    if (c.bodyR.w > 0.05) d = min(d, tongueShape(q, c.bodyR.w));
    d = smin(d, ball(q, eyeAt, eyeR), 0.7);
    return smin(d, earShape(q, c.bodyU.w).x, 1.6);
}

static float trunkShape(float3 p, constant Cat &c) {
    float d = bone(p, c.spine[0], c.spine[1]).x;
    d = smin(d, bone(p, c.spine[1], c.spine[2]).x, 3.0);
    return smin(d, bone(p, c.spine[2], c.spine[3]).x, 4.0);
}

// MARK: Tiles
// The window is drawn as small squares. Rays run straight into the screen, so a part
// whose outline is well away from a square can never matter there. The vertex stage
// lists the parts that can, drops empty squares, and narrows the depth to search.
// Bits: 0-3 legs, 4 head and neck, 5 trunk, 6-14 tail segments, 15 whiskers, hearts and Zs.

struct Tile {
    float4 pos [[position]];
    uint parts [[flat]];
    uint above [[flat]];    // parts that can darken the ground here
    float2 depth [[flat]];  // nearest and furthest z worth searching
};

static float flat2(float2 p, float4 a, float4 b) {
    float2 pa = p - a.xy, ba = b.xy - a.xy;
    float h = saturate(dot(pa, ba) / max(dot(ba, ba), 1e-4));
    return length(pa - ba * h) - max(a.w, b.w);
}

/// `slack` is the reach of the square. The other margins cover the widest blend a part takes part in, plus the fur.
static uint partsNear(float2 v, float slack, constant Cat &c, thread float2 &depth) {
    uint parts = 0;
    depth = float2(-1e3, 1e3);
    auto spans = [&](float4 b, float r) { depth = float2(max(depth.x, b.z + r), min(depth.y, b.z - r)); };
    for (int i = 0; i < 4; i++) {
        constant float4 *l = c.leg + i * 4;
        float d = min(flat2(v, l[0], l[1]) - (i < 2 ? 0.0 : 5.0), min(flat2(v, l[1], l[2]), min(flat2(v, l[2], l[3]), length(v - l[3].xy) - 7)));
        if (d < 5 + slack) { parts |= 1u << i; spans(c.legBounds[i], c.legBounds[i].w); }
    }
    if (min(length(v - c.headBounds.xy) - c.headBounds.w, flat2(v, c.spine[3], float4(c.head.xyz, c.spine[3].w))) < 5 + slack) {
        parts |= 16; spans(c.headBounds, c.headBounds.w); spans(c.spine[3], c.spine[3].w);
    }
    if (min(flat2(v, c.spine[0], c.spine[1]), min(flat2(v, c.spine[1], c.spine[2]), flat2(v, c.spine[2], c.spine[3]))) < 10 + slack) {
        parts |= 32;
        for (int i = 0; i < 4; i++) spans(c.spine[i], c.spine[i].w);
    }
    for (int i = 0; i < 9; i++) if (flat2(v, c.tail[i], c.tail[i + 1]) < 4 + slack) {
        parts |= 64u << i; spans(c.tail[i], 5); spans(c.tail[i + 1], 5);
    }
    depth += float2(3, -3);
    return parts;
}

static float3 groundAt(float2 v, constant Cat &c) { return float3(v, -v.y * c.bodyU.y / max(c.bodyU.z, 0.05)); }

/// Distance on the floor to the line below the body, and how high the body is.
static float2 underBody(float3 g, constant Cat &c) {
    float3 up = c.bodyU.xyz, a = c.spine[0].xyz, b = c.spine[2].xyz;
    float lift = max(0.0, min(dot(a, up), dot(b, up)) - 30) / 45;
    a -= up * dot(a, up); b -= up * dot(b, up);
    float3 ba = b - a;
    return float2(length(g - a - ba * saturate(dot(g - a, ba) / max(dot(ba, ba), 1e-3))), lift);
}

vertex Tile catVertex(uint corner [[vertex_id]], uint index [[instance_id]], constant Cat &c [[buffer(0)]], constant float &side [[buffer(1)]]) {
    uint across = uint(ceil(c.screen.x / side));
    float2 low = float2(index % across, index / across) * side, high = min(low + side, c.screen.xy);
    float2 v = (low + side * 0.5 - c.ground.xy) * c.screen.z;
    float slack = side * 0.7072 * c.screen.z;
    Tile t;
    t.parts = partsNear(v, slack, c, t.depth);
    float2 unused;
    t.above = partsNear(v + c.bodyU.xy * 1.6, slack, c, unused);
    for (int i = 0; i < 6; i++) if (flat2(v, float4(c.whisker[i * 2].xy, 0, 0), float4(c.whisker[i * 2 + 1].xy, 0, 0)) < 1 + slack) t.parts |= 1u << 15;
    for (int i = 0; i < 4; i++) if (c.puff[i].w != 0 && length(v - c.puff[i].xy) < 14 * c.puff[i].z + slack) t.parts |= 1u << 15;
    // The floor is seen at a slant, so a square covers a long stretch of it.
    bool shaded = underBody(groundAt(v, c), c).x < 21 + slack / max(c.bodyU.z, 0.05);
    float2 px = (t.parts | t.above) || shaded ? float2(corner & 1 ? high.x : low.x, corner & 2 ? high.y : low.y) : float2(0);
    t.pos = float4(px / c.screen.xy * 2 - 1, 0, 1);
    return t;
}

// MARK: The whole cat

static float map(float3 p, constant Cat &c, uint parts) {
    float d = parts & 32 ? trunkShape(p, c) : 1e5;
    float lower = 1e5, raised = 1e5;
    for (int i = 0; i < 4; i++) {
        if (!(parts & (1u << i))) continue;
        // Too far off to touch or blend with what is already nearer.
        if (length(p - c.legBounds[i].xyz) - c.legBounds[i].w > d + 9) continue;
        constant float4 *l = c.leg + i * 4;
        d = smin(d, bone(p, l[0], l[1]).x, i < 2 ? 3.2 : 8.0);   // haunches melt into the body
        float s = smin(bone(p, l[1], l[2]).x, bone(p, l[2], l[3]).x, 1.0);
        // The paw: a flattened pad reaching forward.
        float3 q = p - l[3].xyz;
        float3 b = float3(dot(q, c.pawF[i].xyz) - 1.2, dot(q, c.pawU[i].xyz), dot(q, c.bodyR.xyz));
        float pad = (length(b / float3(5.6, 3.8, 4.6)) - 1) * 3.8;
        s = smin(s, pad, 1.6);
        if (c.pawF[i].w > 0.1) raised = min(raised, s); else lower = min(lower, s);
    }
    d = smin(d, lower, 2.4);
    if (parts & 16) {
        float hb = length(p - c.headBounds.xyz) - c.headBounds.w;
        if (hb < d + 3) {
            // The neck runs into the back of the skull.
            float n = bone(p, c.spine[3], float4(c.head.xyz - c.headF.xyz * 3 - c.headU.xyz * 1.5, c.spine[3].w * 0.93)).x;
            d = smin(d, n, 3.0);
            d = smin(d, hb > 4 ? hb : headShape(toHead(p, c), c) * c.head.w, 2.6);
        }
    }
    if (parts >> 6) {
        float tb = length(p - c.tailBounds.xyz) - c.tailBounds.w;
        if (tb < d + 1) {
            if (tb > 4) d = min(d, tb);
            else {
                float t = 1e5;
                for (int i = 0; i < 9; i++) if (parts & (64u << i)) t = min(t, bone(p, c.tail[i], c.tail[i + 1]).x);
                d = smin(d, t, 1.0);
            }
        }
    }
    // A paw at the face touches it without melting into it.
    return smin(d, raised, 0.8);
}

/// The cat without its fine detail, for soft shadows.
static float mapSoft(float3 p, constant Cat &c) {
    float d = trunkShape(p, c);
    for (int i = 0; i < 4; i++) {
        if (length(p - c.legBounds[i].xyz) - c.legBounds[i].w > d) continue;
        constant float4 *l = c.leg + i * 4;
        d = min(d, min(bone(p, l[0], l[1]).x, min(bone(p, l[1], l[2]).x, bone(p, l[2], l[3]).x)));
    }
    float hb = length(p - c.headBounds.xyz) - c.headBounds.w;
    if (hb < d) {
        float3 q = toHead(p, c);
        q.z = abs(q.z);
        float skull = min((length((q - float3(-1, 0.8, 0)) / float3(10.4, 9.9, 11.2)) - 1) * 9.9, ball(q, float3(3.4, -4.2, 4.4), 6.4));
        d = min(d, min(skull, earShape(q, c.bodyU.w).x) * c.head.w);
    }
    float tb = length(p - c.tailBounds.xyz) - c.tailBounds.w;
    if (tb < d) for (int i = 0; i < 9; i += 2) d = min(d, bone(p, c.tail[i], c.tail[i + 1]).x);
    return d;
}

static float3 normalAt(float3 p, constant Cat &c, float e, uint parts) {
    float2 k = float2(1, -1);
    return normalize(k.xyy * map(p + k.xyy * e, c, parts) + k.yyx * map(p + k.yyx * e, c, parts)
                   + k.yxy * map(p + k.yxy * e, c, parts) + k.xxx * map(p + k.xxx * e, c, parts));
}

// MARK: Coat
// Patterns: 0 solid, 1 tabby, 2 tuxedo, 3 calico, 4 tortie, 5 points.
// Colours are looked up in coordinates that move with the body, so markings stay put.

/// A calico patch centred at `at` (position along the back, angle round it).
static float patch2(float2 p, float2 at, float2 size, float wobble) {
    return smoothstep(1.08, 0.92, length((p - at) / size) + wobble);
}
static float3 brindle(float3 b, constant Cat &c, Noise nz) {
    float a = noise(nz, b * 0.17 + 5.1) * 0.6 + noise(nz, b * 0.5 + 2) * 0.4 + 0.22 * noise(nz, b * float3(0.8, 3, 3));
    return mix(c.base.rgb, c.mark.rgb, 0.9 * smoothstep(0.54, 0.82, a));
}

static float3 trunkCoat(float t, float up, float side, constant Cat &c, Noise nz) {
    int kind = int(c.bodyF.w);
    float3 b = float3(t * 52, up * 10, side * 10);
    float belly = smoothstep(-0.25, -0.85, up), front = smoothstep(0.72, 0.92, t) * smoothstep(0.35, -0.35, up);
    float3 col = c.base.rgb;
    if (kind == 1) {
        float wave = b.x * 1.02 + 2.6 * noise(nz, b * 0.16) + 1.1 * up;
        float s = smoothstep(0.05, 0.65, sin(wave) + 0.5 * (noise(nz, b * 0.5) - 0.5));
        s *= smoothstep(-0.75, -0.1, up) * (0.72 + 0.28 * noise(nz, b * 0.3));
        s = max(s, smoothstep(0.90, 0.985, up) * 0.85);
        col = mix(col, c.mark.rgb, s * (1 - 0.8 * front));
        col = mix(col, c.light.rgb, max(belly, front) * 0.85);
    } else if (kind == 2) {
        float edge = 0.12 * (noise(nz, b * 0.5) - 0.5);
        col = mix(col, c.light.rgb, max(smoothstep(-0.55, -0.68, up + edge), smoothstep(0.70, 0.76, t + edge) * smoothstep(0.1, -0.05, up + edge)));
    } else if (kind == 3) {
        float2 q = float2(t, atan2(side, up));
        float w = 0.55 * (noise(nz, b * 0.3) - 0.5);
        col = mix(col, c.mark.rgb, max(patch2(q, float2(0.12, 0.85), float2(0.24, 0.95), w), patch2(q, float2(0.60, -0.75), float2(0.17, 0.85), w)));
        col = mix(col, c.dark.rgb, max(patch2(q, float2(0.62, 0.65), float2(0.15, 0.75), w), patch2(q, float2(0.10, -0.85), float2(0.20, 0.75), w)));
    }
    else if (kind == 4) col = brindle(b, c, nz);
    else if (kind == 5) col = mix(col, c.mark.rgb, 0.16 * smoothstep(-0.2, 0.9, up));
    else col = mix(col, c.light.rgb, 0.6 * max(belly, front));
    return col;
}

static float3 legCoat(float t, int which, float inner, float3 off, constant Cat &c, Noise nz) {
    int kind = int(c.bodyF.w);
    float3 col = c.base.rgb, b = float3(t * 34 + which * 31, off.xy);
    if (kind == 1) {
        float s = smoothstep(0.25, 0.8, sin(t * 27 + 1.5 * noise(nz, b * 0.3))) * smoothstep(0.12, 0.3, t) * smoothstep(0.93, 0.8, t);
        col = mix(col, c.mark.rgb, s * 0.85);
        col = mix(col, c.light.rgb, max(smoothstep(0.86, 0.97, t), 0.6 * inner));
    } else if (kind == 2) col = mix(col, c.light.rgb, smoothstep(which < 2 ? 0.80 : 0.72, which < 2 ? 0.83 : 0.75, t + 0.06 * noise(nz, b)));
    else if (kind == 3) col = c.light.rgb;
    else if (kind == 4) col = brindle(b, c, nz);
    else if (kind == 5) col = mix(col, c.mark.rgb, smoothstep(0.25, 0.85, t));
    return col;
}

static float3 tailCoat(float t, float up, constant Cat &c, Noise nz) {
    int kind = int(c.bodyF.w);
    float3 col = c.base.rgb;
    if (kind == 1) col = mix(col, c.mark.rgb, max(smoothstep(0.0, 0.5, sin(t * 40)) * 0.9, smoothstep(0.86, 0.92, t)));
    else if (kind == 2) col = mix(col, c.light.rgb, smoothstep(0.88, 0.92, t));
    else if (kind == 3) col = t < 0.45 ? c.dark.rgb : c.mark.rgb;
    else if (kind == 4) col = brindle(float3(t * 50, up * 3, 40), c, nz);
    else if (kind == 5) col = mix(col, c.mark.rgb, smoothstep(0.0, 0.3, t));
    return col;
}

static float3 headCoat(float3 q, constant Cat &c, Noise nz) {
    int kind = int(c.bodyF.w);
    float z = abs(q.z);
    float muzzle = smoothstep(0.5, -1.2, length((q - float3(8.8, -5.6, 0)) / float3(1, 0.85, 1.1)) - 4.2);
    float3 col = c.base.rgb;
    if (kind == 1) {
        // The tabby M, running back over the skull, and lines off the outer eye.
        float crown = smoothstep(4.2, 6.4, q.y) * smoothstep(9.0, 7.0, q.x);
        float m = smoothstep(0.25, 0.75, cos(z * 1.75 - 0.25 * max(q.x, 0.0))) * smoothstep(7.2, 5.5, z);
        float line = q.y + 0.25 * (q.x - 3) + 1.4;
        float cheek = smoothstep(0.75, 0.25, min(abs(line), abs(line + 3.4))) * smoothstep(8.6, 9.6, z) * smoothstep(-6, -3, q.x);
        col = mix(col, c.mark.rgb, max(crown * m, cheek) * 0.9);
        float ring = smoothstep(1.7, 0.4, abs(length(float3(q.x, q.y, z) - eyeAt) - eyeR)) * smoothstep(1.0, 3.0, q.x);
        col = mix(col, c.light.rgb, max(muzzle * 0.95, 0.45 * ring));
    } else if (kind == 2) {
        float blaze = 0.7 + 0.32 * max(5.5 - q.y, 0.0);
        float w = smoothstep(0.35, -0.35, z - blaze) * smoothstep(3.0, 5.0, q.x) * smoothstep(8.5, 6.5, q.y);
        col = mix(col, c.light.rgb, max(max(w, muzzle), smoothstep(-5.5, -7, q.y) * smoothstep(-2.0, 1.0, q.x)));
    } else if (kind == 3) {
        float edge = 1.2 * (noise(nz, q * 0.6) - 0.5);
        float top = smoothstep(-0.4, 0.4, q.y + edge - 0.6 - 0.25 * max(q.x - 3, 0.0));
        col = mix(col, c.mark.rgb, top * smoothstep(1.3, 1.8, q.z + edge));
        col = mix(col, c.dark.rgb, top * smoothstep(1.6, 2.1, -q.z + edge));
    } else if (kind == 4) {
        col = brindle(q * 1.4 + 11, c, nz);
        col = mix(col, c.mark.rgb, 0.8 * smoothstep(0.5, 0.0, abs(q.z - 1.0) - 0.9) * smoothstep(2, 5, q.x) * smoothstep(-2, 1, q.y));
    } else if (kind == 5) {
        float mask = smoothstep(10.5, 4.5, length((q - float3(9.6, -2.6, 0)) * float3(0.8, 0.95, 1)));
        float ear = smoothstep(9.0, 12.0, q.y);
        col = mix(col, c.mark.rgb, max(mask, ear));
    } else col = mix(col, c.light.rgb, 0.7 * muzzle);
    return col;
}

struct Skin { float3 color; float3 grain; float gloss; float fur; float glint; };

static Skin skinAt(float3 p, float3 n, constant Cat &c, uint parts, Noise nz) {
    Skin s;
    s.gloss = 0; s.fur = 1; s.glint = 0;
    // Each part votes by how close it is, so colours blend where parts join.
    float3 sum = 0, grain = 0;
    float total = 0;
    {
        float best = 1e5; float t = 0; float3 off = 0, axis = 0;
        for (int i = 0; i < 3; i++) {
            float2 b = bone(p, c.spine[i], c.spine[i + 1]);
            if (b.x < best) {
                best = b.x;
                t = i == 0 ? b.y * 0.4 : i == 1 ? 0.4 + b.y * 0.4 : 0.8 + b.y * 0.2;
                axis = normalize(c.spine[i + 1].xyz - c.spine[i].xyz);
                off = p - mix(c.spine[i].xyz, c.spine[i + 1].xyz, b.y);
            }
        }
        off = normalize(off + 1e-4);
        float3 dorsal = normalize(cross(c.bodyR.xyz, axis));
        float up = dot(off, dorsal), side = dot(off, c.bodyR.xyz), w = exp(-1.1 * max(best, 0.0));
        sum += w * trunkCoat(t, up, side, c, nz); total += w;
        grain += w * float3(t * 26, up * 26, side * 26);
    }
    for (int i = 0; i < 4; i++) {
        if (!(parts & (1u << i))) continue;
        constant float4 *l = c.leg + i * 4;
        float best = 1e5, t = 0; float3 off = 0;
        for (int j = 0; j < 3; j++) {
            float2 b = bone(p, l[j], l[j + 1]);
            if (b.x < best) { best = b.x; t = (j + b.y) / 3; off = p - mix(l[j].xyz, l[j + 1].xyz, b.y); }
        }
        if (best > 5) continue;
        float w = exp(-1.4 * max(best, 0.0)) * (c.bodyF.w == 3 ? 4 * smoothstep(0.22, 0.34, t + 0.1 * (noise(nz, p * 0.4) - 0.5)) : smoothstep(0.0, 0.22, t));
        float sideSign = (i & 1) == 0 ? 1 : -1;
        float inner = smoothstep(0.1, 0.8, -sideSign * dot(normalize(off + 1e-4), c.bodyR.xyz));
        float3 o = float3(dot(off, c.bodyF.xyz), dot(off, c.bodyR.xyz), 0);
        sum += w * legCoat(t, i, inner, o, c, nz); total += w;
        grain += w * float3(t * 20, o.xy * 2.4);
    }
    if (parts >> 6) {
        float best = 1e5, t = 0; float3 off = 0;
        for (int i = 0; i < 9; i++) {
            float2 b = bone(p, c.tail[i], c.tail[i + 1]);
            if (b.x < best) { best = b.x; t = (i + b.y) / 9; off = p - mix(c.tail[i].xyz, c.tail[i + 1].xyz, b.y); }
        }
        float w = exp(-2.2 * max(best, 0.0)) * smoothstep(0.0, 0.1, t);
        sum += w * tailCoat(t, off.y, c, nz); total += w;
        grain += w * float3(t * 30, off.xy * 2.4);
    }
    float3 q = toHead(p, c);
    float hd = length(p - c.headBounds.xyz) < c.headBounds.w + 2 ? headShape(q, c) : 1e3;
    if (hd < 6) {
        float hw = 3 * exp(-1.3 * max(hd, 0.0));
        sum += hw * headCoat(q, c, nz); total += hw;
        grain += hw * float3(length(q) * 0.7, atan2(q.y, q.x + 14) * 34, q.z * 2.2);
    }
    s.color = sum / total;
    s.grain = grain / total;

    if (hd < 1.2) {
        float side = q.z < 0 ? -1 : 1;
        float3 m = float3(q.x, q.y, abs(q.z));
        // Ear lining.
        float2 ear = earShape(m, c.bodyU.w);
        float lining = smoothstep(0.7, 0.1, ear.y) * smoothstep(7.5, 9.5, m.y);
        s.color = mix(s.color, mix(float3(0.88, 0.46, 0.42), s.color, 0.25), lining * 0.9);

        // Nose leather and mouth.
        float nose = smoothstep(0.25, -0.15, max(abs(m.y + 3.0) - 0.85, m.z - (1.25 + 0.62 * (m.y + 3.0)))) * smoothstep(9.2, 9.8, m.x);
        float open = c.ground.w;
        float philtrum = smoothstep(0.34, 0.12, m.z) * smoothstep(-5.9, -5.6, m.y) * smoothstep(-3.6, -3.9, m.y) * smoothstep(8.2, 9.2, m.x);
        float lip = smoothstep(0.42, 0.12, abs(m.y + 5.7 + 0.85 * sin(min(m.z, 3.2) * 1.12))) * smoothstep(3.1, 2.7, m.z) * smoothstep(6.0, 7.4, m.x);
        s.color = mix(s.color, s.color * 0.22, max(philtrum, lip) * 0.8);
        if (open > 0.05) {
            float2 o = float2(m.z / 2.5, (m.y + 6.3 + 1.4 * open) / (0.4 + 2.1 * open));
            float hole = smoothstep(1.05, 0.9, length(o)) * smoothstep(4.8, 6.0, m.x);
            float tongue = smoothstep(0.1, -0.2, o.y) * smoothstep(0.75, 0.6, abs(o.x));
            s.color = mix(s.color, mix(float3(0.10, 0.015, 0.02), float3(0.72, 0.22, 0.24), tongue), hole);
            s.fur *= 1 - hole;
        }
        s.color = mix(s.color, c.nose.rgb, nose);
        if (c.bodyR.w > 0.05) {
            float wet = smoothstep(0.35, 0.1, tongueShape(q, c.bodyR.w)) * smoothstep(8.8, 9.6, q.x);
            s.color = mix(s.color, float3(0.80, 0.27, 0.30), wet);
            s.fur *= 1 - wet;
        }
        s.gloss = max(s.gloss, 0.25 * nose);
        s.fur *= 1 - nose;

        // Eyes: painted on the eyeball inside an almond opening.
        float3 e = m - eyeAt;
        float el = length(e);
        if (el < eyeR + 0.9) {
            e /= el;
            float3 axis = normalize(float3(0.90, 0.02, 0.44)), across = normalize(cross(axis, float3(0, 1, 0))), upward = cross(across, axis);
            float a = dot(e, across), b = dot(e, upward);
            // Closed eyes settle into a soft curve: down when asleep, up when happy.
            float open = max(c.ground.z, 0.0), shut = 1 - open, happy = saturate(-c.ground.z);
            b -= 0.12 * a * open + shut * mix(-0.30 + 0.62 * a * a, 0.16 - 0.62 * a * a, happy);
            float reach = 0.90, room = saturate(1 - (a * a) / (reach * reach));
            float lid = open * 0.84 * pow(room, 0.5) - abs(b) ;
            float facing = step(0.2, dot(e, axis));
            float rim = smoothstep(-0.15 - 0.03 * shut, -0.05, lid) * facing * smoothstep(reach + 0.1, reach - 0.1, abs(a));
            // On dark fur a closed eye needs a lighter line to show at all.
            float dark = smoothstep(0.10, 0.03, dot(s.color, float3(0.3, 0.6, 0.1))) * smoothstep(0.6, 1.0, shut);
            s.color = mix(s.color, mix(float3(0.018, 0.014, 0.014), float3(0.23, 0.21, 0.21), dark), rim * 0.92);
            float in = smoothstep(0.0, 0.05, lid) * facing;
            if (in > 0) {
                float2 g = float2(a - side * c.headF.w * 0.16, b - c.headU.w * 0.12);
                float r = length(g);
                float3 iris = c.eye.rgb * mix(1.35, 0.55, smoothstep(0.30, 0.80, r) * (0.55 + 0.45 * smoothstep(-0.5, 0.4, g.y)));
                iris *= 0.85 + 0.3 * noise(nz, float3(atan2(g.y, g.x) * 7, r * 3, 1));
                iris = mix(iris, float3(0.02), smoothstep(0.76, 0.86, r));
                float pupil = smoothstep(1.08, 0.92, length(g / float2(0.53, 0.62)));
                s.color = mix(s.color, mix(iris, float3(0.006), pupil), in);
                s.gloss = max(s.gloss, in);
                s.fur *= 1 - in;
                // Catchlights sit beside the pupil whichever way the head turns.
                float3 ev = c.headF.xyz * e.x + c.headU.xyz * e.y + c.headR.xyz * e.z * side;
                float3 av = c.headF.xyz * axis.x + c.headU.xyz * axis.y + c.headR.xyz * axis.z * side;
                s.glint = in * max(smoothstep(0.958, 0.970, dot(ev, normalize(av + float3(-0.30, 0.36, 0)))),
                                   0.6 * smoothstep(0.986, 0.991, dot(ev, normalize(av + float3(0.30, -0.30, 0)))));
            }
        }
    }
    // Creases between the toes.
    for (int i = 0; i < 4; i++) {
        float3 d = p - c.leg[i * 4 + 3].xyz;
        float3 b = float3(dot(d, c.pawF[i].xyz), dot(d, c.pawU[i].xyz), dot(d, c.bodyR.xyz));
        if (length(b) < 8 && b.x > 2.2) {
            float crease = smoothstep(0.42, 0.1, min(abs(b.z), abs(abs(b.z) - 1.9))) * smoothstep(2.6, 4.2, b.x) * smoothstep(2.6, 1.4, b.y);
            s.color *= 1 - 0.6 * crease;
        }
    }
    return s;
}

// MARK: Light

static float3 shade(float3 p, constant Cat &c, uint parts, Noise nz) {
    float3 n = normalAt(p, c, 0.25, parts);
    Skin s = skinAt(p, n, c, parts, nz);
    // Fur: strands lie along the body, tilting the surface and varying its tone.
    float strand = noise(nz, s.grain * float3(0.55, 1.5, 1.5)), fine = noise(nz, s.grain * float3(1.1, 3.2, 3.2) + 7);
    float3 tilt = float3(strand, fine, noise(nz, s.grain * float3(0.6, 1.7, 1.7) + 31)) - 0.5;
    float3 fn = normalize(n + tilt * 0.38 * s.fur);
    float3 col = s.color * (1 + s.fur * (0.24 * (strand - 0.5) + 0.14 * (fine - 0.5)));

    float3 L = normalize(float3(-0.42, 0.78, 0.62));
    float ao = saturate(0.32 + 0.68 * map(p + n * 2.2, c, parts) / 2.2) * saturate(0.45 + 0.55 * mapSoft(p + n * 6, c) / 6);
    float shadow = 1;
    for (float t = 2.0; t < 22; t *= 1.75) shadow = min(shadow, 0.25 + 3.2 * mapSoft(p + n * 0.8 + L * t, c) / t);
    shadow = saturate(shadow);
    float wrap = saturate((dot(fn, L) + 0.55) / 1.55);
    float sky = 0.5 + 0.5 * dot(fn, normalize(float3(0, 1, 0.25)));
    float3 light = float3(1.0, 0.95, 0.88) * 1.02 * wrap * mix(0.35, 1.0, shadow) + float3(0.47, 0.48, 0.51) * mix(0.55, 1.05, sky) * ao;
    float3 out = col * light;
    // Light scattering through the fur's edge; keeps dark coats readable on dark screens.
    float rim = pow(saturate(1 - n.z), 2.6);
    out += s.fur * rim * (0.35 * col + 0.045) * (0.6 + 0.6 * sky) * ao;
    float3 H = normalize(L + float3(0, 0, 1));
    out += s.fur * 0.05 * pow(saturate(dot(fn, H)), 14) * shadow;
    // The wet highlight on the eyes and nose.
    float hot = pow(saturate(dot(n, normalize(float3(-0.28, 0.42, 0.86)))), 60);
    out += s.gloss * (hot * 0.12 + 0.05 * sky);
    out = mix(out, float3(1), s.glint);
    return out;
}

static float segment2(float2 p, float2 a, float2 b, thread float &h) {
    float2 pa = p - a, ba = b - a;
    h = saturate(dot(pa, ba) / max(dot(ba, ba), 1e-4));
    return length(pa - ba * h);
}

fragment float4 catFragment(Tile in [[stage_in]], constant Cat &c [[buffer(0)]], Noise nz [[texture(0)]]) {
    float unit = c.screen.z;
    float2 v = (float2(in.pos.x, c.screen.y - in.pos.y) - c.ground.xy) * unit;
    float4 out = 0;

    // Shadow on the ground.
    float3 g = groundAt(v, c);
    float2 under = underBody(g, c);
    float soft = smoothstep(21, 2, under.x) * 0.30 * saturate(1 - under.y);
    float contact = in.above & 0x7FFF ? 0.42 * pow(smoothstep(4.0, -1.0, map(g + c.bodyU.xyz * 1.6, c, in.above)), 1.6) : 0;
    out.a = 1 - (1 - soft) * (1 - contact);

    uint parts = in.parts & 0x7FFF;
    bool extras = in.parts >> 15;
    float cover = 0, zn = -1e3;
    if (parts) {
        float z = in.depth.x, nearest = 1e5; bool hit = false;
        for (int i = 0; i < 64 && z > in.depth.y; i++) {
            float d = map(float3(v, z), c, parts);
            if (d < nearest) { nearest = d; zn = z; }
            if (d < 0.06) { hit = true; break; }
            z -= max(d * 0.88, 0.06);
        }
        float3 p = float3(v, zn);
        // Rays that just miss still catch the tips of the fur.
        float tips = 0.7 + 1.1 * noise(nz, float3(v * 1.3, 3));
        cover = hit ? 1 : 1 - smoothstep(0.0, max(tips, unit), nearest);
        if (cover > 0.01) {
            float3 col = pow(saturate(shade(p, c, parts, nz)), 1 / 2.2);
            out = float4(col * cover, cover) + out * (1 - cover);
        }
    }
    if (extras) {
        for (int i = 0; i < 6; i++) {
            float4 a = c.whisker[i * 2], b = c.whisker[i * 2 + 1];
            float h, d = segment2(v, a.xy, b.xy, h);
            float w = mix(0.22, 0.08, h), k = saturate((w + unit * 0.5 - d) / unit) * min(1.0, w * 2 / unit) * 0.8;
            if (k > 0 && (cover < 0.5 || mix(a.z, b.z, h) > zn - 0.6)) out = float4(float3(0.93) * k, k) + out * (1 - k);
        }
    }

    // Hearts and Zs.
    for (int i = 0; i < 4 && extras; i++) {
        float4 f = c.puff[i];
        if (f.w == 0) continue;
        float2 q = (v - f.xy) / f.z;
        if (length(q) > 14) continue;
        float aa = unit / f.z, k; float3 col;
        if (f.w < 0) {
            float2 h = float2(abs(q.x), q.y + 6) / 11.5;
            float d = h.x + h.y > 1 ? length(h - float2(0.25, 0.75)) - 0.3535
                : sqrt(min(length_squared(h - float2(0, 1)), length_squared(h - 0.5 * max(h.x + h.y, 0.0)))) * sign(h.x - h.y);
            k = saturate(0.5 - d * 11.5 / aa); col = float3(0.93, 0.33, 0.42);
        } else {
            float h, d = segment2(q, float2(-4, 5), float2(4, 5), h);
            d = min(d, min(segment2(q, float2(4, 5), float2(-4, -5), h), segment2(q, float2(-4, -5), float2(4, -5), h)));
            k = saturate(0.5 - (d - 2.4) / aa); col = mix(float3(1), float3(0.35, 0.45, 0.75), saturate(0.5 - (d - 1.1) / aa));
        }
        k *= abs(f.w);
        out = float4(col * k, k) + out * (1 - k);
    }
    return out;
}
"""
