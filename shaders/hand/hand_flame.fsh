#version 330

// Sampler0: the shaded fire layer (composite only).
// Sampler1: the hand-only depth, cleared right before the hand pass.
// Sampler2: the newest heat field. Sampler3: the step before it (shade), or the tight glow (composite).
// Sampler4: the wide glow (composite only).
uniform sampler2D Sampler0;
uniform sampler2D Sampler1;
uniform sampler2D Sampler2;
uniform sampler2D Sampler3;
uniform sampler2D Sampler4;

layout(std140) uniform EchoParameters {
    vec4 ResolutionStrengthRadius;
    vec4 TrailLagPassTime;
    vec4 ShiftOuterStep;
    vec4 MaterialColor;
    vec4 FlameMotion;
    vec4 FlameShape;
    vec4 Tile;
    vec4 Ghosts[12];
};
#define Resolution ResolutionStrengthRadius.xy
#define Strength ResolutionStrengthRadius.z
#define PassId TrailLagPassTime.z
#define Time TrailLagPassTime.w
#define CameraShift ShiftOuterStep.xy
#define StepSeconds ShiftOuterStep.w
#define FlameColor MaterialColor
#define RiseSpeed FlameMotion.x
#define Wobble FlameMotion.y
#define FlameLength FlameMotion.z
#define Brightness FlameMotion.w
#define FlameWidth FlameShape.x
#define Fire FlameShape.y
#define Turbulence FlameShape.z
#define StepBlend FlameShape.w

in vec2 TexCoord;
out vec4 OutColor;

float hash(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

float noise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = hash(i);
    float b = hash(i + vec2(1.0, 0.0));
    float c = hash(i + vec2(0.0, 1.0));
    float d = hash(i + vec2(1.0, 1.0));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
    float value = 0.0;
    float amplitude = 0.5;
    for (int i = 0; i < 3; i++) {
        value += amplitude * noise(p);
        p = p * 2.03 + vec2(17.1, 9.2);
        amplitude *= 0.5;
    }
    return value;
}

// A swirling, divergence-free flow: the curl of a two-octave noise potential.
vec2 swirl(vec2 p) {
    const float e = 0.08;
    float up = noise(p + vec2(0.0, e)) + 0.5 * noise((p + vec2(0.0, e)) * 2.1 + 7.3);
    float down = noise(p - vec2(0.0, e)) + 0.5 * noise((p - vec2(0.0, e)) * 2.1 + 7.3);
    float right = noise(p + vec2(e, 0.0)) + 0.5 * noise((p + vec2(e, 0.0)) * 2.1 + 7.3);
    float left = noise(p - vec2(e, 0.0)) + 0.5 * noise((p - vec2(e, 0.0)) * 2.1 + 7.3);
    return vec2(up - down, left - right) / (2.0 * e);
}

// One where the hand pass drew something. Vanilla clears hand depth right before that pass.
float handAt(vec2 uv) {
    float depth = texture(Sampler1, uv).r;
    return 1.0 - step(1.0 - 1e-7, depth);
}

float softHandAt(vec2 uv) {
    vec2 texel = 0.5 / Resolution;
    return 0.25 * (handAt(uv + texel * vec2(-1.0, -1.0)) + handAt(uv + texel * vec2(1.0, -1.0))
        + handAt(uv + texel * vec2(-1.0, 1.0)) + handAt(uv + texel));
}

// Heat between the last two simulation steps, so fire moves smoothly above the step rate.
float heatAt(vec2 uv) {
    return mix(texture(Sampler3, uv).r, texture(Sampler2, uv).r, StepBlend);
}

// Fire colors by heat: deep red embers, orange body, yellow then near white at the hottest core.
vec3 naturalFire(float heat) {
    vec3 color = mix(vec3(0.45, 0.04, 0.0), vec3(1.0, 0.32, 0.03), smoothstep(0.0, 0.4, heat));
    color = mix(color, vec3(1.0, 0.72, 0.18), smoothstep(0.35, 0.7, heat));
    return mix(color, vec3(1.0, 0.96, 0.82), smoothstep(0.72, 1.0, heat));
}

// The same heat ramp built from a chosen color: dark at the edges, the color itself, a pale hot core.
vec3 coloredFire(vec3 color, float heat) {
    vec3 result = mix(color * 0.3, color, smoothstep(0.0, 0.45, heat));
    return mix(result, mix(color, vec3(1.0), 0.75), smoothstep(0.7, 1.0, heat));
}

// A white or grey Flame Color means plain fire; a saturated one recolors the whole ramp.
vec3 fireColor(float heat) {
    vec3 tint = FlameColor.rgb;
    float high = max(tint.r, max(tint.g, tint.b));
    float saturation = (high - min(tint.r, min(tint.g, tint.b))) / max(high, 0.001);
    return mix(naturalFire(heat), coloredFire(tint, heat), smoothstep(0.15, 0.5, saturation));
}

// Small bright sparks carried upward in two drifting layers.
float sparks(vec2 p, float t) {
    float total = 0.0;
    for (int layer = 0; layer < 2; layer++) {
        float scale = 26.0 + 17.0 * float(layer);
        vec2 q = p * scale;
        q.y -= t * (5.0 + 3.0 * float(layer));
        float seed = hash(floor(q) + 31.7 * float(layer));
        vec2 centre = vec2(0.5) + 0.3 * vec2(sin(t * 3.0 + seed * 40.0), cos(seed * 91.0));
        float twinkle = 0.5 + 0.5 * sin(t * 9.0 + seed * 60.0);
        total += step(0.88, seed) * smoothstep(0.09, 0.0, length(fract(q) - centre)) * twinkle;
    }
    return total;
}

void main() {
    float aspect = Resolution.x / Resolution.y;
    float speed = 1.0 + RiseSpeed * 1.5;
    float turbulence = max(Turbulence, 0.05);
    // Screen-height units, so fire keeps its shape at any resolution or aspect ratio.
    vec2 p = vec2(TexCoord.x * aspect, TexCoord.y);

    if (PassId < 0.5) {
        // --- Simulation step: heat is carried up a swirling flow, cools, and is fed by the hand ---
        vec2 flow = swirl(p * 6.0 * turbulence - vec2(Time * 0.13, Time * 1.1 * speed));
        vec2 velocity = vec2(flow.x * 0.085 * (0.3 + Wobble) * (0.6 + 0.4 * FlameWidth), 0.55 * speed + flow.y * 0.06);
        // A camera turn shifts where old heat is read from, so fire trails behind a moving view.
        vec2 from = TexCoord - vec2(velocity.x / aspect, velocity.y) * StepSeconds + CameraShift;
        float heat = 0.0;
        if (from.x > 0.0 && from.x < 1.0 && from.y < 1.0) {
            heat = texture(Sampler2, vec2(from.x, max(from.y, 0.0))).r;
        }
        // Uneven cooling is what breaks the rising sheet into separate tongues.
        float tongues = noise(p * vec2(15.0, 9.0) * turbulence - vec2(0.0, Time * 2.4 * speed));
        heat -= StepSeconds * (2.1 / max(FlameLength, 0.1)) * (0.4 + 1.2 * tongues);
        // The outline burns hottest and the inside only smolders, so flames rise from the edges and a swing
        // leaves thin streaks and embers behind instead of a filled copy of the hand.
        vec2 above = vec2(0.012 / aspect, 0.02);
        float covered = (handAt(TexCoord + vec2(0.0, above.y)) + handAt(TexCoord + above)
            + handAt(TexCoord + vec2(-above.x, above.y))) / 3.0;
        float ember = 0.8 + 0.2 * noise(p * 30.0 + vec2(Time * 6.0));
        float source = softHandAt(TexCoord) * mix(1.0, 0.3, covered) * ember;
        // A spot takes a few steps to catch fire: a hand sweeping past only warms it, a hand that stays burns.
        heat = max(heat, min(source, texture(Sampler2, TexCoord).r + 0.2));
        OutColor = vec4(clamp(heat, 0.0, 1.0), 0.0, 0.0, 1.0);
        return;
    }

    if (PassId < 1.5) {
        // --- Shade: heat to lit fire. The heat slope is treated as a surface, so tongues look rounded ---
        vec2 texel = 1.5 / vec2(textureSize(Sampler2, 0));
        float heat = heatAt(TexCoord);
        float slopeX = heatAt(TexCoord - vec2(texel.x, 0.0)) - heatAt(TexCoord + vec2(texel.x, 0.0));
        float slopeY = heatAt(TexCoord - vec2(0.0, texel.y)) - heatAt(TexCoord + vec2(0.0, texel.y));
        // Fine noise eats ragged gaps into the cooler parts.
        float detail = fbm(p * vec2(24.0, 14.0) * turbulence - vec2(0.0, Time * 3.2 * speed));
        heat = clamp((heat * 1.1 - (1.0 - heat) * detail * 0.55) * Fire, 0.0, 1.0);
        vec3 normal = normalize(vec3(slopeX, slopeY, 0.22));
        float lit = 0.78 + 0.22 * dot(normal, normalize(vec3(-0.35, 0.55, 0.75)));
        vec3 rgb = fireColor(heat) * lit + vec3(1.0, 0.9, 0.7) * pow(heat, 4.0) * 0.2;
        float alpha = smoothstep(0.02, 0.32, heat);
        OutColor = vec4(rgb * Brightness * alpha, alpha);
        return;
    }

    // --- Composite: fire in front of the hand, its glow behind it, firelight on it, and sparks ---
    vec4 fire = texture(Sampler0, TexCoord);
    vec4 tight = texture(Sampler3, TexCoord);
    vec4 wide = texture(Sampler4, TexCoord);
    float hand = handAt(TexCoord);
    // Over the hand only a thin veil of fire shows, so the hand stays readable inside its fire.
    vec4 front = fire * mix(1.0, 0.2, hand);
    vec3 bloom = (tight.rgb * 0.45 + wide.rgb * 0.8 * (0.6 + 0.4 * FlameWidth)) * (1.0 - hand);
    vec3 firelight = wide.rgb * 0.3 * hand;
    float near = smoothstep(0.03, 0.3, wide.a) * (1.0 - hand);
    vec3 spark = fireColor(0.85) * Brightness * sparks(p, Time * speed) * near;
    float gain = clamp(Strength, 0.0, 2.0) * FlameColor.a;
    vec3 rgb = (front.rgb + bloom + firelight + spark) * gain;
    rgb += (hash(gl_FragCoord.xy) - 0.5) / 255.0 * step(0.002, wide.a);
    // Premultiplied: fire covers less than it lights, so it keeps its color by day and glows at night.
    OutColor = vec4(max(rgb, 0.0), clamp((front.a * 0.8 + tight.a * 0.25 * (1.0 - hand)) * gain, 0.0, 0.92));
}
