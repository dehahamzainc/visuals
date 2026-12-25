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

// The planet is a real unit sphere 1/sin(23.5 degrees) away, 33 degrees above the horizon toward +Z, with rings in
// its equator plane. Everything is intersected analytically, so shadows and occlusion come out exact.
const vec3 PLANET = vec3(0.0, 0.5446, 0.8387);
const float DISTANCE = 2.508;
// Orthonormal planet frame; POLE leans toward the viewer and to the side, so the rings sweep overhead.
const vec3 POLE = vec3(0.3890, 0.5735, -0.7210);
const vec3 EAST = vec3(0.9135, -0.3411, 0.2215);
const vec3 NORTH = vec3(0.1189, 0.7448, 0.6566);
// Toward the distant sun, up and to the right of the planet, on the viewer's side.
const vec3 LIGHT = vec3(-0.7210, 0.2329, -0.6527);
const float RING_IN = 1.28;
const float RING_OUT = 2.22;

float hashLine(float x, float seed) {
    return noise3(vec3(x, seed, 0.5));
}

// Opacity and brightness of the rings at a distance from the planet's center. Grooves finer than the pixel fade to
// their mean instead of shimmering.
vec2 ringlets(float r, float footprint) {
    float inside = smoothstep(RING_IN, RING_IN + 0.05, r) * smoothstep(RING_OUT, RING_OUT - 0.025, r);
    if (inside <= 0.0) return vec2(0.0);
    float broad = hashLine(r * 9.0, 3.0);
    float middle = mix(0.5, hashLine(r * 41.0, 11.0), 1.0 / (1.0 + pow(footprint * 55.0, 2.0)));
    float fine = mix(0.5, hashLine(r * 170.0, 23.0), 1.0 / (1.0 + pow(footprint * 230.0, 2.0)));
    float opacity = 0.30 + 0.62 * smoothstep(0.18, 0.70, broad * 0.62 + middle * 0.38);
    // Faint inner ring, one wide division and one thin gap.
    opacity *= mix(0.30, 1.0, smoothstep(1.42, 1.50, r));
    float soft = 0.008 + footprint;
    opacity *= 1.0 - 0.94 * smoothstep(1.868 - soft, 1.868 + soft, r) * smoothstep(1.945 + soft, 1.945 - soft, r);
    opacity *= 1.0 - 0.80 * smoothstep(2.115 - soft, 2.115 + soft, r) * smoothstep(2.130 + soft, 2.130 - soft, r) * min(1.0, 0.015 / soft);
    opacity *= 0.72 + 0.56 * fine;
    return vec2(clamp(opacity, 0.0, 1.0) * inside, 0.62 + 0.42 * middle + 0.30 * (fine - 0.5));
}

// A small cratered moon: xyz is premultiplied color, w coverage.
vec4 moon(vec3 d, vec3 center, float radius, vec3 tint, float seed, float pixel) {
    vec3 offset = d - center;
    float distance = length(offset);
    if (distance > radius + pixel * 2.0) return vec4(0.0);
    float rim = distance / radius;
    vec3 normal = normalize(offset / radius - center * sqrt(max(1.0 - rim * rim, 0.0)));
    float ground = fbm(normal * 3.2 + seed, 4);
    float bump = ground - fbm(normal * 3.2 + seed + LIGHT * 0.16, 4);
    float lit = max(dot(normal, LIGHT) + bump * 1.6, 0.0) * smoothstep(-0.05, 0.12, dot(normal, LIGHT));
    float coverage = smoothstep(radius + pixel, radius - pixel, distance);
    vec3 color = tint * (0.50 + 0.85 * ground) * lit * 1.35 + vec3(0.010, 0.026, 0.032);
    return vec4(color * coverage, coverage);
}

void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    float h = d.y;
    vec3 accent = max(VisualsColorAlpha.rgb, vec3(0.05));
    vec3 themeTint = mix(vec3(1.0), accent / max(accent.r, max(accent.g, accent.b)), 0.08);
    const vec3 HAZE = vec3(0.330, 0.245, 0.158);

    // Complete haze below here.
    if (h <= -0.07) {
        OutColor = vec4(1.0 - exp(-HAZE * themeTint * 1.2) + dither(), VisualsColorAlpha.a);
        return;
    }

    float pixel = 2.0 * tan(radians(VisualsCamera.z) * 0.5) / max(VisualsTimeResolution.z, 1.0);
    float up = max(h, 0.0);
    float low = exp(-up * 4.6);
    float sunward = max(dot(d, LIGHT), 0.0);

    // Petrol night that turns to teal and then warm sand dust at the horizon.
    vec3 sky = mix(vec3(0.0055, 0.018, 0.030), vec3(0.030, 0.125, 0.145), exp(-up * 2.4));
    sky = mix(sky, vec3(0.62, 0.420, 0.225), low * low * (0.55 + 0.45 * sunward));
    float cloud = fbm(d * 2.3 + vec3(3.0, t * 0.004, 0.0), 4);
    float veil = fbm(d * 5.1 + vec3(0.0, 7.0, t * 0.006), 4);
    sky += vec3(0.020, 0.085, 0.088) * smoothstep(0.40, 0.80, cloud) * (0.35 + 1.1 * veil);
    sky += vec3(0.095, 0.058, 0.026) * smoothstep(0.52, 0.86, 1.0 - cloud) * veil * 0.8;

    // Ring plane first: its distance decides what is in front of the planet.
    vec3 origin = -PLANET * DISTANCE;
    float slope = dot(d, POLE);
    float ringAt = -dot(origin, POLE) / (abs(slope) < 1e-5 ? 1e-5 : slope);
    vec3 ringPoint = origin + d * ringAt;
    float ringRadius = length(ringPoint);
    vec4 ring = vec4(0.0);
    if (ringAt > 0.0 && ringRadius > RING_IN && ringRadius < RING_OUT) {
        float footprint = pixel * ringAt / max(abs(slope), 0.03);
        vec2 band = ringlets(ringRadius, footprint);
        // The planet's shadow lies across the far side.
        float along = dot(ringPoint, LIGHT);
        float aside = length(ringPoint - LIGHT * along);
        float shade = along < 0.0 ? smoothstep(0.965, 1.035, aside) : 1.0;
        // Ice scatters forward: brighter around the sun's side, with slow density waves running around.
        vec2 turn = vec2(dot(ringPoint, EAST), dot(ringPoint, NORTH)) / ringRadius;
        float wave = noise3(vec3(turn * 3.0, ringRadius * 7.0 - t * 0.02));
        vec3 tone = mix(vec3(0.98, 0.80, 0.56), vec3(0.62, 0.86, 0.84), smoothstep(1.45, 2.15, ringRadius + (band.y - 0.8) * 0.5));
        float glow = 0.86 + 0.34 * wave + 0.45 * pow(sunward, 3.0);
        ring = vec4(tone * band.y * glow * (0.035 + 0.965 * shade), band.x);
    }

    // Nearest approach to the planet's center gives the disc, its soft edge and the air around it.
    float reach = dot(-origin, d);
    float approach = length(origin + d * reach);
    float edge = pixel * reach;
    float disc = reach > 0.0 ? smoothstep(1.0 + edge, 1.0 - edge, approach) : 0.0;
    float hitAt = reach - sqrt(max(1.0 - approach * approach, 0.0));
    bool ringInFront = ringAt < hitAt;

    vec3 color = sky;
    float open = (1.0 - disc) * (1.0 - ring.w * 0.92);
    if (open > 0.0) {
        vec3 field = stars(d, 71.0, 0.24, 0.0014, pixel, t) + stars(d, 37.0, 0.12, 0.0022, pixel, t + 40.0);
        color += field * smoothstep(0.04, 0.38, h) * open * 1.25;
    }
    if (reach > 0.0 && approach > 1.0 - edge * 2.0 && approach < 1.8) {
        vec3 limb = normalize(origin + d * reach);
        float day = smoothstep(-0.35, 0.75, dot(limb, LIGHT));
        float air = max(approach - 1.0, 0.0);
        color += (vec3(0.30, 0.72, 0.74) * exp(-air * 30.0) * 0.62 + vec3(0.10, 0.27, 0.29) * exp(-air * 6.5) * 0.42) * day;
    }
    if (!ringInFront) color = mix(color, ring.rgb, ring.w);

    if (disc > 0.0) {
        vec3 n = normalize(origin + d * hitAt);
        float latitude = dot(n, POLE);
        float spin = mod(t * 0.010, 6.28318531);
        float cs = cos(spin), sn = sin(spin);
        vec2 equator = vec2(dot(n, EAST), dot(n, NORTH));
        equator = vec2(cs * equator.x - sn * equator.y, sn * equator.x + cs * equator.y);
        vec3 p = vec3(equator, latitude);

        // Two rounds of domain warping, stretched along the bands, curl their edges into festoons and eddies.
        vec3 q = p * vec3(2.4, 2.4, 7.5);
        vec2 drift = vec2(fbm(q + vec3(0.0, 0.0, t * 0.010), 4), fbm(q + vec3(5.2, 1.3, 7.1 - t * 0.008), 4)) - 0.47;
        vec3 q2 = p * vec3(5.5, 5.5, 17.0) + vec3(drift.x * 3.4, drift.y * 3.4, drift.x * 4.6);
        float eddies = fbm(q2 + vec3(1.7, 9.2, t * 0.016), 5) - 0.48;

        // One long-lived storm; its spiral pulls the bands around itself.
        const vec3 STORM = vec3(0.6055, -0.7400, 0.2930);
        vec3 toStorm = p - STORM;
        float oval = length(toStorm * vec3(1.0, 1.0, 2.1)) / 0.215 + eddies * 0.85 + drift.y * 0.5;
        float calm = exp(-oval * oval * 0.9);

        float lat = latitude + drift.x * 0.085 + eddies * 0.060 - calm * toStorm.z * 0.55;
        float wide = hashLine(lat * 5.2 + 20.0, 41.0);
        float bands = hashLine(lat * 13.0 + 40.0, 57.0);
        float streaks = hashLine(lat * 47.0 + eddies * 3.0 + 80.0, 71.0);
        float tone = wide * 0.50 + bands * 0.36 + streaks * 0.14 + eddies * 0.34;

        vec3 gas = mix(vec3(0.050, 0.205, 0.235), vec3(0.155, 0.455, 0.455), smoothstep(0.22, 0.44, tone));
        gas = mix(gas, vec3(0.80, 0.665, 0.455), smoothstep(0.39, 0.55, tone));
        gas = mix(gas, vec3(0.97, 0.90, 0.755), smoothstep(0.54, 0.72, tone));
        gas = mix(gas, vec3(0.62, 0.300, 0.150), smoothstep(0.60, 0.80, bands) * smoothstep(0.62, 0.36, wide) * 0.75);
        float curl = 0.5 + 0.5 * sin(oval * 12.0 - atan(toStorm.z * 2.1, dot(toStorm.xy, vec2(0.774, 0.633))) * 2.0 + eddies * 9.0);
        gas = mix(gas, mix(vec3(0.60, 0.235, 0.115), vec3(0.88, 0.62, 0.40), curl * smoothstep(0.0, 0.45, oval) * 0.62), smoothstep(1.05, 0.55, oval) * 0.88);
        gas = mix(gas, vec3(0.055, 0.225, 0.250), smoothstep(0.55, 0.95, abs(latitude)) * 0.62);
        gas *= 0.80 + 0.75 * (eddies + 0.27);

        float sun = dot(n, LIGHT);
        float facing = max(-dot(n, d), 0.0);
        float day = smoothstep(-0.10, 0.22, sun) * (0.22 + 0.98 * max(sun, 0.0));
        // Shadow of the rings: follow the light from the cloud tops back to the ring plane.
        float back = -latitude / dot(LIGHT, POLE);
        if (back > 0.0) {
            float crossing = length(n + LIGHT * back);
            day *= 1.0 - 0.86 * ringlets(crossing, 0.012).x;
        }
        vec3 planet = gas * day * vec3(1.42, 1.30, 1.15) * (0.42 + 0.58 * sqrt(facing));
        // A thin sunset along the terminator, scattering at the limb and ringshine on the night side.
        planet += vec3(0.42, 0.12, 0.035) * gas * exp(-pow((sun - 0.03) * 9.0, 2.0)) * 0.9;
        planet += vec3(0.24, 0.66, 0.70) * pow(1.0 - facing, 3.2) * smoothstep(-0.25, 0.55, sun) * 0.85;
        planet += gas * vec3(0.020, 0.036, 0.042);
        color = mix(color, planet, disc);
    }
    if (ringInFront) color = mix(color, ring.rgb, ring.w);

    // Two small moons drift slowly back and forth, one across the planet's face.
    vec3 first = normalize(PLANET + vec3(0.62 + 0.10 * sin(t * 0.0083), 0.10 + 0.05 * sin(t * 0.0061 + 1.0), 0.0));
    vec3 second = normalize(PLANET + vec3(-0.30 + 0.30 * sin(t * 0.0127 + 0.6), -0.22 + 0.06 * sin(t * 0.0097), 0.0));
    vec4 body = moon(d, first, 0.050, vec3(0.86, 0.80, 0.70), 3.0, pixel);
    color = color * (1.0 - body.w) + body.rgb;
    body = moon(d, second, 0.023, vec3(0.62, 0.78, 0.80), 31.0, pixel);
    color = color * (1.0 - body.w) + body.rgb;

    // Air in front of the lower planet and rings, then the haze that terrain fog uses.
    vec3 dust = vec3(0.50, 0.365, 0.220);
    color = mix(color, dust, exp(-up * 7.5) * 0.62);
    color = mix(color, HAZE, smoothstep(0.085, -0.065, h));
    color = 1.0 - exp(-max(color * themeTint, vec3(0.0)) * 1.2);
    OutColor = vec4(clamp(color + dither(), 0.0, 1.0), VisualsColorAlpha.a);
}
