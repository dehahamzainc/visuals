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

// Billowing noise: rounded lobes with sharp creases, the shape of cumulus tops and gas pillars.
float billow(vec3 p, int octaves) {
    float sum = 0.0;
    float amplitude = 0.5;
    for (int i = 0; i < 6; i++) {
        if (i >= octaves) break;
        sum += amplitude * abs(noise3(p) * 2.0 - 1.0);
        p = OCTAVE * p * 2.07;
        amplitude *= 0.5;
    }
    return sum;
}

// Thickness of a cloud: a broad mass with rounded lobes on it. Where there is no mass the lobes are never computed.
float heap(vec3 p, float cover, int octaves) {
    float mass = noise3(p * 0.80 + 4.0) * 0.64 + noise3(OCTAVE * p * 1.9) * 0.36;
    if (mass < cover - 0.185) return -1.0;
    return (mass - cover) * 1.55 + (billow(p * 2.3 + vec3(mass * 1.1, 0.0, 0.0), octaves) * smoothstep(cover - 0.185, cover - 0.095, mass) - 0.21) * 0.95;
}

// Inside an emission nebula: billows of gas all around, carved and lit by a young cluster toward +Z.
const vec3 CLUSTER = vec3(0.1500, 0.5650, 0.8113);

void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    float h = d.y;
    float gain = VisualsMotion.z * 100.0;
    float scale = VisualsMotion.y * 0.2;
    float pixel = 2.0 * tan(radians(VisualsCamera.z) * 0.5) / max(VisualsTimeResolution.z, 1.0);
    vec3 tint = themed(vec3(1.00, 0.20, 0.46));
    vec3 second = turned(tint, -1.25);
    vec3 hot = mix(tint, vec3(1.0, 0.86, 0.80), 0.58);
    vec3 haze = vec3(0.012, 0.008, 0.022) + tint * 0.110;

    float near = length(d - CLUSTER);
    vec3 inward = normalize(CLUSTER - d * dot(CLUSTER, d) + 1e-4);
    vec3 color = vec3(0.006, 0.005, 0.016) + tint * 0.018;
    color += (stars(d, 83.0, 0.45, 0.0012, pixel, t) + stars(d, 43.0, 0.24, 0.0019, pixel, t + 40.0) + stars(d, 19.0, 0.13, 0.0032, pixel, t + 9.0) * 1.7) * 1.4;
    color += hot * (exp(-near * 3.4) * 0.45 + exp(-near * 10.0) * 0.65);

    // Thin glowing gas far behind, in slow folds of two colors.
    vec3 fold = vec3(noise3(d * 2.0 + vec3(0.0, t * 0.016, 0.0)), noise3(d * 2.0 + vec3(7.7, 0.0, t * 0.013)), noise3(d * 2.0 + vec3(t * 0.011, 3.1, 5.0))) - 0.5;
    float mist = fbm((d * 2.6 + fold * 2.2) * scale, 5);
    float shine = 0.55 + 1.55 * exp(-near * 1.7);
    vec3 gas = mix(tint * 0.55, second * 0.75, smoothstep(-0.06, 0.24, fold.x));
    color += gas * smoothstep(0.30, 0.72, mist) * (0.25 + 1.5 * mist * mist) * shine * gain;

    // Two shells of billowing cloud, every lobe lit from the cluster. The near one drifts faster.
    for (int i = 0; i < 2; i++) {
        float f = float(i);
        vec3 p = d * (3.6 - f * 1.3) * scale + vec3(f * 17.3 + 40.0 + t * (0.010 + f * 0.006), f * 5.1 - t * 0.003, t * 0.006);
        float cover = 0.530 + 0.030 * f + 0.34 * smoothstep(0.50, 0.10, near);
        float density = heap(p, cover, 5);
        if (density <= 0.0) continue;
        float relief = density - max(heap(p + inward * 0.12, cover, 3), 0.0);
        float form = clamp(0.28 + relief * 4.2, 0.0, 1.7);
        vec3 tone = mix(tint, second, smoothstep(0.46, 0.72, noise3(p * 0.7 + 21.0)) * 0.85);
        vec3 lit = tone * 0.030 + (mix(tone, hot, smoothstep(0.55, 1.6, form) * 0.60) * form * 0.80 + mix(tone, hot, 0.45) * exp(-density * 6.5) * 0.36) * shine * (0.35 + 0.65 * gain);
        color = mix(color, lit, 1.0 - exp(-density * 7.0));
    }

    if (near < 0.40) {
        vec3 aside = normalize(cross(vec3(0.0, 1.0, 0.0), CLUSTER));
        vec3 tall = cross(CLUSTER, aside);
        const vec3 SEATS[5] = vec3[5](vec3(0.0, 0.0, 1.0), vec3(0.062, 0.030, 0.55), vec3(-0.048, 0.055, 0.42), vec3(-0.075, -0.038, 0.62), vec3(0.030, -0.066, 0.36));
        for (int i = 0; i < 5; i++) {
            vec3 off = d - normalize(CLUSTER + aside * SEATS[i].x + tall * SEATS[i].y);
            float gap = dot(off, off);
            float beat = SEATS[i].z * (0.92 + 0.08 * sin(t * 0.9 + float(i) * 2.1));
            color += vec3(1.0, 0.95, 0.95) * beat * (exp(-gap * 60000.0) * 3.0 + 0.00055 / (gap + 0.0012) * smoothstep(0.30, 0.0, sqrt(gap)));
        }
    }
    OutColor = finish(color, haze, h, 0.45);
}
