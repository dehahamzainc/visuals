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

// A night dome of liquid light: two nets of focused rays at different depths, split into colors at their edges.
void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    float h = d.y;
    float gain = VisualsMotion.z * 100.0;
    float scale = VisualsMotion.y * 0.2;
    float pixel = 2.0 * tan(radians(VisualsCamera.z) * 0.5) / max(VisualsTimeResolution.z, 1.0);
    vec3 tint = themed(vec3(1.00, 0.58, 0.16));
    vec3 warm = turned(tint, 0.10), cool = turned(tint, -0.75);
    vec3 haze = vec3(0.012, 0.009, 0.016) + tint * 0.105;

    float mist = fbm(d * 2.2 + vec3(t * 0.02, 0.0, -t * 0.015), 4);
    vec3 color = haze * 0.55 + mix(cool, tint, smoothstep(0.35, 0.65, mist)) * 0.22 * mist * mist * smoothstep(1.2, 0.0, abs(h));
    color += stars(d, 61.0, 0.35, 0.0014, pixel, t) * 0.8;

    // Above and below are the same sheet mirrored; the haze band hides the fold.
    float side = h < 0.0 ? 31.0 : 0.0;
    vec2 p = d.xz / (abs(h) + 0.15) * scale;
    float far = smoothstep(0.01, 0.17, abs(h));
    float slow = noise3(vec3(p * 0.45 + side, t * 0.05));
    float deep = caustics(p * 3.4 + side + t * 0.03, t * 0.55);
    float front = caustics(p * 1.75 - side - t * 0.02 + slow * 0.9, t * 0.75 + 20.0);
    float pulse = 0.60 + 1.7 * smoothstep(0.30, 0.75, slow);
    color += mix(cool, tint, 0.35) * deep * 0.85 * far * gain;
    // Each hue focuses a little tighter than the next, which leaves colored fringes around a white-hot fold.
    color += (warm * front * 0.75 + tint * pow(front, 1.7) * 1.25 + cool * pow(front, 0.75) * 0.10 + vec3(1.0, 0.96, 0.90) * pow(front, 3.4) * 1.5) * pulse * far * gain;
    float spark = smoothstep(0.80, 1.25, front) * smoothstep(0.45, 0.70, slow);
    color += vec3(1.0, 0.97, 0.92) * spark * 0.8 * gain * far;
    OutColor = finish(color, haze, h, 1.0);
}
