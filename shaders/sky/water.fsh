#version 330
in vec3 skyDirection;
layout(std140) uniform SkyPalette {
    vec4 VisualsTimeResolution;
    vec4 VisualsColorAlpha;
    vec4 VisualsMotion;
    vec4 VisualsCamera;
    vec4 VisualsRay0; vec4 VisualsRay1; vec4 VisualsRay2;
    vec4 VisualsUnused3; vec4 VisualsUnused4; vec4 VisualsUnused5;
};

out vec4 OutColor;

// Value noise lattice from visuals_noise.png (tools/generate_sky_noise.py): one bilinear fetch returns both z slices
// of a cell. Cells wrap to the 256-texel period first, so coordinates stay exact in long sessions.
uniform sampler2D VisualsNoise;
float noise3(vec3 x) {
    vec3 i = floor(x);
    vec3 f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    vec2 cell = mod(i.xy + vec2(37.0, 17.0) * mod(i.z, 256.0), 256.0);
    vec2 slices = textureLod(VisualsNoise, (cell + f.xy + 0.5) / 256.0, 0.0).rg;
    return mix(slices.x, slices.y, f.z);
}

// Rotating each octave hides the axis-aligned lattice of value noise.
const mat3 OCTAVE = mat3(0.00, 0.80, 0.60, -0.80, 0.36, -0.48, -0.60, -0.48, 0.64);

float fbm(vec3 p, int octaves) {
    float sum = 0.0;
    float amplitude = 0.5;
    for (int i = 0; i < 6; i++) {
        if (i >= octaves) break;
        sum += amplitude * noise3(p);
        p = OCTAVE * p * 2.03;
        amplitude *= 0.5;
    }
    return sum;
}

uint scramble(uint x) {
    x ^= x >> 16u; x *= 0x7FEB352Du;
    x ^= x >> 15u; x *= 0x846CA68Bu;
    return x ^ (x >> 16u);
}

// One jittered star per occupied cell of a cubic grid around the viewer. Only sites close to the unit sphere's shell
// count and none reaches its cell wall, so a single cell lookup never cuts a star.
vec3 stars(vec3 d, float scale, float amount, float radius, float pixel, float t) {
    vec3 cell = floor(d * scale);
    ivec3 c = ivec3(cell) + 512;
    uint h = scramble(uint(c.x) | uint(c.y) << 10u | uint(c.z) << 20u);
    if (float(h & 1023u) > amount * 1023.0) return vec3(0.0);
    uint g = scramble(h);
    vec3 site = cell + 0.3 + 0.4 * vec3(float(g & 1023u), float(g >> 10u & 1023u), float(g >> 20u & 1023u)) / 1023.0;
    float shell = length(site);
    if (abs(shell - scale) > 0.22) return vec3(0.0);
    float distance = length(d - site / shell);
    // Never thinner than a pixel; the energy drops instead, so small stars do not flicker while the view turns.
    float size = max(radius, pixel * 0.75);
    float magnitude = float(h >> 10u & 1023u) / 1023.0;
    magnitude = 0.07 + 0.93 * pow(magnitude, 5.0);
    float light = exp(-distance * distance / (size * size)) * magnitude * min(1.0, radius * radius / (size * size) * 1.6);
    float phase = float(h >> 20u) * 0.0061;
    light *= 0.82 + 0.18 * sin(t * (0.7 + phase * 0.25) + phase * 9.0);
    return light * mix(vec3(1.0, 0.80, 0.62), vec3(0.72, 0.86, 1.0), float(h >> 21u & 255u) / 255.0);
}

// Half a step of ordered dither: dark gradients would otherwise show 8-bit bands.
float dither() {
    uvec2 p = uvec2(gl_FragCoord.xy) & 7u;
    uint x = p.x ^ p.y;
    uint v = (x & 1u) << 5u | (p.y & 1u) << 4u | (x & 2u) << 2u | (p.y & 2u) << 1u | (x & 4u) >> 1u | (p.y & 4u) >> 2u;
    return (float(v) / 63.0 - 0.5) / 255.0;
}

// The theme colors this sky. White and grey themes have no hue of their own and get the natural palette instead.
vec3 themed(vec3 natural) {
    vec3 tint = max(VisualsColorAlpha.rgb, vec3(0.05));
    float top = max(tint.r, max(tint.g, tint.b));
    float saturation = (top - min(tint.r, min(tint.g, tint.b))) / top;
    return mix(natural, tint / top, smoothstep(0.12, 0.55, saturation));
}

// The color a quarter turn or so around the wheel, for a second tone that always suits the first.
vec3 turned(vec3 c, float angle) {
    const vec3 GREY = vec3(0.57735027);
    float s = sin(angle), k = cos(angle);
    return max(c * k + cross(GREY, c) * s + GREY * dot(GREY, c) * (1.0 - k), vec3(0.0));
}

// Tone mapping, plus a soft veil at the horizon in the color terrain fog fades to.
vec4 finish(vec3 color, vec3 haze, float h, float veil) {
    float off = (h + 0.045) * (h > -0.045 ? 13.0 : 10.0);
    color = mix(color, haze, veil * exp(-off * off));
    return vec4(clamp(1.0 - exp(-max(color, vec3(0.0)) * 1.35) + dither(), 0.0, 1.0), VisualsColorAlpha.a);
}

// Distance to the nearest of a net of slowly circling points. Its creases are the bright folds of focused light.
float cells(vec2 p, float t) {
    vec2 cell = floor(p);
    vec2 f = p - cell;
    float nearest = 4.0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        vec2 offset = vec2(float(x), float(y));
        vec2 random = textureLod(VisualsNoise, (mod(cell + offset, 256.0) + 0.5) / 256.0, 0.0).rg;
        vec2 to = offset + 0.5 + 0.42 * sin(t * (0.6 + 0.5 * random.yx) + random * 37.7) - f;
        nearest = min(nearest, dot(to, to));
    }
    return sqrt(nearest);
}

// Light focused by a rippled surface: two nets at odds, sharpest where both fold.
float caustics(vec2 p, float t) {
    p += 0.16 * sin(p.yx * 1.9 + vec2(t * 0.50, -t * 0.43));
    float a = cells(p, t);
    float b = cells(mat2(0.80, 0.60, -0.60, 0.80) * p * 1.37 + 9.0, t * 1.15);
    float light = min(a, b);
    return light * light * light * (0.35 + 1.9 * a * b);
}

// Under the sea: a rippling surface overhead with the sun behind it, shafts of light, and sand far below.
const vec3 SUN = vec3(0.2600, 0.8250, 0.5020);

void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    float h = d.y;
    float gain = VisualsMotion.z * 100.0;
    float scale = VisualsMotion.y * 0.2;
    float pixel = 2.0 * tan(radians(VisualsCamera.z) * 0.5) / max(VisualsTimeResolution.z, 1.0);
    vec3 tint = themed(vec3(0.10, 0.62, 1.00));
    vec3 pale = mix(turned(tint, -0.45), vec3(1.0), 0.45);
    vec3 haze = vec3(0.006, 0.018, 0.030) + tint * 0.235;

    float sun = max(dot(d, SUN), 0.0);
    vec3 color = haze * mix(0.34, 1.0, smoothstep(-0.9, 0.0, h)) + tint * 0.30 * smoothstep(0.0, 1.0, h);
    color += tint * 0.32 * pow(sun, 4.0);

    if (h > 0.0) {
        vec2 p = d.xz / (h + 0.13) * 1.05 * scale;
        // Swell tilts the surface; the slope bends both the light and the bright window straight above.
        float swell = noise3(vec3(p * 0.9 + t * 0.05, t * 0.16));
        float chop = noise3(vec3(p * 2.7 - t * 0.09, t * 0.24 + 5.0));
        float wave = swell * 0.65 + chop * 0.35 - 0.5;
        float light = caustics(p * 2.9 + wave * 1.3, t * 0.9);
        float window = smoothstep(0.52, 0.80, h + wave * 0.42);
        float near = smoothstep(0.01, 0.24, h);
        color += tint * (0.10 + 0.55 * swell * swell) * near * gain;
        color += mix(tint, pale, clamp(light * 1.6, 0.0, 1.0)) * light * (0.80 + 1.5 * window + 1.6 * pow(sun, 5.0)) * near * gain * 1.25;
        color += pale * window * (0.10 + 0.30 * chop) * gain;
        float glare = max(dot(normalize(d + vec3(wave * 0.20, 0.0, (chop - 0.5) * 0.16)), SUN), 0.0);
        color += vec3(1.0, 0.98, 0.92) * (pow(glare, 900.0) * 2.2 + pow(glare, 130.0) * 0.55 + pow(glare, 18.0) * 0.30);
    } else {
        // Rippled sand with the same light dancing on it, fading into the distance.
        vec2 p = d.xz / (0.10 - h) * 1.5 * scale;
        float dune = noise3(vec3(p * 0.55, 3.0));
        float ripple = 0.5 + 0.5 * sin(dot(p, vec2(5.2, 8.6)) + dune * 11.0 + noise3(vec3(p * 2.1, 9.0)) * 4.0);
        float light = caustics(p * 2.2, t * 0.8 + 40.0);
        float close = smoothstep(0.04, 0.45, -h);
        vec3 sand = mix(tint, vec3(0.90, 0.86, 0.72), 0.26) * (0.26 + 0.34 * dune + 0.09 * ripple * smoothstep(0.25, 0.70, -h));
        color = mix(color, sand * 0.75, close * 0.90);
        color += mix(tint, pale, 0.45) * light * (0.25 + 1.05 * close) * smoothstep(0.02, 0.18, -h) * gain;
    }

    // Shafts fan out from the sun and slowly open and close.
    vec3 side = normalize(cross(SUN, vec3(0.0, 0.0, 1.0)));
    vec2 around = vec2(dot(d, side), dot(d, cross(SUN, side)));
    float off = length(around);
    around /= max(off, 1e-3);
    float shaft = noise3(vec3(around * 5.5, t * 0.10)) * 0.6 + noise3(vec3(around * 14.0, t * 0.17 + 7.0)) * 0.4;
    shaft = smoothstep(0.46, 0.86, shaft) * smoothstep(0.04, 0.30, off) * smoothstep(-0.10, 0.55, h);
    color += mix(tint, pale, 0.35) * shaft * exp(-acos(clamp(dot(d, SUN), -1.0, 1.0)) * 0.95) * 0.95 * gain;

    // Specks of plankton drift past at two depths.
    float turn = t * 0.006;
    vec3 drift = vec3(cos(turn) * d.x - sin(turn) * d.z, d.y, sin(turn) * d.x + cos(turn) * d.z);
    vec3 specks = stars(drift, 31.0, 0.40, 0.0024, pixel, t) + stars(drift.zyx, 17.0, 0.22, 0.0042, pixel, t) * 0.8;
    color += pale * dot(specks, vec3(0.45)) * 0.55;
    // Far curtains of light keep the open water at eye level from looking empty.
    vec2 heading = d.xz / max(length(d.xz), 1e-3);
    float curtain = noise3(vec3(heading * 5.0, t * 0.05 + h * 1.5)) * 0.6 + noise3(vec3(heading * 13.0, t * 0.08 + 3.0 + h * 2.5)) * 0.4;
    haze *= 0.86 + 0.30 * curtain;
    OutColor = finish(color, haze, h, 1.0);
}
