#version 330
// Original Starlight Veil: luminous twilight-azure celestial dome, tilted Milky Way veil,
// four anti-aliased 3D star layers and optical four-point diffraction hero stars.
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

const float PI = 3.14159265;
const float TAU = 6.28318531;
const float GOLDEN_ANGLE = 2.39996323;

// Orthogonal rotations keep each 3D star lattice independent with zero axis alignment.
const mat3 ROT1 = mat3( 0.36,  0.48, -0.80, -0.80,  0.60,  0.00,  0.48,  0.64,  0.60);
const mat3 ROT2 = mat3(-0.60,  0.80,  0.00, -0.48, -0.36,  0.80,  0.64,  0.48,  0.60);
const mat3 ROT3 = mat3( 0.00,  0.80,  0.60, -0.80,  0.36, -0.48, -0.60, -0.48,  0.64);
const mat3 OCTAVE = mat3(0.00, 0.80, 0.60, -0.80, 0.36, -0.48, -0.60, -0.48, 0.64);

float hash11(float p) {
    p = fract(p * 0.1031);
    p *= p + 33.33;
    p *= p + p;
    return fract(p);
}

vec3 hash33(vec3 p) {
    p = fract(p * vec3(0.1031, 0.1030, 0.0973));
    p += dot(p, p.yxz + 33.33);
    return fract((p.xxy + p.yxx) * p.zyx);
}

float hash13(vec3 p) {
    p = fract(p * 0.1031);
    p += dot(p, p.zyx + 31.32);
    return fract((p.x + p.y) * p.z);
}

float noise3(vec3 x) {
    vec3 i = floor(x);
    vec3 f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    return mix(
        mix(mix(hash13(i), hash13(i + vec3(1.0, 0.0, 0.0)), f.x),
            mix(hash13(i + vec3(0.0, 1.0, 0.0)), hash13(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
        mix(mix(hash13(i + vec3(0.0, 0.0, 1.0)), hash13(i + vec3(1.0, 0.0, 1.0)), f.x),
            mix(hash13(i + vec3(0.0, 1.0, 1.0)), hash13(i + vec3(1.0, 1.0, 1.0)), f.x), f.y),
        f.z);
}

float fbm3(vec3 p) {
    float sum = 0.0;
    float amp = 0.5;
    for (int i = 0; i < 3; i++) {
        sum += amp * noise3(p);
        p = OCTAVE * p * 2.04;
        amp *= 0.5;
    }
    return sum;
}

// Harmonious luminance-preserving theme shift; mirrors VisualsSkyHorizon.tintScale.
vec3 tintScale(vec3 accent, float strength) {
    float peak = max(accent.r, max(accent.g, accent.b));
    vec3 norm = accent / max(peak, 0.05);
    float lum = dot(norm, vec3(0.2126, 0.7152, 0.0722));
    vec3 balanced = clamp(norm / max(lum, 0.35), vec3(0.65), vec3(1.35));
    return mix(vec3(1.0), balanced, strength);
}

void tangentFrame(vec3 c, out vec3 right, out vec3 up) {
    vec3 ref = abs(c.y) > 0.92 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
    right = normalize(cross(ref, c));
    up = cross(c, right);
}

vec3 blackbodyTint(float seed) {
    if (seed < 0.28) return vec3(1.0, 0.88, 0.68);
    if (seed > 0.68) return vec3(0.74, 0.89, 1.0);
    return vec3(0.96, 0.98, 1.0);
}

// One isotropic 3D sphere-shell star layer: exact circular dots with zero pole pinching or seams.
vec3 starLayer(vec3 dir, float cells, float threshold, float sizeScale, float gain, float t, float pixel, float seed) {
    vec3 p = dir * cells + vec3(seed * 13.7, seed * 7.3, seed * 19.1);
    vec3 id = floor(p);
    vec3 f = fract(p);
    vec3 rn = hash33(id + seed * 3.17);
    if (rn.x > threshold) return vec3(0.0);

    vec3 rn2 = hash33(id + vec3(17.3, 41.9, 9.7) + seed);
    vec3 pos = 0.24 + 0.52 * rn2;
    float dCell = length(f - pos);
    float mask = 1.0 - smoothstep(0.13, 0.24, dCell);
    if (mask <= 0.0) return vec3(0.0);

    float ang = dCell / cells;
    float size = mix(0.0010, 0.0024, rn.y) * sizeScale;
    float rad = max(size, pixel * 0.72);
    float twinkle = 0.78 + 0.22 * sin(t * (0.9 + 1.6 * rn.z) + rn.y * 67.0 + seed * 11.0);
    float core = exp(-(ang * ang) / (rad * rad)) * min(1.0, size / rad);
    float halo = exp(-ang / (rad * 3.2)) * 0.18 * rn.y;
    float mag = mix(0.45, 1.55, rn.z * rn.z);
    return blackbodyTint(rn2.x) * (core + halo) * mag * twinkle * mask * gain;
}

// Curated upper-dome hero stars with crisp unclipped four-point optical diffraction crosses.
vec3 heroStars(vec3 d, float t, float pixel) {
    vec3 sum = vec3(0.0);
    for (int i = 0; i < 16; i++) {
        float fi = float(i);
        float el = mix(0.20, 1.34, fract((fi + 0.5) / 16.0 + 0.11 * hash11(fi * 5.7 + 1.3)));
        float az = fi * GOLDEN_ANGLE + 0.65;
        vec3 c = vec3(sin(az) * cos(el), sin(el), cos(az) * cos(el));
        float cosine = dot(d, c);
        if (cosine < 0.965) continue;

        vec3 right, up;
        tangentFrame(c, right, up);
        float roll = hash11(fi * 9.3 + 2.1) * 0.55;
        float cr = cos(roll), sr = sin(roll);
        vec2 raw = vec2(dot(d, right), dot(d, up));
        vec2 q = vec2(cr * raw.x - sr * raw.y, sr * raw.x + cr * raw.y);
        float r = length(q);

        float scale = mix(0.75, 1.25, hash11(fi * 7.1 + 4.3));
        float coreRad = max(0.0020 * scale, pixel * 0.85);
        float armW = max(0.00105 * scale, pixel * 0.52);
        float armLen = 0.036 * scale;
        float diagLen = 0.014 * scale;

        float pulse = 0.86 + 0.14 * sin(t * (0.85 + 0.65 * hash11(fi * 3.1)) + fi * 4.7);
        float edgeFade = smoothstep(0.965, 0.992, cosine);
        float core = exp(-(r * r) / (coreRad * coreRad)) * 2.2;
        float halo = exp(-r / (0.011 * scale)) * 0.42;
        float crossArms = exp(-abs(q.y) / armW) * exp(-abs(q.x) / armLen)
                        + exp(-abs(q.x) / armW) * exp(-abs(q.y) / armLen);
        vec2 diag = vec2(q.x + q.y, q.x - q.y) * 0.70710678;
        float diagArms = exp(-abs(diag.y) / (armW * 0.85)) * exp(-abs(diag.x) / diagLen)
                       + exp(-abs(diag.x) / (armW * 0.85)) * exp(-abs(diag.y) / diagLen);

        vec3 tint = blackbodyTint(hash11(fi * 11.7 + 0.9));
        vec3 whiteCore = vec3(1.0, 0.99, 0.97);
        sum += (whiteCore * core + tint * (halo + crossArms * 0.68 + diagArms * 0.26)) * pulse * edgeFade;
    }
    return sum;
}

void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    vec3 accent = max(VisualsColorAlpha.rgb, vec3(0.05));
    float h = clamp(d.y, -1.0, 1.0);
    float fov = clamp(VisualsCamera.z, 1.0, 175.0);
    float pixel = min(2.0 * tan(radians(fov) * 0.5) / max(VisualsTimeResolution.z, 1.0), 0.08);

    // Bright luminous twilight-azure dome: silver-periwinkle horizon rising to royal-sapphire zenith.
    vec3 horizonSky = vec3(0.87, 1.27, 2.81);
    vec3 midSky = vec3(0.39, 0.66, 1.54);
    vec3 zenithSky = vec3(0.175, 0.329, 0.821);
    vec3 sky = mix(horizonSky, midSky, smoothstep(0.0, 0.34, h));
    sky = mix(sky, zenithSky, smoothstep(0.28, 0.96, h));

    // Crisp atmospheric silver-cyan scatter glow right above the horizon.
    float horizonGlow = exp(-max(h, 0.0) * 13.0) * smoothstep(-0.015, 0.015, h);
    sky += vec3(0.20, 0.28, 0.36) * horizonGlow;

    // Analytical tilted great-circle Milky Way veil sweeping gracefully across the upper dome.
    vec3 galNormal = normalize(vec3(0.56, 0.52, 0.645));
    vec3 galRight, galForward;
    tangentFrame(galNormal, galRight, galForward);
    float galLat = dot(d, galNormal);
    vec3 galCoord = vec3(dot(d, galRight), dot(d, galForward), galLat);
    float drift = t * 0.008;

    float veilWave = 0.032 * sin(galCoord.x * 3.5 + galCoord.y * 2.1 + drift)
                   + 0.018 * cos(galCoord.x * 6.0 - galCoord.y * 4.5 - drift * 0.7);
    float lat = galLat + veilWave;

    float broadBand = exp(-lat * lat * 13.0);
    float coreSpine = exp(-lat * lat * 54.0);
    float filamentNoise = fbm3(d * 5.2 + vec3(drift, -drift * 0.6, drift * 0.4));
    float fineFilaments = fbm3(d * 11.5 + vec3(-drift * 0.9, drift * 0.5, 2.7));
    float filament = smoothstep(0.28, 0.82, filamentNoise * 0.65 + fineFilaments * 0.35);
    float rift = 1.0 - 0.34 * exp(-pow(lat - 0.025 * (filamentNoise - 0.5), 2.0) * 170.0) * smoothstep(0.35, 0.72, fineFilaments);

    float veilFade = smoothstep(0.02, 0.24, h);
    vec3 veilColor = mix(vec3(0.34, 0.58, 0.98), vec3(0.76, 0.90, 1.0), coreSpine * 0.75 + filament * 0.25);
    veilColor += vec3(0.24, 0.16, 0.44) * broadBand * (1.0 - coreSpine) * 0.55;
    float veilStrength = (broadBand * 0.44 + coreSpine * 0.56 * filament) * rift * veilFade;
    sky += veilColor * veilStrength * 0.78;

    // Fine high-altitude stardust shimmer concentrated inside the Milky Way ribbon.
    float dustFade = smoothstep(0.06, 0.30, h) * (0.28 + 0.72 * broadBand);
    vec3 dust = starLayer(ROT3 * d, 196.0, 0.34, 0.68, 0.55, t * 0.85, pixel, 9.1);
    sky += dust * vec3(0.84, 0.93, 1.0) * dustFade;

    // Four anti-aliased multi-scale 3D star layers, richer along the galactic veil.
    float starMask = smoothstep(0.015, 0.22, h);
    float bandBoost = 1.0 + 0.55 * broadBand;
    vec3 stars = vec3(0.0);
    stars += starLayer(d,        30.0, 0.28, 1.25, 1.25, t,        pixel, 1.1);
    stars += starLayer(ROT1 * d, 54.0, 0.30, 0.98, 1.05, t * 0.95, pixel, 2.7);
    stars += starLayer(ROT2 * d, 88.0, 0.32, 0.82, 0.85, t * 0.90, pixel, 4.3);
    stars += starLayer(ROT3 * d, 140.0, 0.34, 0.70, 0.72, t * 0.85, pixel, 6.9);

    vec3 color = sky + stars * starMask * bandBoost + heroStars(d, t, pixel) * smoothstep(0.04, 0.18, h);

    // Seamless luminous silver-periwinkle mist below the horizon to match terrain fog.
    vec3 haze = vec3(0.84, 1.22, 2.65);
    color = mix(color, haze, 1.0 - smoothstep(-0.045, 0.01, h));

    color *= tintScale(accent, 0.22);
    color = 1.0 - exp(-max(color, vec3(0.0)));
    fragColor = vec4(color, VisualsColorAlpha.a);
}
