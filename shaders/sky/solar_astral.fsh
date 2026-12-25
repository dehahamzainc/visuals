#version 330
// Original Solar Astral: golden hour under an astral vault. A low sun lights streaked clouds and
// a sea of cloud below the horizon, while the upper sky deepens to indigo with stars and a faint veil.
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
// Pre-normalized normalize(vec3(0.58, 0.215, -0.785)).
const vec3 SUN_DIR = vec3(0.58030873, 0.21511445, -0.78541787);
const vec3 HAZE_AWAY = vec3(1.02, 0.56, 0.64);
const vec3 HAZE_SUN = vec3(1.62, 0.92, 0.50);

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

float noise2(vec2 x) {
    vec2 cell = floor(x), f = x - cell;
    f = f * f * (3.0 - 2.0 * f);
    ivec2 i = ivec2(cell);
    return mix(mix(hash33(ivec3(i, 5)).x, hash33(ivec3(i + ivec2(1, 0), 5)).x, f.x),
               mix(hash33(ivec3(i + ivec2(0, 1), 5)).x, hash33(ivec3(i + ivec2(1, 1), 5)).x, f.x), f.y);
}

const mat2 TURN = mat2(0.80, 0.60, -0.60, 0.80);

float clouds(vec2 p, int octaves) {
    float sum = 0.0, amp = 0.5, total = 0.0;
    for (int i = 0; i < octaves; i++) {
        sum += amp * noise2(p); total += amp;
        p = TURN * p * 2.11 + 3.7;
        amp *= 0.5;
    }
    return sum / total;
}

// Luminance-preserving theme shift; mirrors VisualsSkyHorizon.brightCelestial.
vec3 tintScale(vec3 accent, float strength) {
    float peak = max(accent.r, max(accent.g, accent.b));
    vec3 norm = accent / max(peak, 0.05);
    float lum = dot(norm, vec3(0.2126, 0.7152, 0.0722));
    vec3 balanced = clamp(norm / max(lum, 0.35), vec3(0.65), vec3(1.35));
    return mix(vec3(1.0), balanced, strength);
}

void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    vec3 accent = max(VisualsColorAlpha.rgb, vec3(0.05));
    float pixel = min(2.0 * tan(radians(clamp(VisualsCamera.z, 1.0, 175.0)) * 0.5) / max(VisualsTimeResolution.z, 1.0), 0.08);
    float up = max(d.y, 0.0);

    float sunCos = clamp(dot(d, SUN_DIR), -1.0, 1.0);
    float sunAngle = length(d - SUN_DIR);
    // 1 facing the sun, 0 facing away: the horizon runs from gold through rose to dusk violet.
    vec2 heading = d.xz / max(length(d.xz), 1e-4);
    float sunward = 0.5 + 0.5 * dot(heading, normalize(SUN_DIR.xz)) * smoothstep(0.0, 0.2, length(d.xz));
    float near = sunward * sunward;

    vec3 zenith = mix(vec3(0.040, 0.060, 0.230), vec3(0.060, 0.115, 0.360), near);
    vec3 high = mix(vec3(0.130, 0.160, 0.480), vec3(0.210, 0.360, 0.780), near);
    vec3 mid = mix(vec3(0.440, 0.310, 0.620), vec3(0.900, 0.640, 0.560), near);
    vec3 low = mix(vec3(0.960, 0.500, 0.620), vec3(1.800, 0.940, 0.420), near);
    vec3 color = mix(low, mid, smoothstep(0.0, 0.17, up));
    color = mix(color, high, smoothstep(0.09, 0.42, up));
    color = mix(color, zenith, smoothstep(0.32, 0.92, up));

    // Astral vault: a faint violet and teal veil with stars, strongest away from the sun.
    float vault = smoothstep(0.24, 0.70, up) * (1.0 - 0.75 * smoothstep(0.35, 0.95, sunCos));
    if (vault > 0.003) {
        float veil = fbm(d * 2.3 + vec3(t * 0.004, 0.0, 2.0), 4);
        float wisps = smoothstep(0.36, 0.86, veil);
        color += mix(vec3(0.22, 0.12, 0.46), vec3(0.08, 0.30, 0.46), smoothstep(0.46, 0.86, veil) * 0.75) * wisps * vault * 0.55;
        vec3 stars = starLayer(d, 24.0, 0.40, 0.00135, t, pixel, 3) * 1.3
            + starLayer(d.yzx, 47.0, 0.32, 0.00095, t, pixel, 7)
            + starLayer(d.zxy, 88.0, 0.26, 0.00070, t, pixel, 13) * 0.8;
        color += stars * vault * 1.5;
    }

    // Sun: hot disc, corona and wide scatter. The corona only breathes gently, with no spokes.
    float corona = exp(-sunAngle * 15.0) * 1.6 + exp(-sunAngle * 5.2) * 0.62 + exp(-sunAngle * 2.1) * 0.22;
    corona *= 1.0 + 0.035 * sin(t * 0.35);
    vec3 glow = mix(vec3(1.0, 0.50, 0.20), vec3(1.0, 0.84, 0.58), exp(-sunAngle * 5.0));
    float disc = 1.0 - smoothstep(0.026 - pixel, 0.026 + pixel, sunAngle);
    color += glow * corona;
    float ring = exp(-pow((sunAngle - 0.380) / 0.020, 2.0));
    color += vec3(1.0, 0.82, 0.62) * ring * 0.045;

    // Wind-streaked cloud on a flat layer. A second sample toward the sun lights the facing edges.
    if (d.y > 0.015) {
        vec2 plane = d.xz / (d.y + 0.10);
        vec2 wind = vec2(t * 0.010, t * 0.004);
        vec2 p = mat2(0.82, 0.57, -0.57, 0.82) * plane;
        p = p * vec2(0.42, 1.15) + wind;
        p += 0.55 * (noise2(p * 0.8 + 9.0) - 0.5);
        float body = clouds(p, 5);
        vec2 toSun = mat2(0.82, 0.57, -0.57, 0.82) * normalize(SUN_DIR.xz) * vec2(0.42, 1.15);
        float ahead = clouds(p + toSun * 0.16, 3);
        float density = smoothstep(0.47, 0.84, body) * smoothstep(0.015, 0.13, d.y) * (1.0 - 0.80 * smoothstep(0.30, 0.85, up));
        float lit = clamp(0.5 + (body - ahead) * 2.6, 0.0, 1.0);
        float thin = 1.0 - smoothstep(0.15, 0.95, density);
        vec3 shade = mix(vec3(0.300, 0.210, 0.440), vec3(0.740, 0.370, 0.360), near);
        vec3 edge = mix(vec3(1.050, 0.580, 0.620), vec3(2.300, 1.300, 0.620), near);
        vec3 cloud = mix(shade, edge, clamp(lit * 0.75 + thin * 0.35, 0.0, 1.0));
        cloud += vec3(1.0, 0.70, 0.36) * exp(-sunAngle * 4.5) * (0.5 + thin) * 0.9;
        color = mix(color, cloud, density * 0.82);
        disc *= 1.0 - 0.70 * density;
    }
    color += vec3(6.0, 5.0, 3.6) * disc;

    // Even haze at the horizon for terrain fog, then a cloud sea farther down.
    float below = 1.0 - smoothstep(-0.050, 0.075, d.y);
    vec3 far = mix(HAZE_AWAY, HAZE_SUN, near);
    vec3 sea = far;
    if (d.y < -0.10) {
        vec2 p = d.xz / (-d.y + 0.03) * 0.85 + vec2(t * 0.012, -t * 0.006);
        float tops = clouds(p, 4);
        float ahead = clouds(p + normalize(SUN_DIR.xz) * 0.22, 3);
        float lit = clamp(0.5 + (tops - ahead) * 2.4, 0.0, 1.0);
        vec3 deck = mix(vec3(0.330, 0.250, 0.480), mix(vec3(1.0, 0.66, 0.64), vec3(1.55, 0.95, 0.60), near), lit * smoothstep(0.25, 0.70, tops));
        sea = mix(far, deck, smoothstep(0.10, 0.36, -d.y));
    }
    color = mix(color, sea, below);

    color *= tintScale(accent, 0.18);
    color = 1.0 - exp(-max(color, vec3(0.0)) * 1.15);
    fragColor = vec4(color, VisualsColorAlpha.a);
}
