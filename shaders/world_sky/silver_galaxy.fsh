#version 330
// Silver Galaxy world sky: velvety monochrome charcoal-to-silver atmospheric dome, cohesive
// volumetric silver-white Milky Way cloud band with smoky Great Rift dust pockets, and a
// razor-crisp multi-magnitude deep-space pinpoint starfield across the entire 360-degree vault.
layout(std140) uniform SkyPalette {
    vec4 GalaxyMotion; // x = integrated time, y = rotation (rad), z = exposure, w = horizon blend
    vec4 Zenith;
    vec4 Horizon;
};
uniform sampler2D NebulaClouds;
in vec3 skyDirection;
out vec4 fragColor;

const mat3 ROT1 = mat3( 0.36,  0.48, -0.80, -0.80,  0.60,  0.00,  0.48,  0.64,  0.60);
const mat3 ROT2 = mat3(-0.60,  0.80,  0.00, -0.48, -0.36,  0.80,  0.64,  0.48,  0.60);
const mat3 OCTAVE = mat3(0.00, 0.80, 0.60, -0.80, 0.36, -0.48, -0.60, -0.48, 0.64);

float hash13(vec3 p) {
    p = fract(p * 0.1031);
    p += dot(p, p.zyx + 31.32);
    return fract((p.x + p.y) * p.z);
}

vec3 hash33(vec3 p) {
    p = fract(p * vec3(0.1031, 0.1030, 0.0973));
    p += dot(p, p.yxz + 33.33);
    return fract((p.xxy + p.yxx) * p.zyx);
}

float noise3(vec3 x) {
    vec3 i = floor(x);
    vec3 f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    return mix(
        mix(mix(hash13(i), hash13(i + vec3(1.0, 0.0, 0.0)), f.x),
            mix(hash13(i + vec3(0.0, 1.0, 0.0)), hash13(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
        mix(mix(hash13(i + vec3(0.0, 0.0, 1.0)), hash13(i + vec3(1.0, 0.0, 1.0)), f.x),
            mix(hash13(i + vec3(0.0, 1.0, 1.0)), hash13(i + vec3(1.0, 1.0, 1.0)), f.x), f.y),
        f.z);
}

float fbm3(vec3 p) {
    float sum = 0.0;
    float amp = 0.52;
    for (int i = 0; i < 4; i++) {
        sum += amp * noise3(p);
        p = OCTAVE * p * 2.04 + vec3(3.1, 7.4, 5.2);
        amp *= 0.49;
    }
    return sum;
}

// Seam-free triplanar sampling of NebulaClouds converted to smooth silver luminance.
float sampleCloudLum(vec3 d, vec3 offset, float scale) {
    vec3 w = pow(abs(d), vec3(4.0));
    w /= max(w.x + w.y + w.z, 0.0001);
    vec3 p = d * scale + offset;
    vec3 cx = textureLod(NebulaClouds, fract(p.yz), 0.0).rgb;
    vec3 cy = textureLod(NebulaClouds, fract(p.zx), 0.0).rgb;
    vec3 cz = textureLod(NebulaClouds, fract(p.xy), 0.0).rgb;
    vec3 c = cx * w.x + cy * w.y + cz * w.z;
    return max(c.r, c.b) * 0.66 + dot(c, vec3(0.299, 0.587, 0.114)) * 0.34;
}

// Razor-crisp isotropic 3D sphere-shell pinpoint star layer with power-law astronomical magnitudes.
vec3 crispStarLayer(
    vec3 dir,
    float cells,
    float threshold,
    float minSize,
    float maxSize,
    float sheenStrength,
    float magPow,
    float gain,
    float t,
    float pixel,
    float seed
) {
    vec3 p = dir * cells + vec3(seed * 13.7, seed * 7.3, seed * 19.1);
    vec3 id = floor(p);
    vec3 f = fract(p);
    vec3 rn = hash33(id + seed * 3.17);
    if (rn.x > threshold) return vec3(0.0);

    vec3 rn2 = hash33(id + vec3(17.3, 41.9, 9.7) + seed);
    vec3 pos = 0.18 + 0.64 * rn2;
    float dCell = length(f - pos);
    float mask = 1.0 - smoothstep(0.10, 0.18, dCell);
    if (mask <= 0.0) return vec3(0.0);

    float ang = dCell / cells;
    float size = mix(minSize, maxSize, rn.y * rn.y);
    float rad = max(size, pixel * 0.68);
    float energy = min(1.0, (size / rad) * 1.25);

    // Tight pinpoint core + subtle micro-sheen only for the brightest guide stars (zero bokeh orbs).
    float core = exp(-(ang * ang) / (rad * rad * 0.68)) * energy;
    float sheen = exp(-(ang * ang) / (rad * rad * 3.0)) * sheenStrength * rn.y * energy;

    float twinkle = 0.88 + 0.12 * sin(t * (0.9 + 1.5 * rn.z) + rn.y * 71.0 + seed * 13.0);
    float mag = mix(0.28, 1.42, pow(rn.z, magPow));
    float intensity = (core + sheen) * mag * twinkle * mask * gain;

    // Subtle crisp silver-white temperature variation (cool starlight to pure white).
    vec3 tint = mix(vec3(0.91, 0.94, 1.00), vec3(1.00, 0.985, 0.96), rn2.x);
    return tint * intensity;
}

void main() {
    vec3 d = normalize(skyDirection);
    float pixel = clamp(length(fwidth(d)) * 0.72, 0.00045, 0.012);

    float t = GalaxyMotion.x;
    float rot = GalaxyMotion.y;
    float cr = cos(rot), sr = sin(rot);
    vec2 rotXZ = mat2(cr, -sr, sr, cr) * d.xz;
    vec3 q = vec3(rotXZ.x, d.y, rotXZ.y);
    float h = clamp(q.y, -1.0, 1.0);

    // 1. Velvety monochrome charcoal vault transitioning atmospherically into soft silver-grey horizon mist.
    vec3 zenithCol = Zenith.rgb;   // Deep velvety charcoal (#070709)
    vec3 horizonCol = Horizon.rgb; // Soft medium-silver horizon mist (#686A6F)
    vec3 midCharcoal = vec3(0.055, 0.057, 0.062);
    vec3 lowerMist = vec3(0.245, 0.250, 0.262);

    vec3 sky;
    if (h >= 0.0) {
        sky = mix(horizonCol, lowerMist, smoothstep(0.0, 0.18, h));
        sky = mix(sky, midCharcoal, smoothstep(0.10, 0.48, h));
        sky = mix(sky, zenithCol, smoothstep(0.36, 0.88, h));
    } else {
        vec3 belowMist = mix(horizonCol, vec3(0.30, 0.31, 0.325), smoothstep(0.0, -0.35, h));
        sky = mix(belowMist, vec3(0.15, 0.155, 0.165), smoothstep(-0.25, -0.88, h));
    }

    // 2. Cohesive Volumetric Diagonal Silver-White Milky Way River & Smoky Great Rift Dust Pockets.
    // Facing South (yaw = 0, el = 28 deg), sweeps diagonally from upper-left (10 o'clock) to lower-right (4 o'clock),
    // rising from the left horizon at yaw = -52 deg (00:04) and descending into the right horizon at yaw = +52 deg (00:06).
    vec3 galNormal = normalize(vec3(-0.530, 0.749, -0.398));
    vec3 galRight = normalize(cross(vec3(0.0, 1.0, 0.0), galNormal));
    vec3 galForward = cross(galNormal, galRight);

    float lat = dot(q, galNormal);
    vec2 gp = vec2(dot(q, galRight), dot(q, galForward));
    float lon = atan(gp.y, gp.x);

    float drift = t * 0.0050;
    vec3 warp = sin(q.yzx * 3.2 + vec3(drift * 2.0, -drift * 1.5, drift * 1.7)) * 0.030;

    // Multi-scale clouds: creamy volumetric macro billows + photographic NebulaClouds detail.
    float cSoft  = fbm3(q * 2.8 + vec3(drift * 0.6, -drift * 0.4, 1.3));
    float cMacro = sampleCloudLum(q + warp, vec3(0.41, 0.23, 0.67) + vec3(drift, -drift * 0.4, drift * 0.6), 0.62);
    float cMid   = sampleCloudLum(q.yzx - warp * 0.6, vec3(0.17, 0.73, 0.34) + vec3(-drift * 0.5, drift * 0.6, -drift * 0.3), 1.18);
    float cFine  = sampleCloudLum(q.zxy + warp * 0.35, vec3(0.63, 0.39, 0.12) + vec3(drift * 0.4, drift * 0.3, -drift * 0.5), 2.20);
    float turb   = fbm3(q * 6.5 + vec3(drift * 1.1, -drift * 0.7, drift * 0.8));

    // Billowing horizon cloud-bank widening where the Milky Way meets both horizons (00:04 left, 00:06 right).
    float horizonSpread = 1.0 + 0.62 * (1.0 - smoothstep(0.0, 0.42, abs(h)));
    float bandWave = 0.028 * sin(lon * 2.0 + 0.5) + 0.016 * cos(lon * 3.0 - 1.1);
    float latNorm = (lat + bandWave) / horizonSpread;

    // Organic cloud-warped silhouettes at macro and fine scales (zero straight geometric stripes!).
    float cloudShape = clamp(cSoft * 0.36 + cMacro * 0.38 + cMid * 0.26, 0.0, 1.0);
    float latWarped = latNorm + (cloudShape - 0.43) * 0.19;
    float latCoreWarped = latNorm + (cMid - 0.42) * 0.105 + (cFine - 0.40) * 0.050 + (turb - 0.50) * 0.055;

    // Full-dome 360-degree silver galaxy nebulosity: rich billowing clouds and bright crests across the entire sky.
    float bandBoost   = 0.35 + 0.65 * exp(-latWarped * latWarped * 2.2);
    float outerMist   = (0.48 + 0.52 * smoothstep(0.12, 0.72, cSoft * 0.48 + cMacro * 0.52)) * (0.72 + 0.28 * bandBoost);
    float baseRiver   = smoothstep(0.16, 0.70, cloudShape) * (0.65 + 0.35 * bandBoost);
    float cloudBillow = smoothstep(0.24, 0.76, cMacro * 0.36 + cMid * 0.42 + cFine * 0.22) * (0.62 + 0.38 * bandBoost);
    float brightKnots = smoothstep(0.36, 0.80, cMid * 0.46 + cFine * 0.34 + turb * 0.24) * (0.55 + 0.45 * bandBoost);

    float bulge = 0.94 + 0.12 * cos(lon * 2.0 - 0.6);

    // Smoky charcoal dust lanes woven organically through the entire galaxy dome.
    float riftField   = (1.0 - cMid) * 0.42 + (1.0 - cFine) * 0.28 + turb * 0.34;
    float pocketBreakup = smoothstep(0.30, 0.72, noise3(q * 3.1 + vec3(1.7, 4.2, 2.9)));
    float darkRift    = clamp(pocketBreakup * smoothstep(0.46, 0.78, riftField) * 0.68, 0.0, 0.68);
    float lobeDust    = smoothstep(0.50, 0.84, (1.0 - cSoft) * 0.38 + (1.0 - cMid) * 0.34 + (1.0 - turb) * 0.28) * 0.36;

    vec3 galaxy = vec3(0.0);
    galaxy += vec3(0.30, 0.31, 0.335) * outerMist * 0.58;
    galaxy += vec3(0.58, 0.60, 0.63)  * baseRiver * 0.62;
    galaxy += vec3(0.84, 0.86, 0.90)  * cloudBillow * 0.68;
    galaxy += vec3(0.98, 0.99, 1.00)  * brightKnots * 0.52;
    galaxy *= bulge;

    // Carve smoky charcoal dust pockets inside the luminous silver-white sky.
    float bandPresence = clamp(outerMist * 0.5 + baseRiver + cloudBillow, 0.0, 1.0);
    galaxy = mix(galaxy, vec3(0.11, 0.115, 0.13) * bandPresence, lobeDust);
    galaxy = mix(galaxy, vec3(0.06, 0.063, 0.072), darkRift * smoothstep(0.04, 0.20, h));

    // Dissolve lower cloud bases organically into the grey horizon mist with zero bright horizontal lip.
    float galVisibility = smoothstep(0.0, 0.18, h);
    vec3 color = sky + galaxy * galVisibility * (1.0 - 0.24 * sky);

    // 3. Razor-Crisp Astronomical Pinpoint Starfield across the full galaxy dome.
    float aboveHorizon = smoothstep(0.02, 0.20, h);
    float galStarBoost = 1.0 + 0.45 * cloudBillow;
    float dustOcclusion = 1.0 - 0.60 * darkRift;

    vec3 stars = vec3(0.0);
    // Layer 1: sparse bright crisp guide stars
    stars += crispStarLayer(q,          46.0, 0.110, 0.00090, 0.00155, 0.18, 1.5, 1.45, t,        pixel, 1.1);
    // Layer 2: medium crisp stars across the vault
    stars += crispStarLayer(ROT1 * q,   84.0, 0.200, 0.00062, 0.00112, 0.08, 1.9, 1.22, t * 0.94, pixel, 2.7);
    // Layer 3: fine deep-space pinpoints
    stars += crispStarLayer(ROT2 * q,  138.0, 0.280, 0.00045, 0.00078, 0.00, 2.2, 0.98, t * 0.88, pixel, 4.9);
    // Layer 4: delicate faint deep-space star dust
    stars += crispStarLayer(OCTAVE * q, 212.0, 0.340, 0.00034, 0.00058, 0.00, 2.5, 0.68, t * 0.82, pixel, 7.3);

    color += stars * galStarBoost * dustOcclusion * aboveHorizon;

    // 4. Seamless silver-grey atmospheric horizon blend into Minecraft terrain fog.
    if (GalaxyMotion.w > 0.5) {
        if (d.y < 0.0) {
            color = mix(Horizon.rgb, mix(Horizon.rgb, sky, 0.35), smoothstep(0.0, 0.38, -d.y));
        } else {
            color = mix(Horizon.rgb, color, smoothstep(0.0, 0.16, d.y));
        }
    }

    color *= GalaxyMotion.z;
    color = color / (vec3(1.0) + max(color - vec3(0.80), vec3(0.0)) * 0.55);
    fragColor = vec4(clamp(color, 0.0, 1.0), 1.0);
}
