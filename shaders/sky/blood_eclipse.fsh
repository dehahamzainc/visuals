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

// The black sun hangs 31 degrees above the horizon toward +Z.
const vec3 SUN = vec3(0.0, 0.5150, 0.8572);
const vec3 SUN_UP = vec3(0.0, 0.8572, -0.5150);
const float RADIUS = 0.215;

// A slow swell every 17 seconds or so: 0 at rest, up to 1, with no jump at the slot edges.
float flare(float t) {
    float slot = floor(t / 17.0);
    float age = t - slot * 17.0 - 2.0 - 5.0 * fract(sin(mod(slot, 512.0) * 12.9898) * 43758.5);
    return age < 0.0 ? 0.0 : smoothstep(0.0, 1.3, age) * exp(-max(age - 1.3, 0.0) * 0.75) * smoothstep(9.5, 7.0, age);
}

void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    float h = d.y;
    vec3 accent = max(VisualsColorAlpha.rgb, vec3(0.05));
    vec3 themeTint = mix(vec3(1.0), accent / max(accent.r, max(accent.g, accent.b)), 0.08);
    const vec3 HAZE = vec3(0.185, 0.021, 0.015);

    // Complete haze below here: no corona or clouds to compute.
    if (h <= -0.07) {
        OutColor = vec4(1.0 - exp(-HAZE * themeTint * 1.25) + dither(), VisualsColorAlpha.a);
        return;
    }

    float pixel = 2.0 * tan(radians(VisualsCamera.z) * 0.5) / max(VisualsTimeResolution.z, 1.0);
    float swell = flare(t);

    // Angle from the sun's center, and the position angle around it as a unit vector (no atan seam).
    vec3 offset = d - SUN;
    float angle = 2.0 * asin(min(length(offset) * 0.5, 1.0));
    vec2 around = vec2(d.x, dot(offset, SUN_UP));
    around = dot(around, around) < 1e-12 ? vec2(1.0, 0.0) : normalize(around);
    float x = (angle - RADIUS) / RADIUS;
    float near = exp(-angle * 1.55);

    // Oxblood dome: almost black overhead, ember red at the horizon and around the sun.
    float low = exp(-max(h, 0.0) * 4.2);
    vec3 sky = mix(vec3(0.020, 0.0022, 0.0060), vec3(0.30, 0.030, 0.018), low);
    sky += vec3(0.46, 0.042, 0.017) * near * (0.75 + 0.45 * swell);
    sky += vec3(0.42, 0.095, 0.022) * low * low * exp(-angle * angle * 1.5);

    // Dust lanes break up the empty part of the dome.
    float dust = fbm(d * 2.6 + vec3(0.0, t * 0.006, 4.0), 4);
    sky *= 0.55 + 0.95 * dust;

    vec3 light = vec3(0.0);
    float disc = smoothstep(-pixel, pixel, angle - RADIUS);
    if (disc > 0.0) {
        float r = max(x, 0.0);
        light += stars(d, 58.0, 0.34, 0.0016, pixel, t) * vec3(1.0, 0.62, 0.52) * 0.85 * smoothstep(0.05, 0.4, h) * smoothstep(0.6, 2.4, r);

        // The corona has decayed below one 8-bit step long before this distance.
        if (r < 7.5) {
            // Strands wind further around the disc the further out they reach, each region by its own amount.
            float bend = (noise3(vec3(around * 1.7, t * 0.021)) - 0.5) * 1.5 * log(1.0 + r * 1.4);
            float c = cos(bend), s = sin(bend);
            vec2 strand = vec2(c * around.x - s * around.y, s * around.x + c * around.y);
            float outward = log(1.0 + r) * 1.7 - t * 0.055;

            float petals = fbm(vec3(strand * 2.3, outward * 0.55 + 7.0), 3) * 1.143;
            float strands = noise3(vec3(strand * 8.5, outward * 0.8)) * 0.6 + noise3(vec3(strand * 21.0, outward * 1.1 + 3.0)) * 0.4;
            float threads = noise3(vec3(strand * 47.0, outward * 1.3 + 9.0));
            threads = mix(0.5, threads, 1.0 / (1.0 + 0.35 * r));

            float reach = mix(0.30, 1.75, smoothstep(0.32, 0.72, petals)) * (1.0 + 0.28 * swell);
            float body = exp(-r / reach);
            float comb = smoothstep(0.24, 0.80, strands * 0.72 + threads * 0.28);
            float corona = body * (0.16 + 1.25 * comb * comb);

            // White-hot at the limb, then gold, ember and finally deep red.
            vec3 warm = mix(vec3(1.0, 0.62, 0.30), vec3(1.0, 0.17, 0.055), smoothstep(0.0, 0.85, r));
            warm = mix(warm, vec3(0.80, 0.045, 0.030), smoothstep(0.7, 3.2, r));
            light += warm * corona * (1.15 + 0.7 * swell);
            light += vec3(1.0, 0.70, 0.46) * exp(-r * 8.5) * (0.65 + 0.9 * comb) * (1.0 + 0.6 * swell);

            // Prominences: ragged pink tongues that hug the limb.
            if (r < 0.32) {
                float tongue = noise3(vec3(around * 9.0, t * 0.05 + 21.0)) * 0.65 + noise3(vec3(around * 24.0, r * 9.0 - t * 0.12)) * 0.35;
                float height = 0.24 * smoothstep(0.56, 0.86, tongue) * (1.0 + 0.5 * swell);
                light += vec3(1.0, 0.16, 0.13) * 3.0 * smoothstep(height, 0.0, r) * step(0.004, height);
            }

            // The thin ring itself, never thinner than a pixel, with one bead where the light breaks through.
            float width = max(0.0026, pixel * 0.9);
            float rim = (angle - RADIUS) / width;
            float beadAngle = 0.9 + 0.35 * sin(t * 0.021);
            float facing = max(dot(around, vec2(cos(beadAngle), sin(beadAngle))), 0.0);
            float bead = pow(facing, 90.0);
            light += vec3(1.0, 0.90, 0.80) * exp(-max(rim - 1.0, 0.0) * 0.55) * (1.5 + 3.2 * pow(facing, 7.0) + 1.2 * swell);
            light += vec3(1.0, 0.80, 0.62) * bead * exp(-r * 6.0) * (1.6 + 2.6 * swell);
        }
        light *= disc;
    }

    // The disc is a hole in the sky, faintly lit by the ring from behind.
    vec3 face = vec3(0.0055, 0.0010, 0.0014) + vec3(0.055, 0.008, 0.006) * exp(min(x, 0.0) * 11.0);
    vec3 color = mix(face, sky, disc) + light;

    // Thin cloud streets on a flat layer, so they converge toward the horizon.
    float above = smoothstep(-0.02, 0.05, h);
    if (above > 0.0) {
        vec2 plane = d.xz / (max(h, 0.0) + 0.16);
        vec3 p = vec3(plane.x * 0.80 + plane.y * 0.14 + t * 0.012, plane.y * 2.05 - plane.x * 0.16, t * 0.012);
        float roll = noise3(p * 0.8 + 11.0);
        p.y += roll * 1.5;
        float mass = fbm(p, 6);
        // Lit from the sun's side: compare the density one step toward it.
        vec2 toSun = normalize(vec2(0.0, SUN.z / (SUN.y + 0.16)) - plane + vec2(1e-4));
        float ahead = fbm(p + vec3(toSun.x * 0.80, toSun.y * 2.05, 0.0) * 0.13, 4) + 0.02;
        float density = smoothstep(0.44, 0.62, mass) * above;
        float thin = density * (1.0 - density) * 4.0;
        float lit = clamp(0.5 + (mass - ahead) * 6.5, 0.0, 1.0);
        float behind = exp(-angle * 2.3);
        vec3 cloud = vec3(0.017, 0.0024, 0.0045) + vec3(0.13, 0.014, 0.010) * low;
        cloud += vec3(0.95, 0.15, 0.050) * lit * (behind * (0.75 + 0.5 * swell) + 0.055 * low);
        cloud += vec3(1.0, 0.27, 0.085) * thin * behind * (0.42 + 0.5 * swell);
        // In front of the disc there is nothing behind the veil to light it; the bright ring still burns through.
        cloud *= mix(0.16, 1.0, disc);
        color = mix(color, cloud + light * 0.16, density * 0.90);
    }

    // Everything settles into the haze that terrain fog uses.
    color = mix(color, HAZE, smoothstep(0.085, -0.065, h));
    color = 1.0 - exp(-max(color * themeTint, vec3(0.0)) * 1.25);
    OutColor = vec4(clamp(color + dither(), 0.0, 1.0), VisualsColorAlpha.a);
}
