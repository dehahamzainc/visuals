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

// A storm of plasma around two electrodes, one toward +Z and one opposite: filaments run from pole to pole.
const vec3 POLE = vec3(0.0, 0.5000, 0.8660);

// The lattice again, blended in full precision: a texture unit blends in 256 steps, which a thin thread shows as grain.
float smooth3(vec3 x) {
    vec3 i = floor(x);
    vec3 f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    vec2 cell = mod(i.xy + vec2(37.0, 17.0) * mod(i.z, 256.0), 256.0) + 0.5;
    vec2 a = textureLod(VisualsNoise, cell / 256.0, 0.0).rg, b = textureLod(VisualsNoise, (cell + vec2(1.0, 0.0)) / 256.0, 0.0).rg;
    vec2 c = textureLod(VisualsNoise, (cell + vec2(0.0, 1.0)) / 256.0, 0.0).rg, e = textureLod(VisualsNoise, (cell + 1.0) / 256.0, 0.0).rg;
    vec2 slices = mix(mix(a, b, f.x), mix(c, e, f.x), f.y);
    return mix(slices.x, slices.y, f.z);
}

// Bright thread where a flowing noise field crosses its middle.
float thread(vec3 p, float width) {
    float n = abs(smooth3(p) * 0.80 + smooth3(OCTAVE * p * 2.6 + 5.0) * 0.20 - 0.5);
    return width / (n + width);
}

void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    float h = d.y;
    float gain = VisualsMotion.z * 100.0;
    float scale = VisualsMotion.y * 0.2;
    float pixel = 2.0 * tan(radians(VisualsCamera.z) * 0.5) / max(VisualsTimeResolution.z, 1.0);
    vec3 tint = themed(vec3(0.46, 0.22, 1.00));
    vec3 second = turned(tint, -0.95);
    vec3 haze = vec3(0.008, 0.006, 0.020) + tint * 0.115;

    // Longitude around the poles as a unit vector has no seam; the logarithm makes the flow leave one and enter the other.
    float along = dot(d, POLE);
    vec3 ring = d - POLE * along;
    float off = max(length(ring), 1e-3);
    ring /= off;
    float travel = 0.5 * log((1.0 + along + 1e-3) / (1.0 - along + 1e-3));

    float smoke = fbm(ring * 1.7 + vec3(0.0, travel * 0.9 + t * 0.07, t * 0.03) + 9.0, 4);
    vec3 color = haze * 0.35 + mix(tint, second, smoothstep(0.36, 0.62, smoke)) * smoke * smoke * (0.30 + 0.55 * exp(-off * 2.4)) * gain;
    color += stars(d, 71.0, 0.30, 0.0013, pixel, t) * 0.6;

    vec3 sway = ring * (1.0 + 0.35 * (smoke - 0.45));
    float open = smoothstep(0.02, 0.28, off);
    for (int i = 0; i < 3; i++) {
        float f = float(i);
        vec3 p = sway * (2.1 + f * 1.25) * scale + vec3(0.0, 0.0, f * 13.0 + t * (0.09 + f * 0.04));
        p += (smoke - 0.45) * 1.5 + POLE * (travel * (0.30 + f * 0.14) + t * (0.16 + f * 0.06));
        float line = thread(p, 0.0080 - f * 0.0015);
        // Current surges along the threads, so they brighten and die instead of glowing evenly.
        float surge = smoothstep(0.30, 0.78, noise3(ring * 1.6 + vec3(f * 7.0, travel * 1.3 + t * (0.9 + f * 0.3), t * 0.21)));
        vec3 tone = mix(tint, second, f * 0.42);
        color += (tone * line * 0.95 + mix(tone, vec3(1.0), 0.75) * line * line * line * 2.1) * (0.10 + 1.25 * surge) * (1.0 - f * 0.22) * open * gain;
    }

    // The electrodes: white-hot cores in a breathing corona.
    float breath = 1.0 + 0.10 * sin(t * 1.7) + 0.06 * sin(t * 4.3);
    float flare = noise3(vec3(ring.xy * 3.0, t * 0.7 + ring.z * 3.0));
    color += tint * exp(-off * (6.5 - 2.4 * flare)) * 0.85 * breath * (along > 0.0 ? 1.0 : 0.65);
    color += mix(tint, vec3(1.0), 0.70) * (exp(-off * 26.0) * 1.5 + exp(-off * off * 1400.0) * 2.2) * breath;
    OutColor = finish(color, haze, h, 0.40);
}
