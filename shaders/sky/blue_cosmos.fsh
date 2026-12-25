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

// One sheet of cumulus over the viewer. The thickness is sampled twice, the second time a step toward the light, and
// the difference shades every lobe. xyz is premultiplied light, w coverage. The added height bends the sheet down at
// the horizon like a curved atmosphere.
float heap(vec3 p, float cover, int octaves) {
    float mass = noise3(p * 0.80 + 4.0) * 0.64 + noise3(OCTAVE * p * 1.9) * 0.36;
    if (mass < cover - 0.185) return -1.0;
    return (mass - cover) * 1.55 + (billow(p * 2.3 + vec3(mass * 1.1, 0.0, 0.0), octaves) * smoothstep(cover - 0.185, cover - 0.095, mass) - 0.21) * 0.95;
}

vec4 sheet(vec3 d, float t, float scale, float seed, vec3 light, vec3 lit, vec3 shade, float cover) {
    if (d.y <= 0.012) return vec4(0.0);
    float bend = d.y + 0.17;
    vec3 p = vec3(d.xz / bend * scale + vec2(t * 0.020, t * 0.008) * scale, seed + t * 0.012);
    float density = heap(p, cover, 5);
    if (density <= 0.0) return vec4(0.0);
    vec2 way = light.xz / (light.y + 0.17) - d.xz / bend;
    float gap = length(way);
    way *= 0.085 / max(gap, 0.25);
    float relief = density - max(heap(p + vec3(way, 0.05), cover, 4), 0.0);
    float toward = max(dot(d, light), 0.0);
    float silver = 0.66 + 0.60 * toward * toward + 1.5 * pow(toward, 12.0);
    float coverage = 1.0 - exp(-density * 8.0);
    float edge = exp(-density * 5.5);
    float form = clamp(0.24 + relief * 4.2, 0.0, 1.7);
    vec3 color = shade * (0.35 + 1.0 * exp(-density * 2.0)) + lit * silver * (form * 0.60 + edge * 0.34);
    coverage *= smoothstep(0.012, 0.14, d.y);
    return vec4(color * coverage, coverage);
}

// A meteor now and then: each slot of time draws one short streak somewhere above the horizon.
float meteor(vec3 d, float t, float period, float seed) {
    float slot = floor(t / period);
    float at = (t - slot * period) / 1.1;
    if (at > 1.0) return 0.0;
    uint h = scramble(uint(int(mod(slot, 65536.0))) * 7919u + uint(seed));
    float turn = float(h & 1023u) * 0.0061359;
    float rise = 0.45 + 0.40 * float(h >> 10u & 1023u) / 1023.0;
    vec3 from = normalize(vec3(cos(turn), rise, sin(turn)));
    vec3 way = normalize(cross(from, vec3(0.3, 1.0, float(h >> 20u & 255u) / 128.0 - 1.0)));
    if (way.y > 0.0) way = -way;
    vec3 off = d - from;
    float along = dot(off, way) - at * 0.55;
    float aside = length(off - way * dot(off, way));
    return exp(-aside * aside * 400000.0) * smoothstep(-0.20, 0.0, along) * smoothstep(0.004, 0.0, along) * sin(at * 3.14159265);
}

// Three landmarks share one sky: a spiral galaxy toward +Z, the Milky Way arching overhead beside it, and a young
// star cluster in glowing gas toward -Z. Clouds all around take their light from whichever is nearer.
const vec3 CORE = vec3(0.0, 0.6157, 0.7880);
const vec3 AXIS = vec3(0.4090, 0.1995, -0.8905);
const vec3 ACROSS = vec3(0.7535, 0.1501, 0.6401);
const vec3 HEART = vec3(-0.6330, 0.3600, 0.6853);
const vec3 CLUSTER = vec3(0.3496, 0.5494, -0.7589);

// Below the horizon: a sea of clouds far underneath, lit by the same landmarks, with deep starry space in its gaps.
vec3 abyss(vec3 d, float t, float pixel) {
    vec3 mirrored = vec3(d.x, -d.y, d.z);
    vec3 light = normalize(mix(CLUSTER, CORE, smoothstep(-0.40, 0.40, d.z)));
    vec4 sea = sheet(mirrored, t * 0.7, 2.1, 83.0, light, vec3(0.30, 0.70, 1.45), vec3(0.012, 0.050, 0.150), 0.475);
    if (sea.w > 0.985) return sea.rgb;
    float gas = fbm(d * 3.4 + vec3(0.0, t * 0.010, 11.0), 4);
    float side = dot(d, ACROSS) + (gas - 0.47) * 0.45;
    float band = exp(-side * side * 20.0);
    vec3 color = vec3(0.006, 0.022, 0.080) + vec3(0.022, 0.130, 0.470) * smoothstep(0.30, 0.68, gas) * (0.60 + 1.3 * band);
    color += vec3(0.170, 0.080, 0.480) * smoothstep(0.50, 0.74, gas) * exp(-pow((side - 0.22) * 4.0, 2.0)) * 0.8;
    vec3 field = stars(d, 83.0, 0.45, 0.0012, pixel, t) * (1.0 + 1.3 * band) + stars(d, 31.0, 0.17, 0.0024, pixel, t + 40.0) * 1.3;
    color += field * 1.4;
    return color * (1.0 - sea.w) + sea.rgb;
}

void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    float h = d.y;
    const vec3 HAZE = vec3(0.026, 0.098, 0.260);
    float pixel = 2.0 * tan(radians(VisualsCamera.z) * 0.5) / max(VisualsTimeResolution.z, 1.0);
    // The haze band is complete here, so the two halves of the sky meet unseen.
    if (h <= -0.065) {
        vec3 below = mix(abyss(d, t, pixel), vec3(0.040, 0.155, 0.385), exp((h + 0.065) * 11.0) * 0.45);
        below = mix(below, HAZE, smoothstep(-0.185, -0.065, h));
        OutColor = vec4(clamp(1.0 - exp(-max(below, vec3(0.0)) * 1.35) + dither(), 0.0, 1.0), VisualsColorAlpha.a);
        return;
    }
    float up = max(h, 0.0);
    float young = length(d - CLUSTER);

    vec3 color = mix(vec3(0.0035, 0.010, 0.036), vec3(0.014, 0.070, 0.210), exp(-up * 3.6));
    vec3 field = stars(d, 83.0, 0.38, 0.0012, pixel, t) + stars(d, 43.0, 0.22, 0.0019, pixel, t + 40.0) + stars(d, 19.0, 0.11, 0.0031, pixel, t + 9.0) * 1.6;

    // Slow folds shared by the river and the gas around the cluster.
    vec3 fold = vec3(fbm(d * 2.7 + vec3(0.0, t * 0.012, 0.0), 2), fbm(d * 2.7 + vec3(5.2, 1.3, t * 0.010), 2), fbm(d * 2.7 + vec3(9.1, t * 0.009, 4.7), 2)) - 0.375;
    float gas = fbm(d * 5.0 + fold * 3.4 + vec3(0.0, 0.0, t * 0.014), 4);

    float side = dot(d, ACROSS) + fold.x * 0.20;
    float heart = max(dot(d, HEART), 0.0);
    float band = exp(-side * side * (30.0 - 14.0 * heart * heart));
    float rift = 0.0;
    if (band > 0.008) {
        float fine = billow(d * 9.0 + fold * 5.0 + vec3(t * 0.010, 0.0, 0.0), 3);
        rift = exp(-pow((side + 0.035 + fold.y * 0.20) * 11.0, 2.0)) * smoothstep(0.30, 0.56, gas + fold.z * 0.5);
        vec3 tone = mix(vec3(0.035, 0.190, 0.680), vec3(0.130, 0.500, 1.080), smoothstep(0.32, 0.68, gas));
        tone = mix(tone, vec3(0.72, 0.86, 1.05), pow(heart, 12.0) * 0.28 * band);
        color += tone * band * (0.18 + 2.7 * gas * gas) * (0.75 + 0.9 * (0.42 - fine)) * (0.95 + 0.45 * pow(heart, 5.0));
        color += vec3(0.180, 0.075, 0.450) * exp(-pow((side - 0.15) * 7.0, 2.0)) * smoothstep(0.42, 0.72, 0.5 + fold.z * 1.4) * gas * 1.4;
        color *= 1.0 - rift * 0.86 * smoothstep(0.1, 0.5, band);
        float crowd = band * (1.0 - rift * 0.9);
        field += stars(d, 97.0, 0.75, 0.0011, pixel, t) * 1.7 * crowd + stars(d, 151.0, 0.80, 0.0009, pixel, t) * crowd * 1.6;
    }

    // Glowing gas around the cluster, blue with violet folds, thinning out over the rest of the sky.
    vec3 glow = mix(vec3(0.015, 0.090, 0.420), vec3(0.060, 0.400, 0.950), smoothstep(0.36, 0.68, gas));
    glow = mix(glow, vec3(0.230, 0.110, 0.640), smoothstep(0.02, 0.26, fold.y) * 0.65);
    color += glow * smoothstep(0.28, 0.70, gas) * (0.05 + 1.6 * exp(-young * 2.1)) * (1.0 - band * 0.6);
    color += vec3(0.10, 0.36, 0.95) * exp(-young * 3.4) * 0.70 + vec3(0.55, 0.85, 1.15) * exp(-young * 10.0) * 0.55;

    // The disc is a real plane, so near arms are larger than far ones.
    vec3 east = normalize(cross(vec3(0.0, 1.0, 0.0), AXIS));
    vec3 north = cross(AXIS, east);
    float reach = dot(CORE, AXIS) / dot(d, AXIS);
    float near = length(d - CORE);
    if (reach > 0.0) {
        vec3 point = d * reach - CORE;
        vec2 q = vec2(dot(point, east), dot(point, north)) / 0.70;
        float r = length(q);
        float spin = t * 0.012;
        float c = cos(spin), s = sin(spin);
        vec2 g = vec2(c * q.x + s * q.y, c * q.y - s * q.x);
        if (r < 1.5) {
            float rough = fbm(vec3(g * 3.1, 2.0), 4) - 0.47;
            float fine = fbm(vec3(g * 11.0, t * 0.01), 4);
            float angle = atan(g.y, g.x);
            float wind = angle * 2.0 + log(max(r, 0.02)) * 5.2 + rough * 3.0;
            float arm = 0.5 + 0.5 * cos(wind);
            float spur = 0.5 + 0.5 * cos(wind * 2.0 + 1.9 + rough * 5.0);
            float lane = pow(0.5 + 0.5 * cos(wind + 1.15), 5.0);
            float disc = exp(-r * 2.5) * smoothstep(1.45, 0.55, r);
            float body = disc * (0.16 + 0.55 * exp(-r * 9.0) + 1.9 * pow(arm, 2.6) * smoothstep(-0.05, 0.30, r) + 0.35 * pow(spur, 3.0) * smoothstep(0.15, 0.6, r)) * (0.20 + 1.75 * fine * fine * 1.9);
            body *= 1.0 - 0.80 * lane * smoothstep(0.05, 0.22, r) * smoothstep(0.30, 0.62, fine + rough * 0.4);
            vec3 tone = mix(vec3(0.80, 0.84, 0.98), vec3(0.20, 0.52, 1.25), smoothstep(0.03, 0.46, r));
            tone = mix(tone, vec3(0.10, 0.30, 1.10), smoothstep(0.45, 1.1, r));
            color += tone * body * 2.3;
            // Young clusters sparkle along the arms.
            float knots = smoothstep(0.66, 0.86, noise3(vec3(g * 26.0, 5.0))) * pow(arm, 3.0) * smoothstep(0.12, 0.35, r) * smoothstep(1.2, 0.5, r);
            color += vec3(0.34, 0.66, 1.35) * knots * 0.42;
            vec3 dust = stars(normalize(vec3(g, 1.6)), 190.0, 0.62, 0.0011, pixel, t);
            color += dust * vec3(0.55, 0.80, 1.35) * smoothstep(1.3, 0.2, r) * (0.3 + arm);
        }
    }
    // The bulge is round, whatever the tilt of the disc.
    color += vec3(1.05, 0.92, 0.84) * exp(-near * near * 420.0) * 1.1 + vec3(0.50, 0.62, 1.00) * exp(-near * 11.0) * 0.85;
    color += vec3(0.030, 0.105, 0.330) * exp(-near * 3.2) * 0.9;
    color += field * smoothstep(0.02, 0.30, h) * 1.5;
    if (young < 0.40) {
        vec3 aside = normalize(cross(vec3(0.0, 1.0, 0.0), CLUSTER));
        vec3 tall = cross(CLUSTER, aside);
        const vec3 SEATS[5] = vec3[5](vec3(0.0, 0.0, 1.0), vec3(0.062, 0.030, 0.55), vec3(-0.048, 0.055, 0.42), vec3(-0.075, -0.038, 0.62), vec3(0.030, -0.066, 0.36));
        for (int i = 0; i < 5; i++) {
            vec3 off = d - normalize(CLUSTER + aside * SEATS[i].x + tall * SEATS[i].y);
            float gap = dot(off, off);
            float beat = SEATS[i].z * (0.92 + 0.08 * sin(t * 0.9 + float(i) * 2.1));
            color += vec3(0.80, 0.93, 1.15) * beat * (exp(-gap * 60000.0) * 3.0 + 0.00055 / (gap + 0.0012) * smoothstep(0.30, 0.0, sqrt(gap)));
        }
    }
    color += vec3(0.75, 0.90, 1.2) * (meteor(d, t, 7.0, 3.0) + meteor(d, t + 4.1, 11.0, 71.0)) * 1.6;

    // High nebula billows, then low drifting heaps in front. Both leave windows around the galaxy and the cluster.
    vec3 light = normalize(mix(CLUSTER, CORE, smoothstep(-0.40, 0.40, d.z)));
    float window = 0.30 * smoothstep(0.80, 0.965, dot(d, CORE)) + 0.22 * smoothstep(0.86, 0.985, dot(d, CLUSTER)) + 0.10 * band;
    float low = smoothstep(0.45, 0.10, h);
    vec3 p = d * 2.7 + vec3(17.3 + t * 0.012, 5.1 - t * 0.003, t * 0.006);
    float density = heap(p, 0.585 + window - 0.06 * low, 5);
    if (density > 0.0) {
        vec3 inward = normalize(light - d * dot(light, d) + 1e-4);
        float form = clamp(0.36 + (density - max(heap(p + inward * 0.11, 0.585 + window - 0.06 * low, 3), 0.0)) * 4.2, 0.0, 1.7);
        float shine = 0.50 + 1.30 * exp(-length(d - light) * 1.9);
        vec3 tone = mix(vec3(0.090, 0.380, 1.150), vec3(0.330, 0.240, 1.050), smoothstep(0.50, 0.76, noise3(p * 0.7 + 21.0)) * 0.8);
        vec3 lit = vec3(0.006, 0.026, 0.100) + mix(tone, vec3(0.36, 0.86, 1.40), smoothstep(0.45, 1.5, form) * 0.55) * form * shine * 0.90 + vec3(0.34, 0.74, 1.25) * exp(-density * 6.5) * shine * 0.40;
        color = mix(color, lit, 1.0 - exp(-density * 7.0));
    }
    vec4 cloud = sheet(d, t, 1.15, 7.0, light, vec3(0.32, 0.72, 1.45), vec3(0.010, 0.042, 0.125), 0.555 + window + 0.12 * smoothstep(0.30, 0.90, h));
    color = color * (1.0 - cloud.w) + cloud.rgb;

    color = mix(color, vec3(0.040, 0.155, 0.385), exp(-up * 9.0) * 0.50);
    color = mix(color, HAZE, smoothstep(0.045, -0.060, h));
    color = 1.0 - exp(-max(color, vec3(0.0)) * 1.35);
    OutColor = vec4(clamp(color + dither(), 0.0, 1.0), VisualsColorAlpha.a);
}
