#version 330
// Original Starfall: a clear deep night with the Milky Way overhead and a meteor shower whose
// streaks all leave one radiant, as a real shower does.
in vec3 skyDirection;
layout(std140) uniform SkyPalette {
    vec4 VisualsTimeResolution;
    vec4 VisualsColorAlpha;
    vec4 VisualsMotion;
    vec4 VisualsCamera;
    vec4 VisualsRay0; vec4 VisualsRay1; vec4 VisualsRay2;
    vec4 VisualsUnused3; vec4 VisualsUnused4; vec4 VisualsUnused5;
};

out vec4 fragColor;

const float TAU = 6.28318531;
const int METEORS = 22;
const vec3 HAZE = vec3(0.040, 0.070, 0.134);
// Unit normal of the galactic plane, its bright center direction and the shower's radiant.
const vec3 GALAXY = vec3(0.55708601, 0.37139068, -0.74278135);
const vec3 CORE = vec3(0.72546987, 0.21764096, 0.65292288);
const vec3 RADIANT = vec3(-0.35634832, 0.81451045, 0.45816213);

// Integer lattice hash: exact for any cell, so hours of drift never turn blocky.
vec3 hash33(ivec3 cell) {
    uvec3 v = uvec3(cell) * 1664525u + 1013904223u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    return vec3(v) * (1.0 / 4294967295.0);
}

float noise3(vec3 x) {
    vec3 cell = floor(x), f = x - cell;
    f = f * f * (3.0 - 2.0 * f);
    ivec3 i = ivec3(cell);
    vec3 a = hash33(i), b = hash33(i + ivec3(1, 0, 0)), c = hash33(i + ivec3(0, 1, 0)), e = hash33(i + ivec3(1, 1, 0));
    vec3 a1 = hash33(i + ivec3(0, 0, 1)), b1 = hash33(i + ivec3(1, 0, 1)), c1 = hash33(i + ivec3(0, 1, 1)), e1 = hash33(i + ivec3(1, 1, 1));
    return mix(mix(mix(a.x, b.x, f.x), mix(c.x, e.x, f.x), f.y), mix(mix(a1.x, b1.x, f.x), mix(c1.x, e1.x, f.x), f.y), f.z);
}

const mat3 OCTAVE = mat3(0.00, 0.80, 0.60, -0.80, 0.36, -0.48, -0.60, -0.48, 0.64);

float fbm(vec3 p, int octaves) {
    float sum = 0.0, amp = 0.5, total = 0.0;
    for (int i = 0; i < octaves; i++) {
        sum += amp * noise3(p); total += amp;
        p = OCTAVE * p * 2.07 + 5.3;
        amp *= 0.52;
    }
    return sum / total;
}

// Round point stars. Each star is moved onto the unit sphere and dropped when that leaves its own
// cell, so none is stretched or cut by the lattice.
vec3 starLayer(vec3 d, float cells, float density, float size, float t, float pixel, int seed) {
    ivec3 id = ivec3(floor(d * cells));
    vec3 a = hash33(id + ivec3(seed, seed * 3, seed * 7));
    if (a.x > density) return vec3(0.0);
    vec3 b = hash33(id + ivec3(seed * 5 + 91, seed, 17));
    vec3 center = normalize(vec3(id) + 0.2 + 0.6 * b);
    vec3 inside = center * cells - vec3(id);
    if (any(lessThan(inside, vec3(0.12))) || any(greaterThan(inside, vec3(0.88)))) return vec3(0.0);
    float magnitude = a.y * a.y * a.y * a.y;
    float own = size * (0.72 + 0.6 * magnitude);
    float radius = max(own, pixel * 0.75);
    float r = length(d - center);
    float edge = 1.0 - smoothstep(0.06, 0.12, r * cells);
    float light = exp(-(r * r) / (radius * radius)) * min(1.0, own * own / (radius * radius) * 1.6);
    light += exp(-r / (radius * 2.6)) * 0.16 * magnitude;
    float twinkle = 0.84 + 0.16 * sin(t * (0.9 + 2.1 * a.z) + a.y * 61.0);
    vec3 tint = mix(vec3(1.0, 0.80, 0.60), vec3(0.66, 0.80, 1.0), smoothstep(0.15, 0.75, a.z));
    return tint * light * edge * (0.20 + 2.3 * magnitude) * twinkle;
}

vec3 meteors(vec3 d, float t, float pixel, vec3 accent) {
    float theta = acos(clamp(dot(d, RADIANT), -1.0, 1.0));
    vec3 side = normalize(cross(RADIANT, vec3(0.0, 0.0, 1.0)));
    vec3 other = cross(RADIANT, side);
    vec3 sum = vec3(0.0);
    for (int i = 0; i < METEORS; i++) {
        vec3 fixed_ = hash33(ivec3(i * 13 + 7, 51, 3));
        float period = mix(3.0, 7.0, fixed_.x);
        float cycle = t / period + fixed_.y * 19.0;
        float shower = floor(cycle);
        float age = (cycle - shower) * period;
        vec3 a = hash33(ivec3(i * 29 + 5, int(shower), 11));
        vec3 b = hash33(ivec3(i * 31 + 3, int(shower), 23));
        float life = mix(0.7, 1.35, a.z);
        if (age > life + 0.7) continue;

        float around = a.x * TAU;
        vec3 travel = side * cos(around) + other * sin(around);
        vec3 wall = cross(RADIANT, travel);
        float off = abs(dot(d, wall));
        if (off > 0.03 || dot(d, travel) < 0.0) continue;

        float fireball = step(0.86, b.z);
        float start = mix(0.16, 1.15, a.y);
        float run = mix(0.35, 0.80, b.x) * (1.0 + 0.35 * fireball);
        float progress = clamp(age / life, 0.0, 1.0);
        float head = start + run * progress;
        float behind = head - theta;
        float tail = run * (0.55 + 0.25 * b.y);
        if (behind < -0.03 || behind > tail) continue;

        float along = clamp(behind / tail, 0.0, 1.0);
        float burn = smoothstep(0.0, 0.18, progress) * (1.0 - smoothstep(0.82, 1.0, progress));
        float glowing = age > life ? exp(-(age - life) * 6.5) : 1.0;
        float own = (0.00165 + 0.0014 * fireball) * (1.0 - 0.72 * along);
        float width = max(own, pixel * 0.65);
        float streak = exp(-(off * off) / (width * width)) * min(1.0, own / width * 1.3);
        float sheath = exp(-off / (width * 3.6)) * 0.14 * (1.0 - smoothstep(0.012, 0.028, off));
        float fade = (1.0 - along) * (1.0 - along) * smoothstep(-0.0015, 0.003, behind);
        float growth = smoothstep(0.0, 0.10, theta - start);
        vec3 tone = mix(vec3(1.0, 0.98, 0.94), vec3(0.42, 0.95, 0.86), smoothstep(0.02, 0.30, along));
        tone = mix(tone, mix(vec3(0.42, 0.55, 1.0), accent, 0.5), smoothstep(0.25, 0.9, along));
        float r = length(vec2(behind, off));
        float size = max(0.0021 + 0.0016 * fireball, pixel * 0.9);
        float point = exp(-(r * r) / (size * size)) * 1.9 + exp(-r / (size * 3.2)) * 0.34 * (1.0 - smoothstep(0.010, 0.028, r));
        sum += tone * (streak + sheath) * fade * growth * glowing * mix(0.55, 1.0, burn) * (2.1 + 1.4 * fireball);
        sum += vec3(1.0, 0.98, 0.93) * point * burn * (1.0 + 0.8 * fireball);
    }
    return sum;
}

void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    float pixel = min(2.0 * tan(radians(clamp(VisualsCamera.z, 1.0, 175.0)) * 0.5) / max(VisualsTimeResolution.z, 1.0), 0.08);
    float gain = VisualsMotion.z * 100.0;
    float detail = clamp(VisualsMotion.y * 0.2, 0.2, 4.0);
    vec3 accent = VisualsColorAlpha.rgb;
    float top = max(accent.r, max(accent.g, accent.b));
    float saturation = (top - min(accent.r, min(accent.g, accent.b))) / max(top, 0.05);
    vec3 hue = accent / max(top, 0.05);
    float themed = smoothstep(0.12, 0.6, saturation);

    float up = max(d.y, 0.0);
    vec3 color = mix(vec3(0.044, 0.082, 0.160), vec3(0.012, 0.019, 0.058), smoothstep(0.0, 0.62, up));

    float latitude = dot(d, GALAXY);
    float toCore = dot(d, CORE) * 0.5 + 0.5;
    float bulge = toCore * toCore * toCore;
    float density = exp(-latitude * latitude / 0.055);
    float veil = 1.0;
    if (d.y > -0.05 && abs(latitude) < 0.46) {
        vec3 q = d * 2.6 * detail;
        float drift = t * 0.0025;
        float broad = fbm(q + vec3(drift, 0.0, 7.0), 3);
        float bent = latitude + (broad - 0.5) * 0.16;
        float width = mix(0.115, 0.20, bulge);
        float glow = exp(-bent * bent / (width * width));
        float clumps = fbm(d * 7.5 * detail + broad * 1.8 + vec3(0.0, drift, 3.0), 4);
        // The Great Rift: dust that splits the band lengthwise and frays at its edges.
        float lane = exp(-pow((bent - 0.018 + 0.05 * (clumps - 0.5)) / (0.050 + 0.030 * broad), 2.0));
        float dust = lane * smoothstep(0.36, 0.62, broad * 0.45 + clumps * 0.62);
        float lump = smoothstep(0.24, 0.78, clumps);
        float cloud = glow * lump * (0.55 + 0.9 * lump) * mix(0.95, 1.75, bulge);
        vec3 cool = mix(vec3(0.34, 0.48, 0.92), hue * 0.78, themed * 0.75);
        vec3 warm = mix(vec3(1.10, 0.84, 0.78), mix(hue, vec3(1.0, 0.82, 0.70), 0.62), themed * 0.6);
        vec3 milk = mix(cool, warm, clamp(bulge * glow * glow * 1.05, 0.0, 0.85));
        vec3 rose = mix(vec3(0.96, 0.30, 0.62), hue, themed * 0.6);
        float pocket = smoothstep(0.60, 0.82, clumps) * glow * smoothstep(0.42, 0.66, broad);
        color += (milk * (cloud * 0.62 + glow * 0.085) + rose * pocket * 0.26) * (1.0 - 0.84 * dust) * gain * smoothstep(0.0, 0.28, d.y);
        veil = 1.0 - 0.72 * dust;
    }

    vec3 stars = starLayer(d, 24.0, 0.42, 0.00135, t, pixel, 3) * 1.25
        + starLayer(d.yzx, 47.0, 0.36, 0.00095, t, pixel, 7)
        + starLayer(d.zxy, 88.0, 0.22 + 0.30 * density, 0.00070, t, pixel, 13)
        + starLayer(d.yxz, 150.0, 0.10 + 0.48 * density, 0.00055, t, pixel, 19) * 0.9;
    color += stars * veil * 1.35 * smoothstep(0.0, 0.20, d.y);
    color += meteors(d, t, pixel, mix(vec3(0.55, 0.60, 1.0), hue, themed)) * gain * smoothstep(0.0, 0.10, d.y);

    vec3 haze = HAZE + hue * themed * 0.012 * gain;
    color = mix(color, haze, 1.0 - smoothstep(-0.03, 0.10, d.y));
    color = 1.0 - exp(-color * 1.25);
    fragColor = vec4(color, VisualsColorAlpha.a);
}
