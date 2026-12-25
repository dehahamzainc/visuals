#version 330
// Original purple spinning storm: overhead swirling violet cyclone, electric eye, and forked storm lightning.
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

mat2 rot2(float a) {
    float c = cos(a), s = sin(a);
    return mat2(c, -s, s, c);
}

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

// Integer lattice hash: neighboring cells agree bit for bit on their shared vertex.
float lattice(int i, float seed) {
    uint x = uint(i + 1048576) ^ (uint(seed * 97.0) * 0x9E3779B9u);
    x ^= x >> 16u; x *= 0x7FEB352Du;
    x ^= x >> 15u; x *= 0x846CA68Bu;
    x ^= x >> 16u;
    return float(x) * (2.0 / 4294967296.0) - 1.0;
}

vec2 zigzag(float x, float seed) {
    float i = floor(x);
    float a = lattice(int(i), seed);
    float b = lattice(int(i) + 1, seed);
    return vec2(mix(a, b, x - i), b - a);
}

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

float perpendicular(float raw, float slope, float width) {
    return raw / mix(1.0, sqrt(1.0 + slope * slope), exp(-raw / (width * 1.5)));
}

float bow(float along, float span, float seed) {
    return 0.06 * span * sin(PI * clamp(along, 0.0, 1.0)) * (hash11(seed + 2.3) - 0.35);
}

void strike(int index, float azimuth, float elevation, float pixel, float rate, float front,
            vec3 accent, inout vec3 bolt, inout float flash) {
    float fi = float(index);
    float period = max((2.2 + 1.15 * fi) / rate, LIFETIME + 0.2);
    float clock = VisualsTimeResolution.x + fi * 0.731 * period;
    float slot = floor(clock / period);
    float seed = fract(slot * 0.1373 + fi * 0.377) * 991.0;
    float kind = hash11(seed);
    float age = clock - slot * period - hash11(seed + 1.7) * (period - LIFETIME);
    if (kind > 0.84 || age < 0.0 || age > LIFETIME) return;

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
    float el0 = mix(0.14, 0.72, hash11(seed + 4.3));
    vec2 local = vec2((mod(azimuth - az0 + PI, TAU) - PI) * cos(el0), elevation - el0);

    if (kind > 0.52) {
        float sheet = exp(-dot(local, local) * 2.1);
        flash += (flicker + 0.22 * afterglow) * (sheet * 1.45 + 0.07) * fade;
        return;
    }

    float span = mix(0.85, 1.85, hash11(seed + 5.9));
    // Storm bolts arc both diagonally along the vortex bands and steeply down through the storm wall.
    float tilt = (hash11(seed + 6.7) - 0.5) * 1.15;
    float dir = hash11(seed + 7.3) < 0.5 ? -1.0 : 1.0;
    float c = cos(tilt), s = sin(tilt);
    vec2 p = vec2(c * local.x + s * local.y, -s * local.x + c * local.y);
    float along = p.x / span + 0.5;
    float travel = dir > 0.0 ? along : 1.0 - along;
    float lead = clamp(age / LEADER, 0.0, 1.0);
    float energy = (max(flicker, 0.22 * afterglow) + (age < LEADER ? 0.3 : 0.0)) * fade;

    float width = max(0.0024, pixel * 0.85);
    float halo = width * 7.5;

    vec2 h = channel(p.x, span, seed, 6);
    float offset = perpendicular(abs(p.y - h.x - bow(along, span, seed)), h.y, width);
    float over = max(max(-along, along - 1.0), travel - lead);
    float dist = length(vec2(max(over, 0.0) * span, offset));
    float taper = mix(0.5, 1.0, smoothstep(0.0, 0.2, min(along, 1.0 - along)));
    float w = width * taper;
    float core = exp(-dist * dist / (w * w));
    float glow = exp(-dist / halo);
    float bloom = 1.0 / (1.0 + dist * dist / 0.0028);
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
        float angle = mix(0.35, 1.05, hash11(bj + 2.0)) * (hash11(bj + 3.0) < 0.72 ? -1.0 : 1.0);
        vec2 forward = vec2(dir * cos(angle), sin(angle));
        vec2 rel = p - start;
        float bx = dot(rel, forward);
        float bt = bx / reach;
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
        branchGlow += exp(-bdist / (halo * 1.15)) * strength * 0.55;
    }

    // Lavender-white core with electric magenta-violet discharge glow.
    vec3 hot = vec3(1.0, 0.91, 1.0);
    vec3 tint = mix(vec3(0.84, 0.26, 1.0), accent, 0.16);
    bolt += hot * ((core + branchCore) * 2.5 + tip * 1.5) * energy * (1.0 - 0.45 * front);
    bolt += tint * ((glow + branchGlow) * 1.0 + bloom * 0.42) * energy;
    flash += energy * (exp(-dist * 3.2) * 1.25 + 0.16);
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
    // Keep the storm unmistakably purple-magenta while letting the client theme nudge the hue lightly.
    vec3 themeTint = mix(vec3(1.0), accent / max(max(accent.r, accent.g), max(accent.b, 1e-3)), 0.10);

    // Full haze from here down, where only a flash still shows: no clouds to compute.
    if (h <= -0.07) {
        vec3 bolt = vec3(0.0);
        float flash = 0.0;
        for (int i = 0; i < CHANNELS; i++)
            strike(i, azimuth, elevation, pixel, max(VisualsMotion.w, 0.05), 0.0, accent, bolt, flash);
        vec3 ground = vec3(0.115, 0.036, 0.205) + mix(vec3(0.86, 0.36, 1.0), accent, 0.14) * flash * 0.02;
        OutColor = vec4(1.0 - exp(-max(ground * themeTint, vec3(0.0)) * 1.2), VisualsColorAlpha.a);
        return;
    }

    // Deep indigo storm zenith warming into an eerie magenta-violet horizon rim.
    float low = exp(-max(h, 0.0) * 3.8);
    vec3 zenith = vec3(0.028, 0.007, 0.068);
    vec3 horizonRim = vec3(0.34, 0.095, 0.52);
    vec3 sky = mix(zenith, horizonRim, low);

    // Flattened dome projection: radial distance r=0 is straight overhead (the spinning storm eye).
    vec2 uv = d.xz / (max(h, 0.0) * 0.85 + 0.22);
    float r = length(uv);
    float logR = log(r + 0.28);
    vec2 unit = r < 1e-4 ? vec2(1.0, 0.0) : uv / r;

    // Seamless Cartesian vortex rotation (no atan2 branch cut or zenith pinwheel artifact).
    vec2 sw1 = rot2(-t * 0.26 - 2.15 * logR) * uv;
    vec2 sw2 = rot2(-t * 0.14 - 1.30 * log(r + 0.45)) * uv;

    // Domain warp inside the swirling cloud layer so spiral bands churn into chunky storm clouds.
    vec3 wq = vec3(sw1 * 0.48, t * 0.032);
    vec2 warp = vec2(fbm(wq, 4), fbm(wq + vec3(5.2, 1.3, 7.7), 4)) - 0.5;

    // Sculpted 3-arm + 2-arm cyclone bands spiraling smoothly out from the zenith eye.
    vec2 armDir = rot2(-t * 0.34 - 2.55 * log(r + 0.24) + warp.x * 1.25) * unit;
    float c3 = armDir.x * (4.0 * armDir.x * armDir.x - 3.0);
    float s2 = 2.0 * armDir.x * armDir.y;
    float spiralArms = (0.5 + 0.5 * (0.64 * c3 + 0.36 * s2)) * smoothstep(0.08, 0.45, r);
    // Secondary finer spiral wisps trailing between the main arms.
    vec2 wispDir = rot2(-t * 0.22 - 3.3 * log(r + 0.32)) * unit;
    float wisp = fbm(vec3(wispDir * 2.2, logR * 1.25 - t * 0.075), 4);

    // Primary thick swirling storm clouds with chunky stylized cumulus billows.
    vec3 cp = vec3(sw1 * 0.80 + warp * 1.65, t * 0.042);
    float base = fbm(cp, 6);
    float billow = fbm(cp * 2.25 + vec3(3.1, -1.7, t * 0.06), 4);
    float ridge = 1.0 - abs(2.0 * noise3(cp * 2.6 + vec3(1.9, 0.0, t * 0.055)) - 1.0);
    float shape = base * 0.48 + billow * 0.18 + spiralArms * 0.26 + wisp * 0.18 + 0.14 * (ridge - 0.5);
    float aboveHorizon = smoothstep(-0.03, 0.02, h);
    float density = smoothstep(0.35, 0.72, shape) * aboveHorizon;
    float relief = clamp(0.5 + (base - fbm(cp + vec3(0.11, -0.04, -0.09), 3)) * 4.8 + (billow - 0.5) * 0.85, 0.0, 1.0);

    // Slower, heavier dark-indigo under-clouds for volumetric depth.
    float underRaw = fbm(vec3(sw2 * 1.25 + warp * 0.75, t * 0.025 + 4.1), 4);
    float under = smoothstep(0.40, 0.76, underRaw) * aboveHorizon;

    // Overhead storm eye: deep eerie indigo center ringed by a glowing electric-magenta eyewall.
    float eyeNoise = fbm(vec3(sw1 * 3.1 + warp * 0.6, t * 0.095), 4);
    float eyePulse = 0.88 + 0.12 * sin(t * 0.75 + eyeNoise * 3.5);
    float eyeCenter = exp(-r * r * 26.0) * smoothstep(0.3, 0.88, h);
    float eyeRing = exp(-pow((r - 0.30) / 0.15, 2.0)) * smoothstep(0.2, 0.82, h);
    float eyeHalo = exp(-r * r * 3.8) * smoothstep(0.15, 0.72, h);
    // Open the heart of the cyclone so the dark swirling rift and glowing rim frame the center.
    density *= (1.0 - 0.82 * eyeCenter);
    under *= (1.0 - 0.90 * eyeCenter);

    // Save the World purple storm palette: bruised indigo bellies, royal violet midtones, vivid magenta edges.
    vec3 deepShadow = vec3(0.032, 0.009, 0.082);
    vec3 stormPurple = vec3(0.19, 0.052, 0.36);
    vec3 electricMagenta = vec3(0.80, 0.24, 1.0);
    vec3 brightOrchid = vec3(1.0, 0.66, 1.0);

    float armGlow = smoothstep(0.30, 0.82, spiralArms * 0.60 + ridge * 0.35 + billow * 0.25) * (0.40 + 0.60 * relief);
    vec3 cloud = mix(deepShadow, stormPurple, 0.22 + 0.78 * relief);
    cloud = mix(cloud, electricMagenta, armGlow * (0.45 + 0.35 * low + 0.38 * eyeHalo));
    // Hot glowing rim along the inner eyewall and sharpest electric spiral ridges.
    cloud += brightOrchid * pow(ridge, 3.0) * (0.12 + 0.36 * eyeRing + 0.16 * spiralArms);

    vec3 color = mix(sky, cloud, density);
    // Dark brooding under-clouds give chunky stylized silhouette contrast against the bright purple bands.
    color = mix(color, deepShadow * 1.1, under * 0.54 * (1.0 - 0.55 * eyeRing));
    // Deep cosmic-violet vortex rift at the exact eye, framed by a blazing electric-magenta eyewall.
    color = mix(color, vec3(0.14, 0.035, 0.28) + vec3(0.55, 0.16, 0.92) * pow(eyeNoise, 1.6), eyeCenter * 0.82);
    color += vec3(0.60, 0.16, 0.96) * eyeHalo * (0.34 + 0.28 * eyeNoise) * eyePulse;
    color += electricMagenta * eyeRing * (0.42 + 0.45 * eyeNoise) * eyePulse;
    color += brightOrchid * eyeRing * pow(ridge, 2.4) * 0.36 * eyePulse;

    // Swirling storm-wall rain curtains low around the horizon.
    vec2 curtainDir = rot2(-t * 0.06) * normalize(horizontal);
    float curtain = fbm(vec3(curtainDir * 3.8, h * 1.3 - t * 0.065), 3);
    float wallBand = smoothstep(0.30, 0.0, h) * smoothstep(-0.18, 0.01, h);
    color = mix(color, vec3(0.28, 0.085, 0.45), wallBand * smoothstep(0.40, 0.70, curtain) * 0.42);
    // Distant cloud bands soften into the glowing purple horizon rim.
    color = mix(color, horizonRim * 0.82, smoothstep(0.15, -0.02, h) * 0.55);

    vec3 bolt = vec3(0.0);
    float flash = 0.0;
    float rate = max(VisualsMotion.w, 0.05);
    for (int i = 0; i < CHANNELS; i++)
        strike(i, azimuth, elevation, pixel, rate, under * 0.55, accent, bolt, flash);

    // Flashes illuminate the swirling spiral ridges in bright violet-magenta.
    vec3 flashTint = mix(vec3(0.86, 0.36, 1.0), accent, 0.14);
    color += flashTint * flash * mix(0.55, 1.0, relief) * (0.35 + 0.85 * density) * 0.55;
    color += flashTint * flash * (1.0 - density) * 0.14;
    color += bolt;

    // Below the horizon everything settles cleanly into dark storm-purple haze matching terrain fog.
    vec3 haze = vec3(0.115, 0.036, 0.205);
    color = mix(color, haze + flashTint * flash * 0.02, smoothstep(0.0, -0.07, h));

    color *= themeTint;
    color = 1.0 - exp(-max(color, vec3(0.0)) * 1.2);
    OutColor = vec4(color, VisualsColorAlpha.a);
}
