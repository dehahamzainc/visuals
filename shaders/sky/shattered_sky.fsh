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

// Something struck the glass dome here, 34 degrees above the horizon toward +Z.
const vec3 IMPACT = vec3(0.0, 0.5592, 0.8290);
const vec3 IMPACT_UP = vec3(0.0, 0.8290, -0.5592);
const vec3 KEY = vec3(-0.6172, 0.7715, 0.1543);
const float TAU = 6.28318531;
// Glass cells per turn around the impact, and rows per e-fold of distance. Alternate rows are offset by half a cell:
// that breaks up the web and keeps the true nearest cell and edge inside the nine that are searched.
const float SPOKES = 12.0;
const float ROWS = 1.9;

// What shines behind the dome: slow luminous currents with dark depths, white-hot straight behind the impact.
vec3 beyond(vec3 d, vec3 hue, float away, float t) {
    float flow = fbm(d * 4.6 + vec3(t * 0.020, 0.0, t * 0.033), 4);
    float current = smoothstep(0.34, 0.74, flow);
    float heart = exp(-away * 3.2);
    vec3 light = (hue * hue * 0.30 + hue * 0.32) * (0.25 + 1.55 * flow) + mix(hue, hue.brg, 0.34) * 1.7 * current * current;
    return light + mix(hue, vec3(1.0), 0.7) * (0.9 * pow(current, 4.0) + 2.6 * heart * heart + 0.5 * heart);
}

void main() {
    vec3 d = normalize(skyDirection);
    float t = VisualsTimeResolution.x;
    float h = d.y;

    // A colored accent colors the light behind the glass; grey and white accents get a cold azure.
    vec3 accent = max(VisualsColorAlpha.rgb, vec3(0.05));
    float top = max(accent.r, max(accent.g, accent.b));
    float colored = smoothstep(0.12, 0.55, (top - min(accent.r, min(accent.g, accent.b))) / top);
    vec3 hue = mix(vec3(0.24, 0.62, 1.0), accent / top, colored);
    vec3 haze = vec3(0.030, 0.040, 0.062) + hue * 0.085;

    // Complete haze below here.
    if (h <= -0.07) {
        OutColor = vec4(1.0 - exp(-haze * 1.2) + dither(), VisualsColorAlpha.a);
        return;
    }

    float pixel = 2.0 * tan(radians(VisualsCamera.z) * 0.5) / max(VisualsTimeResolution.z, 1.0);

    // Log-polar grid around the impact: shards grow with distance, as in struck glass. tan(half angle) keeps it conformal.
    vec3 offset = d - IMPACT;
    float chord = min(length(offset) * 0.5, 0.9999);
    float away = 2.0 * asin(chord);
    float radial = log(max(chord / sqrt(1.0 - chord * chord), 1e-4));
    float turn = atan(d.x, dot(offset, IMPACT_UP)) / TAU;
    vec2 grid = vec2(turn * SPOKES, radial * ROWS);
    float row = floor(grid.y);

    // Nine candidate shard centers as directions. Great-circle bisectors make every crack a straight line on screen.
    vec3 sites[9];
    vec3 site = IMPACT;
    uint cellSeed = 0u;
    float best = 1e9;
    for (int i = 0; i < 9; i++) {
        float y = row + float(i / 3 - 1);
        float stagger = 0.5 * mod(y, 2.0);
        vec2 cell = vec2(floor(grid.x - stagger) + float(i % 3 - 1), y);
        uint seed = scramble(uint(int(mod(cell.x, SPOKES))) * 0x9E3779B9u ^ uint(int(cell.y) + 64) * 0x85EBCA6Bu);
        vec2 jitter = 0.5 + 0.75 * (vec2(float(seed & 1023u), float(seed >> 10u & 1023u)) / 1023.0 - 0.5);
        float a = (cell.x + stagger + jitter.x) / SPOKES * TAU;
        float s = exp((cell.y + jitter.y) / ROWS);
        float inverse = 1.0 / (1.0 + s * s);
        float sine = 2.0 * s * inverse;
        sites[i] = IMPACT * (1.0 - s * s) * inverse + sine * (sin(a) * vec3(1.0, 0.0, 0.0) + cos(a) * IMPACT_UP);
        vec3 gap = d - sites[i];
        float distance = dot(gap, gap);
        if (distance < best) { best = distance; site = sites[i]; cellSeed = seed; }
    }

    float size = max(sin(min(away, 1.5)), 0.02);
    float loose = mix(1.0, 0.30, smoothstep(0.1, 1.3, away));

    // Cracks run right through most cells, which leaves long splinters and sharp points instead of tiles. Each piece
    // then gets its own random numbers.
    uint seed = cellSeed;
    vec3 across[2];
    float split[2];
    for (int k = 0; k < 2; k++) {
        uint g = scramble(cellSeed + uint(k) * 0x51ED270Bu);
        float angle = float(g & 1023u) / 1023.0 * TAU;
        vec3 side = normalize(cross(site, vec3(0.31, 0.90, 0.30)));
        across[k] = cos(angle) * side + sin(angle) * cross(site, side);
        split[k] = dot(across[k], d - site) + (float(g >> 10u & 1023u) / 1023.0 - 0.5) * 0.12 * size;
        if ((g >> 20u & 7u) == 0u) split[k] = 1e3;
        // The second crack stops at the first one.
        if (k == 1 && split[0] < 0.0) split[k] = 1e3;
        if (split[k] < 0.0) seed = scramble(seed + 0x2545F491u * uint(k + 1));
    }
    vec4 random = vec4(float(seed >> 4u & 255u), float(seed >> 12u & 255u), float(seed >> 20u & 255u), float(seed & 255u)) / 255.0;

    // Each shard is loose: it slides and tips a little on its own slow rhythm, more so near the impact.
    vec3 sway = vec3(sin(t * (0.21 + 0.17 * random.x) + random.y * TAU), sin(t * (0.17 + 0.19 * random.z) + random.x * TAU),
                     sin(t * (0.19 + 0.15 * random.y) + random.w * TAU));
    vec3 slide = sway * 0.0065 * size * loose;
    vec3 tip = (random.xyz - 0.5) * 0.34 + sway * 0.060 * loose;

    // Distance to the nearest edge of the moved shard, and which way that edge faces.
    float edge = 1e9;
    vec3 outward = vec3(0.0);
    for (int i = 0; i < 9; i++) {
        vec3 way = sites[i] - site;
        float apart = dot(way, way);
        if (apart < 1e-10) continue;
        way *= inversesqrt(apart);
        float side = dot(way, (site + sites[i]) * 0.5 - d + slide);
        if (side < edge) { edge = side; outward = way; }
    }
    for (int k = 0; k < 2; k++) {
        if (split[k] > 1e2) continue;
        vec3 way = split[k] < 0.0 ? across[k] : -across[k];
        float side = abs(split[k]) + dot(way, slide);
        if (side < edge) { edge = side; outward = way; }
    }
    // Mostly hairlines that swell and pinch along their length; some pieces have pulled further back.
    float ragged = noise3(d * (7.0 + 5.0 * loose) + 17.0);
    float gap = size * (0.0010 + 0.014 * pow(random.w, 4.0) + (0.0065 + 0.0045 * loose) * ragged * ragged * 1.6);
    float inset = edge - gap;

    // Right at the impact the glass is gone, and a few pieces around it have fallen out.
    float missing = smoothstep(0.060, 0.045, length(site - IMPACT));
    if (random.z > mix(0.80, 0.965, smoothstep(0.12, 0.8, length(site - IMPACT)))) missing = 1.0;
    float aa = pixel * 0.8;
    float glass = smoothstep(-aa, aa, inset) * (1.0 - missing);

    // Energy runs outward along the cracks in rings.
    float ringPhase = fract(t * 0.085 - away * 0.42);
    float pulse = smoothstep(0.80, 0.97, ringPhase) * smoothstep(1.0, 0.97, ringPhase);
    float vigor = (0.62 + 0.38 * exp(-away * 0.9)) * (1.0 + 1.6 * pulse);

    // Intact glass hides the light entirely, and that is most of the sky.
    vec3 color = glass < 1.0 ? beyond(d, hue, away, t) * vigor * 1.15 : vec3(0.0);

    if (glass > 0.0) {
        // The night sky seen through the shard. Its tilt bends the view, so the picture breaks at every crack.
        vec3 seen = normalize(d + tip * 0.62);
        float up = max(seen.y, 0.0);
        vec3 night = mix(vec3(0.0060, 0.0085, 0.024), vec3(0.030, 0.052, 0.110) + hue * 0.030, exp(-up * 2.6));
        float mist = fbm(seen * 2.7 + vec3(1.0, t * 0.005, 5.0), 4);
        float wisps = fbm(seen * 6.3 + vec3(4.0, 2.0, t * 0.007), 3);
        night += mix(vec3(0.075, 0.070, 0.210), hue * 0.22, 0.50) * smoothstep(0.36, 0.72, mist) * (0.30 + 2.3 * wisps);
        night += stars(seen, 64.0, 0.30, 0.0015, pixel, t) * 1.5 * smoothstep(0.02, 0.3, h);

        // Faceted sheen: the flat pane mirrors a soft key light, and glints when its tilt lines up.
        vec3 normal = normalize(-d + tip * 0.9);
        vec3 mirror = reflect(d, normal);
        float key = max(dot(normalize(mirror + vec3(0.0, 0.0, 1e-4)), -normalize(d + (KEY - 0.5) * 0.16)), 0.0);
        float sheen = pow(key, 60.0);
        float pane = 0.5 + 0.5 * dot(normalize(tip + vec3(1e-4)), KEY);
        night *= 0.55 + 0.80 * pane;
        night += mix(vec3(0.07, 0.10, 0.20), hue * 0.22, 0.6) * (0.05 + 0.34 * pane * pane * pane);
        night += mix(vec3(0.85, 0.93, 1.0), hue, 0.25) * sheen * 0.30;

        // The broken face of the pane: narrow, bright where it catches the light.
        float thick = size * 0.017;
        float bevel = smoothstep(thick, thick * 0.55, inset);
        float facet = dot(outward, normalize(KEY + tip)) * 0.5 + 0.5;
        vec3 cut = mix(hue * 0.30, vec3(0.80, 0.92, 1.0), facet * facet * 0.75) * (0.16 + 0.85 * facet * facet);
        // Thin-film color shifts along the cut faces.
        cut *= 0.80 + 0.35 * cos(TAU * (inset / thick * 0.7 + facet + vec3(0.0, 0.33, 0.67)));
        night = mix(night, night * 0.45 + cut * 0.62, bevel * 0.80);
        float lip = exp(-abs(inset - thick * 0.78) / max(thick * 0.08, pixel * 0.7));
        night += mix(vec3(0.70, 0.85, 1.0), hue, 0.4) * lip * (0.10 + 0.40 * facet);

        // Light from behind spills over the broken edges.
        float spill = exp(-max(inset, 0.0) / (size * 0.018 + 0.002)) * 0.60 + exp(-max(inset, 0.0) / (size * 0.085 + 0.006)) * 0.24;
        night += mix(hue, vec3(1.0), 0.18) * spill * vigor * 0.85;
        color = mix(color, night, glass);
    }

    // Bloom around the hole, and faint shafts fanning out of it through the dust below the dome.
    vec2 around = normalize(vec2(d.x, dot(offset, IMPACT_UP)) + vec2(1e-6, 0.0));
    float shafts = noise3(vec3(around * 4.0, t * 0.05)) * 0.6 + noise3(vec3(around * 11.0, t * 0.08 + 5.0)) * 0.4;
    shafts = smoothstep(0.35, 0.85, shafts);
    color += mix(hue, vec3(1.0), 0.35) * (exp(-away * 9.0) * 0.60 + exp(-away * 2.6) * (0.035 + 0.20 * shafts));

    color += hue * 0.10 * exp(-max(h, 0.0) * 7.0);
    color = mix(color, haze, smoothstep(0.085, -0.065, h));
    color = 1.0 - exp(-max(color, vec3(0.0)) * 1.2);
    OutColor = vec4(clamp(color + dither(), 0.0, 1.0), VisualsColorAlpha.a);
}
