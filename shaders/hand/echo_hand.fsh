#version 330

// Sampler0: the finished scene with the hands drawn (afterimage capture only).
// Sampler1: the hand-only depth, cleared right before the hand pass.
// Sampler2: the afterimage atlas (light pass) or the lit layer (composite).
// Sampler3, Sampler4: the tight and the wide glow of the lit layer (composite only).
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
    // Per afterimage, newest first: screen offset xy, age from 0 to 1, atlas tile (negative when unused).
    vec4 Ghosts[12];
};
#define Resolution ResolutionStrengthRadius.xy
#define Strength ResolutionStrengthRadius.z
#define Radius ResolutionStrengthRadius.w
#define PassId TrailLagPassTime.z
#define Time TrailLagPassTime.w
#define OuterOnly ShiftOuterStep.z
#define EchoColor MaterialColor

in vec2 TexCoord;
out vec4 OutColor;

float hash(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

// One where the hand pass drew something. Vanilla clears hand depth right before that pass.
float handAt(vec2 uv) {
    float depth = texture(Sampler1, uv).r;
    return 1.0 - step(1.0 - 1e-7, depth);
}

// Four taps half a screen pixel apart: a soft silhouette edge at the working size.
float softHandAt(vec2 uv) {
    vec2 texel = 0.5 / Resolution;
    return 0.25 * (handAt(uv + texel * vec2(-1.0, -1.0)) + handAt(uv + texel * vec2(1.0, -1.0))
        + handAt(uv + texel * vec2(-1.0, 1.0)) + handAt(uv + texel));
}

void main() {
    if (PassId < 0.5) {
        // --- Capture: the hands as drawn this frame, into one atlas tile ---
        vec2 local = TexCoord * Tile.zw - Tile.xy;
        if (local.x < 0.0 || local.y < 0.0 || local.x > 1.0 || local.y > 1.0) {
            discard;
        }
        float mask = softHandAt(local);
        OutColor = vec4(texture(Sampler0, local).rgb * mask, mask);
        return;
    }

    if (PassId < 1.5) {
        // --- Light: every live afterimage, newest on top, plus the present hand as a glow source ---
        vec3 tint = EchoColor.rgb;
        vec4 light = vec4(tint, 1.0) * softHandAt(TexCoord) * 0.5;
        vec2 inset = 0.75 * Tile.zw / vec2(textureSize(Sampler2, 0));
        for (int i = 0; i < 12; i++) {
            vec4 ghost = Ghosts[i];
            vec2 local = TexCoord + ghost.xy;
            if (ghost.w < 0.0 || local.x <= 0.0 || local.y <= 0.0 || local.x >= 1.0 || local.y >= 1.0) {
                continue;
            }
            float index = floor(ghost.w + 0.5);
            vec2 cell = vec2(mod(index, Tile.z), floor(index / Tile.z));
            vec4 picture = texture(Sampler2, (cell + clamp(local, inset, 1.0 - inset)) / Tile.zw);
            float age = ghost.z;
            // A new afterimage sits exactly on the hand, so it fades in instead of flashing.
            float fade = smoothstep(0.0, 0.07, age) * pow(1.0 - age, 1.5);
            // The hand's own shading carries into the afterimage, so it reads as the hand and not a flat cutout.
            float shade = dot(picture.rgb, vec3(0.299, 0.587, 0.114));
            vec3 body = mix(tint * (0.38 * picture.a + 0.95 * shade), picture.rgb, 0.15) * mix(1.0, 0.72, age);
            light.rgb += (1.0 - light.a) * body * fade;
            light.a += (1.0 - light.a) * picture.a * fade * 0.9;
        }
        OutColor = light;
        return;
    }

    // --- Composite: sharp afterimages plus their glow, onto the scene ---
    vec4 sharp = texture(Sampler2, TexCoord);
    vec4 tight = texture(Sampler3, TexCoord);
    vec4 wide = texture(Sampler4, TexCoord);
    float hand = handAt(TexCoord);
    // Radius moves the glow from a close rim to a wide halo.
    float spread = clamp((Radius - 2.0) / 26.0, 0.0, 1.0);
    vec4 glow = tight * (0.9 - 0.4 * spread) + wide * (0.45 + 1.5 * spread);
    float outer = OuterOnly > 0.5 ? 1.0 - hand : 1.0;
    float halo = OuterOnly > 0.5 ? 1.0 - hand : 1.0 - hand * 0.6;
    vec4 light = sharp * outer + glow * halo;
    float shimmer = 0.94 + 0.06 * sin(Time * 2.5 + TexCoord.y * 10.0 + TexCoord.x * 4.0);
    float gain = Strength * EchoColor.a * 1.6 * shimmer;
    vec3 rgb = light.rgb * gain;
    // Fine grain hides the 8-bit steps a wide, faint glow would otherwise show.
    rgb += (hash(gl_FragCoord.xy) - 0.5) / 255.0 * step(0.002, light.a);
    // Premultiplied: covers less than it lights, so it glows at night and keeps its color by day.
    OutColor = vec4(max(rgb, 0.0), clamp(light.a * gain * 0.45, 0.0, 0.8));
}
