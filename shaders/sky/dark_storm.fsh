#version 330
// Original dark storm: monochrome storm clouds lit pale from the horizon, with lightning.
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

const float PI = 3.14159265;
const float TAU = 6.28318531;
const int CHANNELS = 4;
const int BRANCHES = 5;
// Dim stepped leader before the return stroke lights the whole channel.
const float LEADER = 0.18;
const float LIFETIME = 1.3;

float hash11(float p) {
    p = fract(p * 0.1031);
    p *= p + 33.33;
    p *= p + p;
    return fract(p);
}

// Value noise lattice from visuals_noise.png (tools/generate_sky_noise.py): one bilinear fetch with smoothstep
// weights replaces eight corner hashes per call, which were most of this sky's frame time. Cells wrap to the
// 256-texel period before the fetch, so coordinates stay exact however far the clouds drift.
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

// Integer lattice hash: neighboring cells must agree bit for bit on their shared vertex. A float
// hash of (i + 1) * k lets the compiler round each side differently and the path visibly jumps.
float lattice(int i, float seed) {
    uint x = uint(i + 1048576) ^ (uint(seed * 97.0) * 0x9E3779B9u);
    x ^= x >> 16u; x *= 0x7FEB352Du;
    x ^= x >> 15u; x *= 0x846CA68Bu;
    x ^= x >> 16u;
    return float(x) * (2.0 / 4294967296.0) - 1.0;
}

// Piecewise-linear zigzag gives the sharp kinks of a real discharge path. Returns value and slope.
vec2 zigzag(float x, float seed) {
    float i = floor(x);
    float a = lattice(int(i), seed);
    float b = lattice(int(i) + 1, seed);
    return vec2(mix(a, b, x - i), b - a);
}

// Fractal sideways offset of a channel (radians) and its derivative along the channel.
vec2 channel(float x, float span, float seed, int octaves) {
    float frequency = 3.2 / span;
    float amplitude = 0.075 * span;
    vec2 sum = vec2(0.0);
    for (int i = 0; i < 6; i++) {
        if (i >= octaves) break;
        vec2 z = zigzag(x * frequency, seed + float(i) * 13.17);
        sum += vec2(z.x * amplitude, z.y * amplitude * frequency);
        frequency *= 2.3;
        amplitude *= 0.47;
    }
    return sum;
}

// Perpendicular distance from the sideways offset. The slope correction only holds near the
// channel; far away it would jump at every kink and streak the glow, so it fades out with distance.
float perpendicular(float raw, float slope, float width) {
    return raw / mix(1.0, sqrt(1.0 + slope * slope), exp(-raw / (width * 1.5)));
}

float bow(float along, float span, float seed) {
    // Long crawlers follow the cloud base in a gentle arc instead of a ruler line.
    return 0.06 * span * sin(PI * clamp(along, 0.0, 1.0)) * (hash11(seed + 2.3) - 0.35);
}

void strike(int index, float azimuth, float elevation, float pixel, float rate, float front,
            vec3 accent, inout vec3 bolt, inout float flash) {
    float fi = float(index);
    float period = max((2.4 + 1.3 * fi) / rate, LIFETIME + 0.2);
    float clock = VisualsTimeResolution.x + fi * 0.731 * period;
    float slot = floor(clock / period);
    float seed = fract(slot * 0.1373 + fi * 0.377) * 991.0;
    float kind = hash11(seed);
    float age = clock - slot * period - hash11(seed + 1.7) * (period - LIFETIME);
    // Half the slots strike, some only flash inside the clouds and the rest stay dark.
    if (kind > 0.8 || age < 0.0 || age > LIFETIME) return;

    float pulses = 1.0 + floor(hash11(seed + 8.9) * 3.0);
    float flicker = 0.0;
    for (int k = 0; k < 3; k++) {
        if (float(k) >= pulses) break;
        float onset = LEADER + float(k) * (0.09 + 0.06 * hash11(seed + 9.7 + float(k)));
        if (age >= onset) flicker = max(flicker, exp(-(age - onset) * 11.0) * (1.0 - 0.22 * float(k)));
    }
    float afterglow = age > LEADER ? exp(-(age - LEADER) * 2.6) : 0.0;
    float fade = smoothstep(LIFETIME, LIFETIME - 0.3, age);

    float az0 = hash11(seed + 3.1) * TAU;
    float el0 = mix(0.12, 0.58, hash11(seed + 4.3));
    vec2 local = vec2((mod(azimuth - az0 + PI, TAU) - PI) * cos(el0), elevation - el0);

    if (kind > 0.5) {
        float sheet = exp(-dot(local, local) * 2.2);
        flash += (flicker + 0.2 * afterglow) * (sheet * 1.4 + 0.06) * fade;
        return;
    }

    float span = mix(0.85, 1.9, hash11(seed + 5.9));
    float tilt = (hash11(seed + 6.7) - 0.5) * 0.45;
    float dir = hash11(seed + 7.3) < 0.5 ? -1.0 : 1.0;
    float c = cos(tilt), s = sin(tilt);
    vec2 p = vec2(c * local.x + s * local.y, -s * local.x + c * local.y);
    float along = p.x / span + 0.5;
    float travel = dir > 0.0 ? along : 1.0 - along;
    float lead = clamp(age / LEADER, 0.0, 1.0);
    float energy = (max(flicker, 0.22 * afterglow) + (age < LEADER ? 0.3 : 0.0)) * fade;

    float width = max(0.0024, pixel * 0.85);
    float halo = width * 7.0;

    // Main channel. Overshoot past the ends or the leader front rounds the stroke into a cap,
    // so the halo and bloom never show a hard edge.
    vec2 h = channel(p.x, span, seed, 6);
    float offset = perpendicular(abs(p.y - h.x - bow(along, span, seed)), h.y, width);
    float over = max(max(-along, along - 1.0), travel - lead);
    float dist = length(vec2(max(over, 0.0) * span, offset));
    float taper = mix(0.5, 1.0, smoothstep(0.0, 0.2, min(along, 1.0 - along)));
    float w = width * taper;
    float core = exp(-dist * dist / (w * w));
    float glow = exp(-dist / halo);
    float bloom = 1.0 / (1.0 + dist * dist / 0.0025);
    float tip = age < LEADER ? exp(-length(vec2((travel - lead) * span, offset)) / 0.012) : 0.0;

    float branchCore = 0.0;
    float branchGlow = 0.0;
    for (int j = 0; j < BRANCHES; j++) {
        float bj = seed + 20.0 + float(j) * 5.31;
        float origin = mix(0.08, 0.85, hash11(bj));
        float originAlong = dir > 0.0 ? origin : 1.0 - origin;
        float ox = (originAlong - 0.5) * span;
        float reach = span * mix(0.12, 0.34, hash11(bj + 1.0));
        // A channel strays at most 0.142 of its span sideways and the bow 0.039. Beyond that plus 14 halos the
        // branch adds less than a hundred-thousandth, so most pixels stop before any zigzag is evaluated.
        if (length(p - vec2(ox, 0.0)) > reach * 1.284 + span * 0.181 + halo * 14.0) continue;
        vec2 start = vec2(ox, channel(ox, span, seed, 6).x + bow(originAlong, span, seed));
        // Forks run ahead with the leader, mostly down toward the ground and sometimes up.
        float angle = mix(0.35, 1.05, hash11(bj + 2.0)) * (hash11(bj + 3.0) < 0.72 ? -1.0 : 1.0);
        vec2 forward = vec2(dir * cos(angle), sin(angle));
        vec2 rel = p - start;
        float bx = dot(rel, forward);
        float bt = bx / reach;
        // Skip only where the branch glow has fully decayed, or the cut shows as a straight seam.
        if (max(-bt, bt - 1.0) * reach > halo * 14.0) continue;
        if (abs(dot(rel, vec2(-forward.y, forward.x))) > reach * 0.284 + halo * 14.0) continue;
        vec2 bh = channel(bx, reach, bj, 4);
        float boff = perpendicular(
            abs(dot(rel, vec2(-forward.y, forward.x)) - (bh.x - channel(0.0, reach, bj, 4).x)), bh.y, width);
        float grown = clamp((age / LEADER - origin) * 5.0, 0.0, 1.0);
        float bover = max(-bt, bt - grown);
        float bdist = length(vec2(max(bover, 0.0) * reach, boff));
        float bw = width * mix(0.75, 0.3, clamp(bt, 0.0, 1.0));
        float strength = (1.0 - 0.75 * clamp(bt, 0.0, 1.0)) * step(0.001, grown);
        branchCore += exp(-bdist * bdist / (bw * bw)) * strength * 0.85;
        branchGlow += exp(-bdist / (halo * 1.1)) * strength * 0.5;
    }

    // White-hot core and a cold white glow; the theme only tints it lightly. Low scud partly hides the channel.
    vec3 hot = vec3(1.0);
    vec3 tint = mix(vec3(0.86, 0.9, 1.0), accent, 0.15);
    bolt += hot * ((core + branchCore) * 2.6 + tip * 1.5) * energy * (1.0 - 0.55 * front);
    bolt += tint * ((glow + branchGlow) * 0.9 + bloom * 0.35) * energy;
    flash += energy * (exp(-dist * 3.5) * 1.2 + 0.15);
}

// Streaks that radiate from the viewer toward the horizon: long along the radius, narrow across it.
float streaks(vec2 uv, float t) {
    float radius = length(uv);
    vec2 around = radius < 1e-4 ? vec2(0.0, 1.0) : uv / radius;
    // Angular position on a circle keeps the pattern continuous across the azimuth wrap.
    vec3 p = vec3(around * 3.2, log(radius + 1.0) * 1.1 - t * 0.03);
    return fbm(p + vec3(0.0, 0.0, t * 0.01), 4);
}

void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    vec3 accent = max(VisualsColorAlpha.rgb, vec3(0.05));
    float h = clamp(d.y, -1.0, 1.0);
    vec2 horizontal = dot(d.xz, d.xz) < 1e-10 ? vec2(0.0, 1.0) : d.xz;
    float azimuth = atan(horizontal.x, horizontal.y);
    float elevation = asin(h);
    float pixel = 2.0 * tan(radians(VisualsCamera.z) * 0.5) / max(VisualsTimeResolution.z, 1.0);
    // The theme only shifts the grey slightly; the storm stays monochrome.
    vec3 tint = mix(vec3(1.0), accent / max(max(accent.r, accent.g), max(accent.b, 1e-3)), 0.08);

    // Full haze from here down, where only a flash still shows: no clouds to compute.
    if (h <= -0.07) {
        vec3 bolt = vec3(0.0);
        float flash = 0.0;
        for (int i = 0; i < CHANNELS; i++)
            strike(i, azimuth, elevation, pixel, max(VisualsMotion.w, 0.05), 0.0, accent, bolt, flash);
        vec3 ground = vec3(0.075, 0.077, 0.082) + mix(vec3(0.78, 0.8, 0.86), accent, 0.12) * flash * 0.03;
        OutColor = vec4(1.0 - exp(-max(ground * tint, vec3(0.0)) * 1.2), VisualsColorAlpha.a);
        return;
    }

    // Near-black overhead, a pale grey glow low around the horizon.
    float low = exp(-max(h, 0.0) * 4.5);
    vec3 zenith = vec3(0.008, 0.008, 0.010);
    vec3 glow = vec3(0.20, 0.205, 0.215);
    vec3 sky = mix(zenith, glow, low);

    // Flattened dome; its projection stretches the clouds into streaks converging on the horizon.
    vec2 uv = d.xz / (max(h, 0.0) * 0.9 + 0.12);
    vec2 wind = vec2(0.04, 0.016) * t;
    vec3 q = vec3(uv * 0.38 + wind * 0.5, t * 0.012);
    vec2 warp = vec2(fbm(q, 4), fbm(q + vec3(5.2, 1.3, 7.7), 4)) - 0.5;
    vec3 cp = vec3(uv * 0.75 + warp * 2.1 + wind, t * 0.02);
    float base = fbm(cp, 6);
    // Radial streaks only away from the zenith, where their angular coordinate would pinwheel.
    float streak = mix(0.47, streaks(uv + warp * 0.6, t), smoothstep(0.4, 1.6, length(uv)));
    // Ridged noise draws thin bright filaments through the cloud body.
    float filament = 1.0 - abs(2.0 * noise3(cp * 2.4 + vec3(1.7, 0.0, t * 0.035)) - 1.0);
    float shape = base * 0.65 + streak * 0.45 + 0.14 * (filament - 0.5);
    // Below the horizon the dome projection stops varying with height, so the clouds end there.
    float density = smoothstep(0.38, 0.70, shape) * smoothstep(-0.03, 0.015, h);
    float relief = clamp(0.5 + (base - fbm(cp + vec3(0.12, 0.0, -0.09), 3)) * 5.0, 0.0, 1.0);

    // Lit from the bright horizon: pale wisps low down, charcoal clouds overhead.
    float light = mix(0.07, 1.0, pow(low, 0.8));
    vec3 deep = vec3(0.014, 0.014, 0.016);
    vec3 pale = vec3(0.80, 0.81, 0.84);
    vec3 cloud = mix(deep, pale, light * (0.3 + 0.7 * relief) * (0.55 + 0.45 * filament));
    vec3 color = mix(sky, cloud, density);
    // Distant clouds melt into the horizon glow instead of shimmering at the dome edge.
    color = mix(color, glow * 0.9, smoothstep(0.14, -0.02, h) * 0.6);

    vec3 bolt = vec3(0.0);
    float flash = 0.0;
    float rate = max(VisualsMotion.w, 0.05);
    for (int i = 0; i < CHANNELS; i++)
        strike(i, azimuth, elevation, pixel, rate, density * 0.6, accent, bolt, flash);

    // The flash lights cloud edges toward the viewer and glows from inside dense cores.
    vec3 flashTint = mix(vec3(0.78, 0.8, 0.86), accent, 0.12);
    color += flashTint * flash * mix(0.55, 1.0, relief) * (0.3 + 0.9 * density) * 0.5;
    color += flashTint * flash * (1.0 - density) * 0.1;
    color += bolt;

    // Below the horizon everything settles into dark haze that matches the terrain fog.
    vec3 haze = vec3(0.075, 0.077, 0.082);
    color = mix(color, haze + flashTint * flash * 0.03, smoothstep(0.0, -0.07, h));

    color *= tint;
    color = 1.0 - exp(-max(color, vec3(0.0)) * 1.2);
    OutColor = vec4(color, VisualsColorAlpha.a);
}
