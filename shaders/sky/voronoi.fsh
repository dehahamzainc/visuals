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

// The jittered point of a cell, from the noise lattice.
vec3 site(vec3 base, vec3 cell) {
    vec3 c = mod(base + cell, 256.0);
    vec2 r = textureLod(VisualsNoise, (mod(c.xy + vec2(37.0, 17.0) * c.z, 256.0) + 0.5) / 256.0, 0.0).rg;
    return cell + 0.18 + 0.64 * vec3(r, fract(dot(r, vec2(91.7, 53.3))));
}

// A dome of dark cut stone: beveled plates that breathe in and out, with light running through the seams.
void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    float h = d.y;
    float gain = VisualsMotion.z * 100.0;
    float scale = 0.55 + 0.45 * VisualsMotion.y * 0.2;
    float pixel = 2.0 * tan(radians(VisualsCamera.z) * 0.5) / max(VisualsTimeResolution.z, 1.0);
    vec3 tint = themed(vec3(0.08, 0.85, 0.72));
    vec3 second = turned(tint, 0.62);
    vec3 haze = vec3(0.006, 0.010, 0.014) + tint * 0.070;

    // Two passes over the jittered points around the viewer: the nearest one, then its nearest wall. The walls are
    // planes, so their distance is exact.
    vec3 p = d * 3.9 * scale;
    vec3 base = floor(p), f = p - base;
    vec3 first = vec3(9.0);
    float a = 99.0, seed = 0.0;
    for (int z = -1; z <= 1; z++) for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        vec3 to = site(base, vec3(float(x), float(y), float(z))) - f;
        float squared = dot(to, to);
        if (squared < a) { a = squared; first = to; }
    }
    float wall = 9.0;
    vec3 across = vec3(0.0);
    for (int z = -1; z <= 1; z++) for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        vec3 to = site(base, vec3(float(x), float(y), float(z))) - f;
        vec3 way = to - first;
        float size = dot(way, way);
        float reach = size < 1e-4 ? 9.0 : dot(0.5 * (to + first), way) * inversesqrt(size);
        if (reach < wall) { wall = reach; across = way; }
    }
    across = normalize(across);
    // Measured along the dome, so a wall that cuts it at a slant is not drawn wider.
    wall /= max(length(across - d * dot(across, d)), 0.30);
    seed = fract(dot(first + f + base, vec3(3.17, 5.71, 7.39)));
    float breath = 0.5 + 0.5 * sin(t * (0.35 + 0.3 * seed) + seed * 40.0);
    float gap = 0.010 + 0.016 * breath;
    float bevel = smoothstep(gap + 0.075, gap, wall);
    float plate = smoothstep(gap - pixel * 4.0, gap + pixel * 4.0, wall);

    // Polished stone: faint veins, a tilt of its own per plate, and a bevel that catches the seam's light.
    float grain = fbm(p * 2.6 + seed * 30.0, 3) * 1.07;
    vec3 tilt = normalize(d + 0.34 * (vec3(seed, fract(seed * 7.3), fract(seed * 13.7)) - 0.5) - across * bevel * 0.75);
    vec3 key = normalize(vec3(0.35, 0.80, 0.50));
    float sheen = pow(max(dot(tilt, normalize(key + vec3(0.2 * sin(t * 0.11), 0.0, 0.2 * cos(t * 0.13)))), 0.0), 7.0);
    float rim = max(dot(-across, key), 0.0);
    vec3 stone = vec3(0.010, 0.014, 0.020) + tint * (0.020 + 0.240 * grain * grain);
    stone += mix(tint, vec3(0.8, 0.9, 1.0), 0.45) * sheen * (0.20 + 0.75 * grain);
    stone += mix(second, tint, seed) * bevel * (0.07 + 0.30 * rim);

    // Waves of light travel through the seams; now and then a whole plate glows from inside.
    float wave = noise3(d * 2.1 + vec3(0.0, -t * 0.30, t * 0.12));
    float surge = 0.22 + 2.1 * smoothstep(0.42, 0.78, wave);
    vec3 glow = mix(second, tint, smoothstep(0.30, 0.70, noise3(d * 1.3 + 8.0 + t * 0.03)));
    float lamp = pow(max(sin(t * 0.23 + seed * 60.0), 0.0), 14.0);
    stone += glow * lamp * (0.10 + 0.55 * exp(-a * 3.5)) * (0.4 + grain) * gain;
    stone += glow * exp(-(wall - gap) * 11.0) * 0.16 * surge * gain;
    float seam = exp(-wall * wall * 6000.0);
    vec3 light = glow * (0.50 + 0.70 * surge) + mix(glow, vec3(1.0), 0.70) * seam * (0.35 + 1.1 * surge);
    OutColor = finish(mix(light * gain, stone, plate), haze, h, 0.25);
}
