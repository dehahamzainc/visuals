#version 330
// Original Aurora: hanging curtains around the viewer. Every curtain is a closed wall whose
// distance varies with direction. The view ray meets a wall at one point, so the height there is exact:
// folds recede in true perspective, with no ray-march banding, horizon pinch or zenith pinwheel.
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

// Integer lattice hash: exact for any cell, so hours of drift never turn blocky.
vec3 hash33(ivec3 cell) {
    uvec3 v = uvec3(cell) * 1664525u + 1013904223u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    return vec3(v) * (1.0 / 4294967295.0);
}

const vec3 HAZE = vec3(0.022, 0.044, 0.076);

// Value noise around the full circle (period n cells) that also evolves along y.
float ringNoise(float turn, int n, float y, int seed) {
    float x = turn * float(n);
    float cell = floor(x), row = floor(y);
    vec2 f = vec2(x - cell, y - row);
    f = f * f * (3.0 - 2.0 * f);
    // Integer wrap: float mod can round a whole turn to n and leave a seam facing west.
    int x0 = (int(cell) + 4 * n) % n, x1 = (x0 + 1) % n, r = int(row);
    vec2 a = hash33(ivec3(x0, r, seed)).xy, b = hash33(ivec3(x1, r, seed)).xy;
    vec2 c = hash33(ivec3(x0, r + 1, seed)).xy, e = hash33(ivec3(x1, r + 1, seed)).xy;
    return mix(mix(a.x, b.x, f.x), mix(c.x, e.x, f.x), f.y);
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

void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    float pixel = min(2.0 * tan(radians(clamp(VisualsCamera.z, 1.0, 175.0)) * 0.5) / max(VisualsTimeResolution.z, 1.0), 0.08);
    float folds = clamp(VisualsMotion.y * 0.2, 0.2, 4.0);
    float gain = VisualsMotion.z * 100.0;

    // A grey or white accent keeps natural aurora colors; a saturated one recolors the curtains.
    vec3 accent = VisualsColorAlpha.rgb;
    float top = max(accent.r, max(accent.g, accent.b));
    float saturation = (top - min(accent.r, min(accent.g, accent.b))) / max(top, 0.05);
    vec3 hue = accent / max(top, 0.05);
    float themed = smoothstep(0.12, 0.6, saturation);
    // Squaring deepens the accent; the gain keeps dark hues as bright as the natural green. Mirrored in VisualsSkyHorizon.
    vec3 vivid = hue * hue;
    vivid *= clamp(0.62 / max(dot(vivid, vec3(0.2126, 0.7152, 0.0722)), 0.05), 1.0, 2.0);
    vec3 lower = mix(vec3(0.13, 1.00, 0.42), vivid, themed);
    vec3 middle = mix(vec3(0.06, 0.72, 0.74), vivid * 0.80, themed);
    vec3 upper = mix(vec3(0.46, 0.20, 0.98), mix(vivid * 0.7, vec3(0.42, 0.20, 1.0), 0.45), themed);
    vec3 fringe = mix(vec3(0.95, 0.22, 0.52), mix(vivid, vec3(1.0), 0.30), themed);

    float up = max(d.y, 0.0);
    vec3 color = mix(vec3(0.020, 0.042, 0.082), vec3(0.008, 0.014, 0.042), smoothstep(0.0, 0.75, up));

    float flat_ = max(length(d.xz), 1e-4);
    float slope = d.y / flat_;
    float angle = flat_ < 1e-3 ? 0.0 : atan(d.z, d.x);
    float turn = angle / TAU + 0.5;

    vec3 light = vec3(0.0);
    float cover = 0.0;
    if (slope > 0.0) {
        for (int i = 0; i < 5; i++) {
            float fi = float(i);
            float p = fi * 2.17;
            // Distance to the wall and its derivative: edge-on folds gather light like real drapery.
            float k1 = 1.0 + mod(fi, 2.0), k2 = 3.0 + fi, k3 = 8.0 + 3.0 * fi, k4 = 19.0 + 4.0 * fi;
            float a1 = angle * k1 + p * 1.7 + t * 0.013;
            float a2 = angle * k2 - p * 2.3 - t * 0.031;
            float a3 = angle * k3 + p * 3.1 + t * 0.062 + 0.9 * sin(a2);
            float a4 = angle * k4 - p - t * 0.11 + 1.3 * sin(a2 + p);
            float w2 = 0.34, w3 = 0.13 * folds, w4 = 0.045 * folds;
            float bend = 0.42 * sin(a1) + w2 * sin(a2) + w3 * sin(a3) + w4 * sin(a4);
            float pull = 0.42 * k1 * cos(a1) + w2 * k2 * cos(a2) + w3 * k3 * cos(a3) + w4 * k4 * cos(a4);
            float distance_ = (1.25 + 0.62 * fi) * exp(bend * 0.85);
            float height = distance_ * slope - 0.62;
            if (height < -1.1) continue;

            float patchy = ringNoise(turn, 5 + i, t * 0.035 + p, 11 + i);
            float present = smoothstep(0.40, 0.80, patchy);
            if (present < 0.004) continue;

            float shear = turn + height * 0.004 * sin(p + a1);
            float broad = ringNoise(shear, 46 + 12 * i, t * 0.16 + p, 31 + i);
            float fine = ringNoise(shear, 210 + 50 * i, t * 0.34 + p, 51 + i);
            float rays = 0.14 + 0.95 * broad * broad + 0.55 * fine * broad;
            // Tall rays rise from bright columns, so the upper edge is ragged while the hem stays crisp.
            float reach = 0.20 + 0.95 * broad * broad + 0.22 * fine * broad;
            float rise = height / distance_;
            float hem = smoothstep(-0.010, 0.034, rise + 0.012 * (broad - 0.5));
            float h = max(height, 0.0);
            float body = hem * exp(-h / reach) * (1.0 - smoothstep(2.2, 4.2, h));
            float gather = min(sqrt(1.0 + 0.42 * pull * pull), 2.3);
            float far = 1.0 / (1.0 + 0.16 * distance_ * distance_);

            vec3 tone = mix(lower, middle, smoothstep(0.12, 0.62, h / (0.55 + reach)));
            tone = mix(tone, upper, smoothstep(0.40, 1.5, h / (0.55 + reach)));
            tone = mix(tone, fringe, 0.50 * (1.0 - smoothstep(0.004, 0.030, rise)) * broad);
            float amount = present * body * rays * gather * far;
            light += tone * amount * 1.35;
            // Soft light scattered around the wall.
            light += mix(lower, upper, 0.25) * present * exp(height > 0.0 ? -height * 1.6 : height * 4.5) * far * 0.075;
            cover += amount;
        }
    }
    light *= gain * smoothstep(0.015, 0.16, d.y);

    vec3 stars = starLayer(d, 26.0, 0.30, 0.00115, t, pixel, 3)
        + starLayer(d.yzx, 51.0, 0.26, 0.00085, t, pixel, 7)
        + starLayer(d.zxy, 93.0, 0.22, 0.00062, t, pixel, 13) * 0.8;
    color += stars * smoothstep(0.02, 0.22, d.y) * exp(-cover * 1.7);
    color += light;

    // The curtains light the air above the horizon; everything below it settles into the fog color.
    vec3 haze = HAZE + lower * 0.018 * gain;
    color += lower * 0.035 * gain * exp(-up * 7.0);
    color = mix(color, haze, 1.0 - smoothstep(-0.03, 0.07, d.y));
    color = 1.0 - exp(-color * 1.35);
    fragColor = vec4(color, VisualsColorAlpha.a);
}
