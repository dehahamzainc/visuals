#version 330
// Original Crystal Galaxy: high-key prismatic crystal-observatory sky with ice-lavender
// horizon, sapphire-violet vault, two opalescent prism-aurora arcs, faceted 3D diamond stars
// and delicate geometric constellation glints.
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

const mat3 ROT1 = mat3( 0.36,  0.48, -0.80, -0.80,  0.60,  0.00,  0.48,  0.64,  0.60);
const mat3 ROT2 = mat3(-0.60,  0.80,  0.00, -0.48, -0.36,  0.80,  0.64,  0.48,  0.60);
const mat3 ROT3 = mat3( 0.00,  0.80,  0.60, -0.80,  0.36, -0.48, -0.60, -0.48,  0.64);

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

// High-key opalescent thin-film palette cycling cleanly through ice-cyan, lavender and prism-rose.
vec3 opalescent(float phase) {
    vec3 c1 = vec3(0.46, 0.96, 1.00);
    vec3 c2 = vec3(0.80, 0.66, 1.00);
    vec3 c3 = vec3(1.00, 0.70, 0.92);
    float p = fract(phase) * 3.0;
    if (p < 1.0) return mix(c1, c2, smoothstep(0.0, 1.0, p));
    if (p < 2.0) return mix(c2, c3, smoothstep(0.0, 1.0, p - 1.0));
    return mix(c3, c1, smoothstep(0.0, 1.0, p - 2.0));
}

// Sweeping opalescent prism-aurora ribbon defined on a tilted 3D great circle (seam-free everywhere).
vec3 prismArc(vec3 d, vec3 normal, float t, float speed, float phaseOffset, out float bandWeight) {
    vec3 right, forward;
    tangentFrame(normal, right, forward);
    float lat = dot(d, normal);
    vec2 plane = vec2(dot(d, right), dot(d, forward));

    // Smooth 3D harmonic undulation along the great circle.
    float wave = 0.052 * sin(plane.x * 3.2 + plane.y * 2.4 + t * speed + phaseOffset)
               + 0.024 * cos(plane.x * 5.8 - plane.y * 4.1 - t * speed * 0.7 + phaseOffset * 1.7);
    float dist = lat + wave;

    // Silky vertical-like crystalline shimmer curtains rippling gently along the arc.
    float curtain = 0.68
        + 0.18 * sin(plane.x * 16.0 + plane.y * 12.0 + t * speed * 1.4 + dist * 14.0)
        + 0.14 * cos(plane.x * 27.0 - plane.y * 19.0 - t * speed * 1.1);

    float halo = exp(-dist * dist * 14.0);
    float body = exp(-dist * dist * 62.0);
    float crest = exp(-dist * dist * 460.0);
    bandWeight = halo;

    float filmPhase = plane.x * 0.42 - plane.y * 0.34 + dist * 2.2 + t * 0.025 + phaseOffset;
    vec3 iridescence = opalescent(filmPhase);
    vec3 secondary = opalescent(filmPhase + 0.28);

    vec3 ribbon = mix(iridescence, secondary, smoothstep(-0.08, 0.12, dist)) * (body * 0.72 + halo * 0.28) * curtain;
    ribbon += vec3(0.98, 0.99, 1.0) * crest * (0.72 + 0.28 * curtain);
    return ribbon;
}

// Faceted 3D sphere-shell diamond stars with delicate opalescent sparkle.
vec3 crystalStarLayer(vec3 dir, float cells, float threshold, float sizeScale, float gain, float t, float pixel, float seed) {
    vec3 p = dir * cells + vec3(seed * 15.1, seed * 9.7, seed * 21.3);
    vec3 id = floor(p);
    vec3 f = fract(p);
    vec3 rn = hash33(id + seed * 4.13);
    if (rn.x > threshold) return vec3(0.0);

    vec3 rn2 = hash33(id + vec3(13.7, 29.3, 47.1) + seed);
    vec3 pos = 0.24 + 0.52 * rn2;
    float dCell = length(f - pos);
    float mask = 1.0 - smoothstep(0.13, 0.24, dCell);
    if (mask <= 0.0) return vec3(0.0);

    float ang = dCell / cells;
    float size = mix(0.0010, 0.0023, rn.y) * sizeScale;
    float rad = max(size, pixel * 0.72);
    float twinkle = 0.76 + 0.24 * sin(t * (1.0 + 1.8 * rn.z) + rn.y * 71.0 + seed * 13.0);
    float core = exp(-(ang * ang) / (rad * rad)) * min(1.0, size / rad);
    float halo = exp(-ang / (rad * 3.0)) * 0.22 * rn.y;
    vec3 tint = mix(vec3(0.96, 0.98, 1.0), opalescent(rn2.x + rn2.y * 0.5), 0.42);
    return (vec3(1.0) * core * 0.85 + tint * (core * 0.35 + halo)) * mix(0.55, 1.65, rn.z * rn.z) * twinkle * mask * gain;
}

vec3 heroDir(int idx) {
    float fi = float(idx);
    float el = mix(0.24, 1.32, fract((fi + 0.45) / 14.0 + 0.08 * hash11(fi * 5.9 + 1.1)));
    float az = fi * GOLDEN_ANGLE + 0.42;
    return vec3(sin(az) * cos(el), sin(el), cos(az) * cos(el));
}

// Crisp faceted 4-point diamond stars with chromatic lens glints.
vec3 diamondHeroStars(vec3 d, float t, float pixel) {
    vec3 sum = vec3(0.0);
    for (int i = 0; i < 14; i++) {
        float fi = float(i);
        vec3 c = heroDir(i);
        float cosine = dot(d, c);
        if (cosine < 0.962) continue;

        vec3 right, up;
        tangentFrame(c, right, up);
        float roll = hash11(fi * 7.7 + 3.1) * 0.65;
        float cr = cos(roll), sr = sin(roll);
        vec2 raw = vec2(dot(d, right), dot(d, up));
        vec2 q = vec2(cr * raw.x - sr * raw.y, sr * raw.x + cr * raw.y);
        float r = length(q);

        float scale = mix(0.80, 1.25, hash11(fi * 9.1 + 1.9));
        float coreRad = max(0.0021 * scale, pixel * 0.85);
        float armW = max(0.0010 * scale, pixel * 0.50);
        float armLen = 0.040 * scale;
        float facetLen = 0.016 * scale;

        float pulse = 0.84 + 0.16 * sin(t * (0.95 + 0.65 * hash11(fi * 3.7)) + fi * 5.1);
        float edgeFade = smoothstep(0.962, 0.992, cosine);

        // Diamond-cut core + slender 4-point primary rays + 45-degree crystal facets.
        float core = exp(-(r * r) / (coreRad * coreRad)) * 2.4;
        float diamondShape = exp(-(abs(q.x) + abs(q.y)) / (0.0055 * scale)) * 0.55;
        float crossArms = exp(-abs(q.y) / armW) * exp(-abs(q.x) / armLen)
                        + exp(-abs(q.x) / armW) * exp(-abs(q.y) / armLen);
        vec2 diag = vec2(q.x + q.y, q.x - q.y) * 0.70710678;
        float facets = exp(-abs(diag.y) / (armW * 0.85)) * exp(-abs(diag.x) / facetLen)
                     + exp(-abs(diag.x) / (armW * 0.85)) * exp(-abs(diag.y) / facetLen);

        vec3 prism = opalescent(fi * 0.27 + t * 0.02);
        vec3 outerRing = opalescent(fi * 0.27 + 0.35 + r * 14.0) * exp(-r / (0.013 * scale)) * 0.35;
        sum += (vec3(1.0) * (core + diamondShape) + prism * (crossArms * 0.76 + facets * 0.32) + outerRing) * pulse * edgeFade;
    }
    return sum;
}

// Delicate geodesic constellation filaments linking curated diamond hero stars.
float constellationSegment(vec3 d, vec3 a, vec3 b, float pixel) {
    vec3 n = normalize(cross(a, b));
    float off = abs(dot(d, n));
    float width = max(0.00095, pixel * 0.62);
    if (off > width * 5.0) return 0.0;

    // Project direction onto the plane of the great circle and check geodesic bounds between a and b.
    vec3 rawProj = d - n * dot(d, n);
    float projLen = length(rawProj);
    if (projLen < 1e-4) return 0.0;
    vec3 proj = rawProj / projLen;
    float ab = clamp(dot(a, b), -1.0, 1.0);
    float da = dot(proj, a);
    float db = dot(proj, b);
    if (da < ab || db < ab) return 0.0;

    // Softly fade the filament right before each star so the diamond star core shines cleanly.
    float endFade = (1.0 - smoothstep(0.994, 0.9994, da)) * (1.0 - smoothstep(0.994, 0.9994, db));
    float line = exp(-(off * off) / (width * width));
    return line * endFade;
}

vec3 constellationLines(vec3 d, float t, float pixel) {
    // Pairs chosen among neighboring heroDir(i) stars for graceful, well-proportioned arcs.
    float seg = 0.0;
    seg += constellationSegment(d, heroDir(0),  heroDir(5),  pixel);
    seg += constellationSegment(d, heroDir(5),  heroDir(10), pixel);
    seg += constellationSegment(d, heroDir(1),  heroDir(6),  pixel);
    seg += constellationSegment(d, heroDir(6),  heroDir(11), pixel);
    seg += constellationSegment(d, heroDir(2),  heroDir(7),  pixel);
    seg += constellationSegment(d, heroDir(3),  heroDir(8),  pixel);
    seg += constellationSegment(d, heroDir(4),  heroDir(9),  pixel);
    seg += constellationSegment(d, heroDir(9),  heroDir(12), pixel);
    float shimmer = 0.78 + 0.22 * sin(t * 0.45 + d.x * 4.0 + d.z * 4.0);
    return vec3(0.76, 0.92, 1.0) * seg * 0.24 * shimmer;
}

void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    vec3 accent = max(VisualsColorAlpha.rgb, vec3(0.05));
    float h = clamp(d.y, -1.0, 1.0);
    float fov = clamp(VisualsCamera.z, 1.0, 175.0);
    float pixel = min(2.0 * tan(radians(fov) * 0.5) / max(VisualsTimeResolution.z, 1.0), 0.08);

    // High-key crystal-observatory sky: luminous ice-lavender & pale-aqua horizon to sapphire-violet zenith.
    vec3 horizonSky = vec3(1.14, 1.51, 3.22);
    vec3 midSky = vec3(0.51, 0.62, 1.43);
    vec3 zenithSky = vec3(0.25, 0.275, 0.777);
    vec3 sky = mix(horizonSky, midSky, smoothstep(0.0, 0.34, h));
    sky = mix(sky, zenithSky, smoothstep(0.26, 0.96, h));

    // Luminous pale-aqua & ice-lavender horizon scatter bloom.
    float horizonGlow = exp(-max(h, 0.0) * 12.0) * smoothstep(-0.015, 0.015, h);
    sky += vec3(0.24, 0.32, 0.42) * horizonGlow;

    // Two graceful opalescent prism-aurora arcs sweeping across the upper dome.
    float band1, band2;
    vec3 arc1 = prismArc(d, normalize(vec3(-0.34, 0.76, 0.55)), t, 0.11, 0.0, band1);
    vec3 arc2 = prismArc(d, normalize(vec3( 0.52, 0.68, -0.52)), t, 0.085, 2.4, band2);
    float arcFade = smoothstep(0.015, 0.24, h);
    sky += (arc1 * 0.78 + arc2 * 0.64) * arcFade;

    // Crisp faceted 3D diamond-star field, richer in bright clusters along the prism bands.
    float prismBand = clamp(band1 + band2, 0.0, 1.4);
    float starMask = smoothstep(0.015, 0.22, h);
    float clusterBoost = 1.0 + 0.85 * prismBand;

    vec3 stars = vec3(0.0);
    stars += crystalStarLayer(d,        32.0, 0.28, 1.20, 1.25, t,        pixel, 1.3);
    stars += crystalStarLayer(ROT1 * d, 58.0, 0.30, 0.95, 1.05, t * 0.95, pixel, 3.1);
    stars += crystalStarLayer(ROT2 * d, 94.0, 0.32, 0.80, 0.85, t * 0.90, pixel, 5.7);
    stars += crystalStarLayer(ROT3 * d, 150.0, 0.34, 0.68, 0.74, t * 0.85, pixel, 8.3);

    vec3 color = sky + stars * starMask * clusterBoost;
    color += constellationLines(d, t, pixel) * smoothstep(0.06, 0.22, h);
    color += diamondHeroStars(d, t, pixel) * smoothstep(0.04, 0.18, h);

    // Seamless luminous ice-lavender & pale-aqua mist below the horizon to match terrain fog.
    vec3 haze = vec3(1.10, 1.46, 3.05);
    color = mix(color, haze, 1.0 - smoothstep(-0.045, 0.01, h));

    color *= tintScale(accent, 0.24);
    color = 1.0 - exp(-max(color, vec3(0.0)));
    fragColor = vec4(color, VisualsColorAlpha.a);
}
