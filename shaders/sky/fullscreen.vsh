#version 330
in vec3 Position;
out vec3 skyDirection;
layout(std140) uniform SkyPalette {
    vec4 VisualsTimeResolution;
    vec4 VisualsColorAlpha;
    vec4 VisualsMotion;
    vec4 VisualsCamera;
    vec4 VisualsRay0; vec4 VisualsRay1; vec4 VisualsRay2;
    vec4 VisualsUnused3; vec4 VisualsUnused4; vec4 VisualsUnused5;
};
mat3 visualsRotateX(float angle) {
    float c = cos(angle), s = sin(angle);
    return mat3(1.0, 0.0, 0.0, 0.0, c, s, 0.0, -s, c);
}
mat3 visualsRotateY(float angle) {
    float c = cos(angle), s = sin(angle);
    return mat3(c, 0.0, s, 0.0, 1.0, 0.0, -s, 0.0, c);
}
void main() {
    // A single oversized triangle covers every pixel once. Native world projection cannot clip it.
    gl_Position = vec4(Position.xy, 0.0, 1.0);
    if (VisualsRay0.w > 0.5) {
        // Inverse of the world projection as drawn (view bobbing, hurt tilt, nausea, FOV effects and zoom),
        // restricted to directions. Affine in screen position, so per-vertex interpolation is exact.
        skyDirection = mat3(VisualsRay0.xyz, VisualsRay1.xyz, VisualsRay2.xyz) * vec3(Position.xy, 1.0);
        return;
    }
    // Fallback before the first world projection is captured: camera yaw, pitch and FOV only.
    float tanV = tan(radians(VisualsCamera.z) * 0.5);
    float aspect = VisualsTimeResolution.y / max(1.0, VisualsTimeResolution.z);
    vec3 ray = vec3(-Position.x * tanV * aspect, Position.y * tanV, 1.0);
    // Native camera screen-right points toward -X at yaw zero, while forward points toward +Z.
    // Core and post effects use the same unnormalized world ray; fragment stages normalize it.
    skyDirection = visualsRotateY(VisualsCamera.x) * visualsRotateX(VisualsCamera.y) * ray;
}
