#version 330
uniform sampler2D Depth;
// Depth before translucent terrain, read only by the translucent surfaces step.
uniform sampler2D OpaqueDepth;
// Camera: height above sea level, 1/fog height, zero-to-one depth flag, step (1 fogs only pixels
// whose depth changed since translucent terrain began; 0 fogs everything).
// Range: start, end, strength (underground fade), sine of the sky band height.
// Horizon: fog color away from the sun (sRGB); a is sun glow.
// Sunset: sunrise or sunset color (sRGB); a is how strongly it tints the side of the sky the sun is on.
// Sky: sky color (sRGB); a is how far the native fog leans toward it.
// Sun: sun direction; w is how visible the sun is. Shade: native fog darkening (night vision, void,
// effects) as a per-channel factor; w is the horizontal side of the sky the sunset tint sits on.
// Extent: haze opacity cap, then the native render distance fog start and end, where everything settles
// fully into the fog; w unused.
layout(std140) uniform DistanceFog {mat4 InverseViewProjection;vec4 Camera;vec4 Range;vec4 Horizon;vec4 Sunset;vec4 Sky;vec4 Sun;vec4 Shade;vec4 Extent;};
in vec2 texCoord;
out vec4 fragColor;

vec3 relative(vec2 uv, float depth) {
    float z = Camera.z > .5 ? depth : depth * 2.0 - 1.0;
    vec4 p = InverseViewProjection * vec4(uv * 2.0 - 1.0, z, 1.0);
    return p.xyz / max(abs(p.w), 1e-7) * sign(p.w);
}

vec3 toLinear(vec3 c) { return pow(max(c, vec3(0.0)), vec3(2.2)); }
vec3 toSrgb(vec3 c) { return pow(max(c, vec3(0.0)), vec3(1.0 / 2.2)); }

// Mean of the height density along the ray: full below sea level, exp(-h / height) above it.
// Mountain tops and high ground rise out of the fog while valleys and the sea stay hazy.
float meanDensity(float from, float to) {
    float k = Camera.y, low = min(from, to), high = max(from, to);
    if (high <= 0.0) return 1.0;
    float span = high - low;
    float below = span > 1e-3 ? clamp(-low / span, 0.0, 1.0) : 0.0;
    float a = max(low, 0.0), d = high - a;
    float above = d * k < 1e-3 ? exp(-k * a) : (exp(-k * a) - exp(-k * high)) / (k * d);
    return below + (1.0 - below) * above;
}

// Fog color along a view direction, built the way the native fog color is, but per pixel: the sunset
// tint sits on the sun's side of the sky instead of following the camera, so turning never recolors
// the whole fog. Mixing happens in linear light, like the native sRGB lerp.
vec3 fogColor(vec3 direction) {
    vec3 horizon = toLinear(Horizon.rgb);
    if (Sunset.a > 0.0) {
        float side = pow(max(dot(direction, vec3(Shade.w, 0.0, 0.0)), 0.0), 1.5);
        // Strongest along the horizon, fading as the view climbs.
        float weight = Sunset.a * side * (1.0 - smoothstep(0.0, .6, abs(direction.y)));
        horizon = mix(horizon, toLinear(Sunset.rgb), clamp(weight, 0.0, 1.0));
    }
    vec3 color = mix(horizon, toLinear(Sky.rgb), Sky.a) * Shade.rgb;
    // Light scattered forward through the haze around the sun: a broad warm glow and a tight core.
    float facing = max(dot(direction, Sun.xyz), 0.0);
    float glow = Horizon.a * Sun.w * (pow(facing, 8.0) * .5 + pow(facing, 64.0) * .5);
    vec3 warm = color * vec3(1.55, 1.3, 1.0) + vec3(.05, .035, .01) * Shade.rgb;
    color = mix(color, warm, clamp(glow, 0.0, 1.0));
    return toSrgb(color);
}

void main() {
    float depth = texture(Depth, texCoord).r;
    // The early step already fogged everything behind glass, water and ice from the opaque depth.
    if (Camera.w > .5 && depth == texture(OpaqueDepth, texCoord).r) discard;
    // Forward depth is cleared to one: nothing was drawn there, so it is sky.
    bool sky = depth >= 1.0;
    vec3 ray = relative(texCoord, sky ? .5 : depth);
    float travel = length(ray);
    vec3 direction = ray / max(travel, 1e-4);
    float fog;
    if (sky) {
        // Only a soft band over the horizon, fading out by the sky band height; the sky above stays clear.
        // It meets the far terrain at full fog, so no seam shows where the ground ends.
        float band = Range.w > 0.0 ? 1.0 - smoothstep(-.02, Range.w, direction.y) : 0.0;
        fog = band * band;
    } else {
        // Exponential haze with a soft knee at the start distance: no visible edge where it begins, about
        // 85% at the end distance, and a long gentle tail instead of a flat wall behind it.
        float span = max(Range.y - Range.x, 1.0);
        float x = max(travel - Range.x, 0.0);
        float knee = .25 * span;
        float optical = 1.9 / span * (x * x / (x + knee)) * meanDensity(Camera.x, Camera.x + ray.y);
        fog = Extent.x * (1.0 - exp(-optical));
        // Near the edge of the render distance everything settles into the fog, hiding chunk borders.
        fog = max(fog, smoothstep(Extent.y, Extent.z, length(ray.xz)));
    }
    fog *= Range.z;
    vec3 color = fogColor(direction);
    // Triangular dither on color and coverage breaks 8-bit banding in the wide, slow gradients.
    vec2 p = gl_FragCoord.xy;
    float n1 = fract(52.9829189 * fract(dot(p, vec2(.06711056, .00583715))));
    float n2 = fract(52.9829189 * fract(dot(p + vec2(17.0, 59.0), vec2(.06711056, .00583715))));
    float noise = (n1 + n2 - 1.0) / 255.0;
    fragColor = vec4(clamp(color + noise, 0.0, 1.0), clamp(fog + noise, 0.0, 1.0));
}
