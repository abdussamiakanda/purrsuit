// The cat as a signed distance field, ray-marched per pixel. A twin of
// mac/Sources/CatShader.swift: change the look in both.
// Compiled by build.bat for shader model 4.0, so it runs on any Direct3D 10 graphics chip.
// All positions are in view space: x right, y up, z towards the viewer.

cbuffer Cat : register(b0) {
    float4 cat_screen;      // width px, height px, units per px, time
    float4 cat_ground;      // paws px x, y (from the bottom), eyes open, mouth open
    float4 cat_bodyF, cat_bodyU, cat_bodyR;   // w: pattern, ears back, -
    float4 cat_headF, cat_headU, cat_headR;   // w: gaze side, gaze up, -
    float4 cat_head;        // centre, scale
    float4 cat_bounds;      // sphere round everything
    float4 cat_headBounds, cat_tailBounds;
    float4 cat_spine[4];    // pelvis, loin, ribs, neck; w: radius
    float4 cat_leg[16];     // 4 x (root, middle, low, paw)
    float4 cat_pawF[4], cat_pawU[4];      // which way each paw points and its top; w: raised to the face
    float4 cat_tail[10];
    float4 cat_legBounds[4];
    float4 cat_base, cat_mark, cat_light, cat_dark, cat_eye, cat_nose;
    float4 cat_whisker[12];
    float4 cat_puff[4];     // x, y, scale, alpha (negative: heart)
    float4 cat_tileSide;    // x: tile size, px; y, z: see stretchFragment
};
Texture3D<float> lattice : register(t0);
SamplerState blend : register(s0);

// --- Noise

/// The random lattice is worked out once, at launch, and then only looked up.
float fuzz(float3 x) {
    float3 i = floor(x), f = x - i;
    return lattice.SampleLevel(blend, (i + f * f * (3 - 2 * f) + 0.5) / 64, 0);
}

// --- Shape

float smin(float a, float b, float k) {
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}
/// Capsule whose radius changes along its length. y: position along it.
float2 bone(float3 p, float4 a, float4 b) {
    float3 pa = p - a.xyz, ba = b.xyz - a.xyz;
    float h = saturate(dot(pa, ba) / max(dot(ba, ba), 1e-4));
    return float2(length(pa - ba * h) - lerp(a.w, b.w, h), h);
}
float ball(float3 p, float3 c, float r) { return length(p - c) - r; }

static const float3 eyeAt = float3(5.3, -0.7, 4.7);
static const float eyeR = 4.2;

float3 toHead(float3 p) {
    float3 q = p - cat_head.xyz;
    return float3(dot(q, cat_headF.xyz), dot(q, cat_headU.xyz), dot(q, cat_headR.xyz)) / cat_head.w;
}

/// x: distance, y: distance to the hollow inside.
float2 earShape(float3 q, float back) {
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

float tongueShape(float3 q, float far_) {
    float3 e = (q - float3(8.6 + 2.6 * far_, -7.2 - 0.9 * far_, 0)) / float3(2.6, 0.75, 1.55);
    return (length(e) - 1) * 0.75;
}

float headShape(float3 q) {
    float mouth = cat_ground.w;
    q.z = abs(q.z);
    float d = (length((q - float3(-1, 0.8, 0)) / float3(10.4, 9.9, 11.2)) - 1) * 9.9;
    d = smin(d, ball(q, float3(2.4, -4.0, 5.6), 5.7), 3.5);
    d = smin(d, bone(q, float4(3.5, 1.5, 0, 3.4), float4(9.0, -2.6, 0, 1.9)).x, 2.5);
    d = smin(d, ball(q, float3(8.3, -4.9, 1.7), 2.8), 1.6);
    d = smin(d, ball(q, float3(7.2, -7.0 - 2.2 * mouth, 0), 2.3), 1.6);
    d = smin(d, ball(q, float3(10.4, -3.0, 0), 1.0), 0.8);
    if (cat_bodyR.w > 0.05) d = min(d, tongueShape(q, cat_bodyR.w));
    d = smin(d, ball(q, eyeAt, eyeR), 0.7);
    return smin(d, earShape(q, cat_bodyU.w).x, 1.6);
}

float trunkShape(float3 p) {
    float d = bone(p, cat_spine[0], cat_spine[1]).x;
    d = smin(d, bone(p, cat_spine[1], cat_spine[2]).x, 3.0);
    return smin(d, bone(p, cat_spine[2], cat_spine[3]).x, 4.0);
}

// --- Tiles
// The window is drawn as small squares. Rays run straight into the screen, so a part
// whose outline is well away from a square can never matter there. The vertex stage
// lists the parts that can, drops empty squares, and narrows the depth to search.
// Bits: 0-3 legs, 4 head and neck, 5 trunk, 6-14 tail segments, 15 whiskers, hearts and Zs.

struct Tile {
    float4 pos : SV_Position;
    nointerpolation uint parts : PARTS;
    nointerpolation uint above : ABOVE;   // parts that can darken the ground here
    nointerpolation float2 depth : DEPTH; // nearest and furthest z worth searching
};

float flat2(float2 p, float4 a, float4 b) {
    float2 pa = p - a.xy, ba = b.xy - a.xy;
    float h = saturate(dot(pa, ba) / max(dot(ba, ba), 1e-4));
    return length(pa - ba * h) - max(a.w, b.w);
}

/// `slack` is the reach of the square. The other margins cover the widest blend a part takes part in, plus the fur.
void spans(inout float2 depth, float4 b, float r) { depth = float2(max(depth.x, b.z + r), min(depth.y, b.z - r)); }

uint partsNear(float2 v, float slack, out float2 depth) {
    uint parts = 0;
    depth = float2(-1e3, 1e3);
    [loop] for (int i = 0; i < 4; i++) {
        float d = min(flat2(v, cat_leg[i * 4], cat_leg[i * 4 + 1]) - (i < 2 ? 0.0 : 5.0), min(flat2(v, cat_leg[i * 4 + 1], cat_leg[i * 4 + 2]), min(flat2(v, cat_leg[i * 4 + 2], cat_leg[i * 4 + 3]), length(v - cat_leg[i * 4 + 3].xy) - 7)));
        if (d < 5 + slack) { parts |= 1u << i; spans(depth, cat_legBounds[i], cat_legBounds[i].w); }
    }
    if (min(length(v - cat_headBounds.xy) - cat_headBounds.w, flat2(v, cat_spine[3], float4(cat_head.xyz, cat_spine[3].w))) < 5 + slack) {
        parts |= 16; spans(depth, cat_headBounds, cat_headBounds.w); spans(depth, cat_spine[3], cat_spine[3].w);
    }
    if (min(flat2(v, cat_spine[0], cat_spine[1]), min(flat2(v, cat_spine[1], cat_spine[2]), flat2(v, cat_spine[2], cat_spine[3]))) < 10 + slack) {
        parts |= 32;
        [loop] for (int i = 0; i < 4; i++) spans(depth, cat_spine[i], cat_spine[i].w);
    }
    [loop] for (int j = 0; j < 9; j++) if (flat2(v, cat_tail[j], cat_tail[j + 1]) < 4 + slack) {
        parts |= 64u << j; spans(depth, cat_tail[j], 5); spans(depth, cat_tail[j + 1], 5);
    }
    depth += float2(3, -3);
    return parts;
}

float3 groundAt(float2 v) { return float3(v, -v.y * cat_bodyU.y / max(cat_bodyU.z, 0.05)); }

/// Distance on the floor to the line below the body, and how high the body is.
float2 underBody(float3 g) {
    float3 up = cat_bodyU.xyz, a = cat_spine[0].xyz, b = cat_spine[2].xyz;
    float lift = max(0.0, min(dot(a, up), dot(b, up)) - 30) / 45;
    a -= up * dot(a, up); b -= up * dot(b, up);
    float3 ba = b - a;
    return float2(length(g - a - ba * saturate(dot(g - a, ba) / max(dot(ba, ba), 1e-3))), lift);
}

Tile catVertex(uint corner : SV_VertexID, uint index : SV_InstanceID) {
    float side = cat_tileSide.x;
    uint across = uint(ceil(cat_screen.x / side));
    float2 low = float2(index % across, index / across) * side, high = min(low + side, cat_screen.xy);
    float2 v = (low + side * 0.5 - cat_ground.xy) * cat_screen.z;
    float slack = side * 0.7072 * cat_screen.z;
    Tile t;
    t.parts = partsNear(v, slack, t.depth);
    float2 unused;
    t.above = partsNear(v + cat_bodyU.xy * 1.6, slack, unused);
    [loop] for (int i = 0; i < 6; i++) if (flat2(v, float4(cat_whisker[i * 2].xy, 0, 0), float4(cat_whisker[i * 2 + 1].xy, 0, 0)) < 1 + slack) t.parts |= 1u << 15;
    [loop] for (int j = 0; j < 4; j++) if (cat_puff[j].w != 0 && length(v - cat_puff[j].xy) < 14 * cat_puff[j].z + slack) t.parts |= 1u << 15;
    // The floor is seen at a slant, so a square covers a long stretch of it.
    bool shaded = underBody(groundAt(v)).x < 21 + slack / max(cat_bodyU.z, 0.05);
    float2 px = (t.parts | t.above) != 0 || shaded ? float2((corner & 1) ? high.x : low.x, (corner & 2) ? high.y : low.y) : float2(0, 0);
    t.pos = float4(px / cat_screen.xy * 2 - 1, 0, 1);
    return t;
}

// --- The whole cat

float map(float3 p, uint parts) {
    float d = 1e5;
    [branch] if ((parts & 32) != 0) d = trunkShape(p);
    float lower = 1e5, raised = 1e5;
    [loop] for (int i = 0; i < 4; i++) {
        if (!(parts & (1u << i))) continue;
        // Too far off to touch or blend with what is already nearer.
        if (length(p - cat_legBounds[i].xyz) - cat_legBounds[i].w > d + 9) continue;
        d = smin(d, bone(p, cat_leg[i * 4], cat_leg[i * 4 + 1]).x, i < 2 ? 3.2 : 8.0);   // haunches melt into the body
        float s = smin(bone(p, cat_leg[i * 4 + 1], cat_leg[i * 4 + 2]).x, bone(p, cat_leg[i * 4 + 2], cat_leg[i * 4 + 3]).x, 1.0);
        // The paw: a flattened pad reaching forward.
        float3 q = p - cat_leg[i * 4 + 3].xyz;
        float3 b = float3(dot(q, cat_pawF[i].xyz) - 1.2, dot(q, cat_pawU[i].xyz), dot(q, cat_bodyR.xyz));
        float pad = (length(b / float3(5.6, 3.8, 4.6)) - 1) * 3.8;
        s = smin(s, pad, 1.6);
        if (cat_pawF[i].w > 0.1) raised = min(raised, s); else lower = min(lower, s);
    }
    d = smin(d, lower, 2.4);
    if ((parts & 16) != 0) {
        float hb = length(p - cat_headBounds.xyz) - cat_headBounds.w;
        [branch] if (hb < d + 3) {
            // The neck runs into the back of the skull.
            float n = bone(p, cat_spine[3], float4(cat_head.xyz - cat_headF.xyz * 3 - cat_headU.xyz * 1.5, cat_spine[3].w * 0.93)).x;
            d = smin(d, n, 3.0);
            [branch] if (hb <= 4) hb = headShape(toHead(p)) * cat_head.w;
            d = smin(d, hb, 2.6);
        }
    }
    if (parts >> 6) {
        float tb = length(p - cat_tailBounds.xyz) - cat_tailBounds.w;
        [branch] if (tb < d + 1) {
            if (tb > 4) d = min(d, tb);
            else {
                float t = 1e5;
                [loop] for (int i = 0; i < 9; i++) if (parts & (64u << i)) t = min(t, bone(p, cat_tail[i], cat_tail[i + 1]).x);
                d = smin(d, t, 1.0);
            }
        }
    }
    // A paw at the face touches it without melting into it.
    return smin(d, raised, 0.8);
}

/// The cat without its fine detail, for soft shadows.
float mapSoft(float3 p) {
    float d = trunkShape(p);
    [loop] for (int i = 0; i < 4; i++) {
        if (length(p - cat_legBounds[i].xyz) - cat_legBounds[i].w > d) continue;
        d = min(d, min(bone(p, cat_leg[i * 4], cat_leg[i * 4 + 1]).x, min(bone(p, cat_leg[i * 4 + 1], cat_leg[i * 4 + 2]).x, bone(p, cat_leg[i * 4 + 2], cat_leg[i * 4 + 3]).x)));
    }
    float hb = length(p - cat_headBounds.xyz) - cat_headBounds.w;
    if (hb < d) {
        float3 q = toHead(p);
        q.z = abs(q.z);
        float skull = min((length((q - float3(-1, 0.8, 0)) / float3(10.4, 9.9, 11.2)) - 1) * 9.9, ball(q, float3(3.4, -4.2, 4.4), 6.4));
        d = min(d, min(skull, earShape(q, cat_bodyU.w).x) * cat_head.w);
    }
    float tb = length(p - cat_tailBounds.xyz) - cat_tailBounds.w;
    if (tb < d) [loop] for (int j = 0; j < 9; j += 2) d = min(d, bone(p, cat_tail[j], cat_tail[j + 1]).x);
    return d;
}

float3 normalAt(float3 p, float e, uint parts) {
    float2 k = float2(1, -1);
    return normalize(k.xyy * map(p + k.xyy * e, parts) + k.yyx * map(p + k.yyx * e, parts)
                   + k.yxy * map(p + k.yxy * e, parts) + k.xxx * map(p + k.xxx * e, parts));
}

// --- Coat
// Patterns: 0 solid, 1 tabby, 2 tuxedo, 3 calico, 4 tortie, 5 points.
// Colours are looked up in coordinates that move with the body, so markings stay put.

/// A calico patch centred at `at` (position along the back, angle round it).
float patch2(float2 p, float2 at, float2 size, float wobble) {
    return smoothstep(1.08, 0.92, length((p - at) / size) + wobble);
}
float3 brindle(float3 b) {
    float a = fuzz(b * 0.17 + 5.1) * 0.6 + fuzz(b * 0.5 + 2) * 0.4 + 0.22 * fuzz(b * float3(0.8, 3, 3));
    return lerp(cat_base.rgb, cat_mark.rgb, 0.9 * smoothstep(0.54, 0.82, a));
}

float3 trunkCoat(float t, float up, float side) {
    int kind = int(cat_bodyF.w);
    float3 b = float3(t * 52, up * 10, side * 10);
    float belly = smoothstep(-0.25, -0.85, up), front = smoothstep(0.72, 0.92, t) * smoothstep(0.35, -0.35, up);
    float3 col = cat_base.rgb;
    if (kind == 1) {
        float wave = b.x * 1.02 + 2.6 * fuzz(b * 0.16) + 1.1 * up;
        float s = smoothstep(0.05, 0.65, sin(wave) + 0.5 * (fuzz(b * 0.5) - 0.5));
        s *= smoothstep(-0.75, -0.1, up) * (0.72 + 0.28 * fuzz(b * 0.3));
        s = max(s, smoothstep(0.90, 0.985, up) * 0.85);
        col = lerp(col, cat_mark.rgb, s * (1 - 0.8 * front));
        col = lerp(col, cat_light.rgb, max(belly, front) * 0.85);
    } else if (kind == 2) {
        float edge = 0.12 * (fuzz(b * 0.5) - 0.5);
        col = lerp(col, cat_light.rgb, max(smoothstep(-0.55, -0.68, up + edge), smoothstep(0.70, 0.76, t + edge) * smoothstep(0.1, -0.05, up + edge)));
    } else if (kind == 3) {
        float2 q = float2(t, atan2(side, up));
        float w = 0.55 * (fuzz(b * 0.3) - 0.5);
        col = lerp(col, cat_mark.rgb, max(patch2(q, float2(0.12, 0.85), float2(0.24, 0.95), w), patch2(q, float2(0.60, -0.75), float2(0.17, 0.85), w)));
        col = lerp(col, cat_dark.rgb, max(patch2(q, float2(0.62, 0.65), float2(0.15, 0.75), w), patch2(q, float2(0.10, -0.85), float2(0.20, 0.75), w)));
    }
    else if (kind == 4) col = brindle(b);
    else if (kind == 5) col = lerp(col, cat_mark.rgb, 0.16 * smoothstep(-0.2, 0.9, up));
    else col = lerp(col, cat_light.rgb, 0.6 * max(belly, front));
    return col;
}

float3 legCoat(float t, int which, float inner, float3 off) {
    int kind = int(cat_bodyF.w);
    float3 col = cat_base.rgb, b = float3(t * 34 + which * 31, off.xy);
    if (kind == 1) {
        float s = smoothstep(0.25, 0.8, sin(t * 27 + 1.5 * fuzz(b * 0.3))) * smoothstep(0.12, 0.3, t) * smoothstep(0.93, 0.8, t);
        col = lerp(col, cat_mark.rgb, s * 0.85);
        col = lerp(col, cat_light.rgb, max(smoothstep(0.86, 0.97, t), 0.6 * inner));
    } else if (kind == 2) col = lerp(col, cat_light.rgb, smoothstep(which < 2 ? 0.80 : 0.72, which < 2 ? 0.83 : 0.75, t + 0.06 * fuzz(b)));
    else if (kind == 3) col = cat_light.rgb;
    else if (kind == 4) col = brindle(b);
    else if (kind == 5) col = lerp(col, cat_mark.rgb, smoothstep(0.25, 0.85, t));
    return col;
}

float3 tailCoat(float t, float up) {
    int kind = int(cat_bodyF.w);
    float3 col = cat_base.rgb;
    if (kind == 1) col = lerp(col, cat_mark.rgb, max(smoothstep(0.0, 0.5, sin(t * 40)) * 0.9, smoothstep(0.86, 0.92, t)));
    else if (kind == 2) col = lerp(col, cat_light.rgb, smoothstep(0.88, 0.92, t));
    else if (kind == 3) col = t < 0.45 ? cat_dark.rgb : cat_mark.rgb;
    else if (kind == 4) col = brindle(float3(t * 50, up * 3, 40));
    else if (kind == 5) col = lerp(col, cat_mark.rgb, smoothstep(0.0, 0.3, t));
    return col;
}

float3 headCoat(float3 q) {
    int kind = int(cat_bodyF.w);
    float z = abs(q.z);
    float muzzle = smoothstep(0.5, -1.2, length((q - float3(8.8, -5.6, 0)) / float3(1, 0.85, 1.1)) - 4.2);
    float3 col = cat_base.rgb;
    if (kind == 1) {
        // The tabby M, running back over the skull, and lines off the outer eye.
        float crown = smoothstep(4.2, 6.4, q.y) * smoothstep(9.0, 7.0, q.x);
        float m = smoothstep(0.25, 0.75, cos(z * 1.75 - 0.25 * max(q.x, 0.0))) * smoothstep(7.2, 5.5, z);
        float stripe = q.y + 0.25 * (q.x - 3) + 1.4;
        float cheek = smoothstep(0.75, 0.25, min(abs(stripe), abs(stripe + 3.4))) * smoothstep(8.6, 9.6, z) * smoothstep(-6, -3, q.x);
        col = lerp(col, cat_mark.rgb, max(crown * m, cheek) * 0.9);
        float ring = smoothstep(1.7, 0.4, abs(length(float3(q.x, q.y, z) - eyeAt) - eyeR)) * smoothstep(1.0, 3.0, q.x);
        col = lerp(col, cat_light.rgb, max(muzzle * 0.95, 0.45 * ring));
    } else if (kind == 2) {
        float blaze = 0.7 + 0.32 * max(5.5 - q.y, 0.0);
        float w = smoothstep(0.35, -0.35, z - blaze) * smoothstep(3.0, 5.0, q.x) * smoothstep(8.5, 6.5, q.y);
        col = lerp(col, cat_light.rgb, max(max(w, muzzle), smoothstep(-5.5, -7, q.y) * smoothstep(-2.0, 1.0, q.x)));
    } else if (kind == 3) {
        float edge = 1.2 * (fuzz(q * 0.6) - 0.5);
        float top = smoothstep(-0.4, 0.4, q.y + edge - 0.6 - 0.25 * max(q.x - 3, 0.0));
        col = lerp(col, cat_mark.rgb, top * smoothstep(1.3, 1.8, q.z + edge));
        col = lerp(col, cat_dark.rgb, top * smoothstep(1.6, 2.1, -q.z + edge));
    } else if (kind == 4) {
        col = brindle(q * 1.4 + 11);
        col = lerp(col, cat_mark.rgb, 0.8 * smoothstep(0.5, 0.0, abs(q.z - 1.0) - 0.9) * smoothstep(2, 5, q.x) * smoothstep(-2, 1, q.y));
    } else if (kind == 5) {
        float mask = smoothstep(10.5, 4.5, length((q - float3(9.6, -2.6, 0)) * float3(0.8, 0.95, 1)));
        float ear = smoothstep(9.0, 12.0, q.y);
        col = lerp(col, cat_mark.rgb, max(mask, ear));
    } else col = lerp(col, cat_light.rgb, 0.7 * muzzle);
    return col;
}

struct Skin { float3 color; float3 grain; float gloss; float fur; float glint; };

Skin skinAt(float3 p, float3 n, uint parts) {
    Skin s;
    s.gloss = 0; s.fur = 1; s.glint = 0;
    // Each part votes by how close it is, so colours blend where parts join.
    float3 sum = 0, grain = 0;
    float total = 0;
    {
        float best = 1e5; float t = 0; float3 off = 0, axis = 0;
        [loop] for (int i = 0; i < 3; i++) {
            float2 b = bone(p, cat_spine[i], cat_spine[i + 1]);
            if (b.x < best) {
                best = b.x;
                t = i == 0 ? b.y * 0.4 : i == 1 ? 0.4 + b.y * 0.4 : 0.8 + b.y * 0.2;
                axis = normalize(cat_spine[i + 1].xyz - cat_spine[i].xyz);
                off = p - lerp(cat_spine[i].xyz, cat_spine[i + 1].xyz, b.y);
            }
        }
        off = normalize(off + 1e-4);
        float3 dorsal = normalize(cross(cat_bodyR.xyz, axis));
        float up = dot(off, dorsal), side = dot(off, cat_bodyR.xyz), w = exp(-1.1 * max(best, 0.0));
        sum += w * trunkCoat(t, up, side); total += w;
        grain += w * float3(t * 26, up * 26, side * 26);
    }
    [loop] for (int i = 0; i < 4; i++) {
        if (!(parts & (1u << i))) continue;
        float best = 1e5, t = 0; float3 off = 0;
        [loop] for (int j = 0; j < 3; j++) {
            float2 b = bone(p, cat_leg[i * 4 + j], cat_leg[i * 4 + j + 1]);
            if (b.x < best) { best = b.x; t = (j + b.y) / 3; off = p - lerp(cat_leg[i * 4 + j].xyz, cat_leg[i * 4 + j + 1].xyz, b.y); }
        }
        if (best > 5) continue;
        float w = exp(-1.4 * max(best, 0.0)) * (cat_bodyF.w == 3 ? 4 * smoothstep(0.22, 0.34, t + 0.1 * (fuzz(p * 0.4) - 0.5)) : smoothstep(0.0, 0.22, t));
        float sideSign = (i & 1) == 0 ? 1 : -1;
        float inner = smoothstep(0.1, 0.8, -sideSign * dot(normalize(off + 1e-4), cat_bodyR.xyz));
        float3 o = float3(dot(off, cat_bodyF.xyz), dot(off, cat_bodyR.xyz), 0);
        sum += w * legCoat(t, i, inner, o); total += w;
        grain += w * float3(t * 20, o.xy * 2.4);
    }
    if (parts >> 6) {
        float best = 1e5, t = 0; float3 off = 0;
        [loop] for (int i = 0; i < 9; i++) {
            float2 b = bone(p, cat_tail[i], cat_tail[i + 1]);
            if (b.x < best) { best = b.x; t = (i + b.y) / 9; off = p - lerp(cat_tail[i].xyz, cat_tail[i + 1].xyz, b.y); }
        }
        float w = exp(-2.2 * max(best, 0.0)) * smoothstep(0.0, 0.1, t);
        sum += w * tailCoat(t, off.y); total += w;
        grain += w * float3(t * 30, off.xy * 2.4);
    }
    float3 q = toHead(p);
    float hd = 1e3;
    [branch] if (length(p - cat_headBounds.xyz) < cat_headBounds.w + 2) hd = headShape(q);
    [branch] if (hd < 6) {
        float hw = 3 * exp(-1.3 * max(hd, 0.0));
        sum += hw * headCoat(q); total += hw;
        grain += hw * float3(length(q) * 0.7, atan2(q.y, q.x + 14) * 34, q.z * 2.2);
    }
    s.color = sum / total;
    s.grain = grain / total;

    [branch] if (hd < 1.2) {
        float side = q.z < 0 ? -1 : 1;
        float3 m = float3(q.x, q.y, abs(q.z));
        // Ear lining.
        float2 ear = earShape(m, cat_bodyU.w);
        float lining = smoothstep(0.7, 0.1, ear.y) * smoothstep(7.5, 9.5, m.y);
        s.color = lerp(s.color, lerp(float3(0.88, 0.46, 0.42), s.color, 0.25), lining * 0.9);

        // Nose leather and mouth.
        float nose = smoothstep(0.25, -0.15, max(abs(m.y + 3.0) - 0.85, m.z - (1.25 + 0.62 * (m.y + 3.0)))) * smoothstep(9.2, 9.8, m.x);
        float open = cat_ground.w;
        float philtrum = smoothstep(0.34, 0.12, m.z) * smoothstep(-5.9, -5.6, m.y) * smoothstep(-3.6, -3.9, m.y) * smoothstep(8.2, 9.2, m.x);
        float lip = smoothstep(0.42, 0.12, abs(m.y + 5.7 + 0.85 * sin(min(m.z, 3.2) * 1.12))) * smoothstep(3.1, 2.7, m.z) * smoothstep(6.0, 7.4, m.x);
        s.color = lerp(s.color, s.color * 0.22, max(philtrum, lip) * 0.8);
        if (open > 0.05) {
            float2 o = float2(m.z / 2.5, (m.y + 6.3 + 1.4 * open) / (0.4 + 2.1 * open));
            float hole = smoothstep(1.05, 0.9, length(o)) * smoothstep(4.8, 6.0, m.x);
            float tongue = smoothstep(0.1, -0.2, o.y) * smoothstep(0.75, 0.6, abs(o.x));
            s.color = lerp(s.color, lerp(float3(0.10, 0.015, 0.02), float3(0.72, 0.22, 0.24), tongue), hole);
            s.fur *= 1 - hole;
        }
        s.color = lerp(s.color, cat_nose.rgb, nose);
        if (cat_bodyR.w > 0.05) {
            float wet = smoothstep(0.35, 0.1, tongueShape(q, cat_bodyR.w)) * smoothstep(8.8, 9.6, q.x);
            s.color = lerp(s.color, float3(0.80, 0.27, 0.30), wet);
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
            float open = max(cat_ground.z, 0.0), shut = 1 - open, happy = saturate(-cat_ground.z);
            b -= 0.12 * a * open + shut * lerp(-0.30 + 0.62 * a * a, 0.16 - 0.62 * a * a, happy);
            float reach = 0.90, room = saturate(1 - (a * a) / (reach * reach));
            float lid = open * 0.84 * pow(room, 0.5) - abs(b) ;
            float facing = step(0.2, dot(e, axis));
            float rim = smoothstep(-0.15 - 0.03 * shut, -0.05, lid) * facing * smoothstep(reach + 0.1, reach - 0.1, abs(a));
            // On dark fur a closed eye needs a lighter line to show at all.
            float dark = smoothstep(0.10, 0.03, dot(s.color, float3(0.3, 0.6, 0.1))) * smoothstep(0.6, 1.0, shut);
            s.color = lerp(s.color, lerp(float3(0.018, 0.014, 0.014), float3(0.23, 0.21, 0.21), dark), rim * 0.92);
            float inside = smoothstep(0.0, 0.05, lid) * facing;
            if (inside > 0) {
                float2 g = float2(a - side * cat_headF.w * 0.16, b - cat_headU.w * 0.12);
                float r = length(g);
                float3 iris = cat_eye.rgb * lerp(1.35, 0.55, smoothstep(0.30, 0.80, r) * (0.55 + 0.45 * smoothstep(-0.5, 0.4, g.y)));
                iris *= 0.85 + 0.3 * fuzz(float3(atan2(g.y, g.x) * 7, r * 3, 1));
                iris = lerp(iris, float3(0.02, 0.02, 0.02), smoothstep(0.76, 0.86, r));
                float pupil = smoothstep(1.08, 0.92, length(g / float2(0.53, 0.62)));
                s.color = lerp(s.color, lerp(iris, float3(0.006, 0.006, 0.006), pupil), inside);
                s.gloss = max(s.gloss, inside);
                s.fur *= 1 - inside;
                // Catchlights sit beside the pupil whichever way the head turns.
                float3 ev = cat_headF.xyz * e.x + cat_headU.xyz * e.y + cat_headR.xyz * e.z * side;
                float3 av = cat_headF.xyz * axis.x + cat_headU.xyz * axis.y + cat_headR.xyz * axis.z * side;
                s.glint = inside * max(smoothstep(0.958, 0.970, dot(ev, normalize(av + float3(-0.30, 0.36, 0)))),
                                   0.6 * smoothstep(0.986, 0.991, dot(ev, normalize(av + float3(0.30, -0.30, 0)))));
            }
        }
    }
    // Creases between the toes.
    [loop] for (int j = 0; j < 4; j++) {
        float3 d = p - cat_leg[j * 4 + 3].xyz;
        float3 b = float3(dot(d, cat_pawF[j].xyz), dot(d, cat_pawU[j].xyz), dot(d, cat_bodyR.xyz));
        if (length(b) < 8 && b.x > 2.2) {
            float crease = smoothstep(0.42, 0.1, min(abs(b.z), abs(abs(b.z) - 1.9))) * smoothstep(2.6, 4.2, b.x) * smoothstep(2.6, 1.4, b.y);
            s.color *= 1 - 0.6 * crease;
        }
    }
    return s;
}

// --- Light

float3 shade(float3 p, uint parts) {
    float3 n = normalAt(p, 0.25, parts);
    Skin s = skinAt(p, n, parts);
    // Fur: strands lie along the body, tilting the surface and varying its tone.
    float strand = fuzz(s.grain * float3(0.55, 1.5, 1.5)), fine = fuzz(s.grain * float3(1.1, 3.2, 3.2) + 7);
    float3 tilt = float3(strand, fine, fuzz(s.grain * float3(0.6, 1.7, 1.7) + 31)) - 0.5;
    float3 fn = normalize(n + tilt * 0.38 * s.fur);
    float3 col = s.color * (1 + s.fur * (0.24 * (strand - 0.5) + 0.14 * (fine - 0.5)));

    float3 L = normalize(float3(-0.42, 0.78, 0.62));
    float ao = saturate(0.32 + 0.68 * map(p + n * 2.2, parts) / 2.2) * saturate(0.45 + 0.55 * mapSoft(p + n * 6) / 6);
    float shadow = 1;
    [loop] for (float t = 2.0; t < 22; t *= 1.75) shadow = min(shadow, 0.25 + 3.2 * mapSoft(p + n * 0.8 + L * t) / t);
    shadow = saturate(shadow);
    float wrap = saturate((dot(fn, L) + 0.55) / 1.55);
    float sky = 0.5 + 0.5 * dot(fn, normalize(float3(0, 1, 0.25)));
    float3 light = float3(1.0, 0.95, 0.88) * 1.02 * wrap * lerp(0.35, 1.0, shadow) + float3(0.47, 0.48, 0.51) * lerp(0.55, 1.05, sky) * ao;
    float3 result = col * light;
    // Light scattering through the fur's edge; keeps dark coats readable on dark screens.
    float rim = pow(saturate(1 - n.z), 2.6);
    result += s.fur * rim * (0.35 * col + 0.045) * (0.6 + 0.6 * sky) * ao;
    float3 H = normalize(L + float3(0, 0, 1));
    result += s.fur * 0.05 * pow(saturate(dot(fn, H)), 14) * shadow;
    // The wet highlight on the eyes and nose.
    float hot = pow(saturate(dot(n, normalize(float3(-0.28, 0.42, 0.86)))), 60);
    result += s.gloss * (hot * 0.12 + 0.05 * sky);
    result = lerp(result, float3(1, 1, 1), s.glint);
    return result;
}

float segment2(float2 p, float2 a, float2 b, out float h) {
    float2 pa = p - a, ba = b - a;
    h = saturate(dot(pa, ba) / max(dot(ba, ba), 1e-4));
    return length(pa - ba * h);
}

float4 catFragment(Tile tile) : SV_Target {
    float unit = cat_screen.z;
    float2 v = (float2(tile.pos.x, cat_screen.y - tile.pos.y) - cat_ground.xy) * unit;
    float4 result = 0;

    // Shadow on the ground.
    float3 g = groundAt(v);
    float2 under = underBody(g);
    float soft = smoothstep(21, 2, under.x) * 0.30 * saturate(1 - under.y);
    float contact = 0;
    [branch] if ((tile.above & 0x7FFF) != 0) contact = 0.42 * pow(smoothstep(4.0, -1.0, map(g + cat_bodyU.xyz * 1.6, tile.above)), 1.6);
    result.a = 1 - (1 - soft) * (1 - contact);

    uint parts = tile.parts & 0x7FFF;
    bool extras = tile.parts >> 15;
    float cover = 0, zn = -1e3;
    [branch] if (parts) {
        float z = tile.depth.x, nearest = 1e5; bool hit = false;
        [loop] for (int i = 0; i < 64 && z > tile.depth.y; i++) {
            float d = map(float3(v, z), parts);
            if (d < nearest) { nearest = d; zn = z; }
            if (d < 0.06) { hit = true; break; }
            z -= max(d * 0.88, 0.06);
        }
        float3 p = float3(v, zn);
        // Rays that just miss still catch the tips of the fur.
        float tips = 0.7 + 1.1 * fuzz(float3(v * 1.3, 3));
        cover = hit ? 1 : 1 - smoothstep(0.0, max(tips, unit), nearest);
        [branch] if (cover > 0.01) {
            float3 col = pow(saturate(shade(p, parts)), 1 / 2.2);
            result = float4(col * cover, cover) + result * (1 - cover);
        }
    }
    if (extras) {
        [loop] for (int i = 0; i < 6; i++) {
            float4 a = cat_whisker[i * 2], b = cat_whisker[i * 2 + 1];
            float h, d = segment2(v, a.xy, b.xy, h);
            float w = lerp(0.22, 0.08, h), k = saturate((w + unit * 0.5 - d) / unit) * min(1.0, w * 2 / unit) * 0.8;
            if (k > 0 && (cover < 0.5 || lerp(a.z, b.z, h) > zn - 0.6)) result = float4(float3(0.93, 0.93, 0.93) * k, k) + result * (1 - k);
        }
    }

    // Hearts and Zs.
    [loop] for (int i = 0; i < 4 && extras; i++) {
        float4 f = cat_puff[i];
        if (f.w == 0) continue;
        float2 q = (v - f.xy) / f.z;
        if (length(q) > 14) continue;
        float aa = unit / f.z, k; float3 col;
        if (f.w < 0) {
            float2 h = float2(abs(q.x), q.y + 6) / 11.5;
            float2 m = 0.5 * max(h.x + h.y, 0.0);
            float d = h.x + h.y > 1 ? length(h - float2(0.25, 0.75)) - 0.3535
                : sqrt(min(dot(h - float2(0, 1), h - float2(0, 1)), dot(h - m, h - m))) * sign(h.x - h.y);
            k = saturate(0.5 - d * 11.5 / aa); col = float3(0.93, 0.33, 0.42);
        } else {
            float h, d = segment2(q, float2(-4, 5), float2(4, 5), h);
            d = min(d, min(segment2(q, float2(4, 5), float2(-4, -5), h), segment2(q, float2(-4, -5), float2(4, -5), h)));
            k = saturate(0.5 - (d - 2.4) / aa); col = lerp(float3(1, 1, 1), float3(0.35, 0.45, 0.75), saturate(0.5 - (d - 1.1) / aa));
        }
        k *= abs(f.w);
        result = float4(col * k, k) + result * (1 - k);
    }
    return result;
}

// --- Enlarging, for big cats on dense screens or slow graphics chips

Texture2D<float4> picture : register(t1);

float4 stretchVertex(uint corner : SV_VertexID) : SV_Position { return float4(corner == 1 ? 3 : -1, corner == 2 ? 3 : -1, 0, 1); }

/// `cat_tileSide.yz`: one over the size being drawn, px.
float4 stretchFragment(float4 pos : SV_Position) : SV_Target { return picture.SampleLevel(blend, pos.xy * cat_tileSide.yz, 0); }
