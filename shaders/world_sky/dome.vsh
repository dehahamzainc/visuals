#version 330
#moj_import <minecraft:dynamictransforms.glsl>
#moj_import <minecraft:projection.glsl>
in vec3 Position;
out vec3 skyDirection;
void main() {
    skyDirection = Position;
    // Project a direction (w = 0): view bobbing multiplies a translation into ProjMat, which would shift
    // this unit cube by degrees. Bob and hurt rotations still apply. Depth test and writes are disabled,
    // so z = 0 stays safely inside both OpenGL [-w, w] and Vulkan/Metal [0, w] clip volumes without
    // far-plane rounding clipping faces on macOS Metal-backed OpenGL.
    vec4 clip = ProjMat * vec4(mat3(ModelViewMat) * Position, 0.0);
    gl_Position = vec4(clip.xy, 0.0, clip.w);
}
