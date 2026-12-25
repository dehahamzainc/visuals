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

// A dying star toward +Z inside the shells it threw off: a glowing iris, a knotted ring and faint outer halos.
const vec3 STAR = vec3(0.0, 0.5736, 0.8192);

void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    float h = d.y;
    float pixel = 2.0 * tan(radians(VisualsCamera.z) * 0.5) / max(VisualsTimeResolution.z, 1.0);
    vec3 tint = themed(vec3(0.10, 0.72, 0.95));
    vec3 shell = mix(turned(tint, 0.50), vec3(1.0, 0.40, 0.12), 0.74);
    vec3 haze = vec3(0.008, 0.010, 0.020) + tint * 0.075;

    // Gas thrown much further out drifts over the whole sky.
    vec3 fold = vec3(noise3(d * 2.1 + vec3(0.0, t * 0.014, 0.0)), noise3(d * 2.1 + vec3(7.7, 0.0, t * 0.012)), noise3(d * 2.1 + vec3(t * 0.010, 3.1, 5.0))) - 0.5;
    float drift = fbm(d * 2.9 + fold * 2.6, 5);
    vec3 color = vec3(0.004, 0.006, 0.014) + tint * 0.012;
    color += mix(tint, shell, smoothstep(-0.10, 0.20, fold.y)) * smoothstep(0.34, 0.74, drift) * drift * 1.05;
    vec3 field = stars(d, 83.0, 0.50, 0.0012, pixel, t) + stars(d, 43.0, 0.26, 0.0019, pixel, t + 40.0) + stars(d, 19.0, 0.14, 0.0032, pixel, t + 9.0) * 1.7;

    vec3 side = normalize(cross(vec3(0.0, 1.0, 0.0), STAR));
    vec3 tall = cross(STAR, side);
    float ahead = dot(d, STAR);
    vec2 q = vec2(dot(d, side), dot(d, tall)) / max(ahead, 0.05);
    float glow = 0.0;
    if (ahead > 0.10) {
        // Slightly oval and leaning, breathing outward very slowly.
        q = mat2(0.906, 0.423, -0.423, 0.906) * q * vec2(1.0, 1.22) / 0.56;
        float r = length(q);
        vec2 way = q / max(r, 1e-3);
        float swell = noise3(vec3(way * 1.9, t * 0.025)) - 0.5;
        float fine = fbm(vec3(way * 4.5, r * 2.2 - t * 0.020), 4);
        float s = r + swell * 0.24 + (fine - 0.47) * 0.30;
        // Radial streaks: narrow around the star, stretched away from it.
        float streak = noise3(vec3(way * 11.0, r * 3.6 - t * 0.03)) * 0.6 + noise3(vec3(way * 29.0, r * 6.0 - t * 0.04)) * 0.4;
        float cloth = fbm(vec3(q * 3.4, t * 0.018) + fold * 1.5, 5);

        float iris = smoothstep(0.66, 0.10, s) * (0.30 + 1.1 * cloth);
        float inner = exp(-pow((s - 0.52) * 7.0, 2.0));
        float outer = exp(-pow((s - 0.72) * (s < 0.72 ? 7.5 : 5.0), 2.0));
        float halo = exp(-pow((s - 1.16) * 5.5, 2.0)) * 0.30 + exp(-pow((s - 1.55) * 6.0, 2.0)) * 0.20;
        vec3 pale = mix(tint, vec3(1.0), 0.42);
        color += tint * iris * 0.62 + pale * inner * (0.30 + 1.2 * streak * streak + 0.7 * cloth) * 0.95;
        color += shell * outer * (0.30 + 1.6 * streak * streak) * (0.25 + 1.9 * cloth) * 1.50;
        color += mix(shell, tint, 0.35) * halo * (0.25 + 1.5 * streak * streak + cloth * 0.6);
        // Dark knots with bright heads sit on the inner edge of the ring.
        float knot = smoothstep(0.60, 0.80, streak) * smoothstep(0.42, 0.56, s) * smoothstep(0.80, 0.62, s);
        color *= 1.0 - knot * 0.45;
        color += mix(shell, vec3(1.0, 0.9, 0.8), 0.5) * smoothstep(0.66, 0.86, streak) * exp(-pow((s - 0.55) * 16.0, 2.0)) * 0.9;
        color += tint * exp(-r * 1.35) * 0.20;
        glow = exp(-r * 1.1);
        // The star itself, with a soft pulse and thin rays.
        float beat = 1.0 + 0.08 * sin(t * 0.8);
        color += vec3(0.86, 0.95, 1.10) * beat * (exp(-r * r * 9000.0) * 4.0 + 0.0011 / (r * r + 0.0016) + 0.05 * exp(-r * 9.0));
        vec2 ray = abs(q);
        color += vec3(0.80, 0.92, 1.10) * beat * 0.26 * (exp(-ray.x * 210.0 - ray.y * 11.0) + exp(-ray.y * 210.0 - ray.x * 11.0));
    }
    color += field * (1.45 - 0.95 * glow);
    OutColor = finish(color, haze, h, 0.40);
}
