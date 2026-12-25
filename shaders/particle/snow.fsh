#version 330
uniform sampler2D Sampler0;
in vec2 texCoord0;
in vec4 vertexColor;
out vec4 fragColor;
void main() {
    vec2 p = texCoord0 * 2.0 - 1.0;
    float r = length(p), aa = max(length(fwidth(p)), .014);
    float sector = abs(mod(atan(p.y, p.x) + .523599, 1.047198) - .523599);
    vec2 q = vec2(cos(sector), sin(sector)) * r;
    float spoke = 1.0 - smoothstep(.032, .032 + aa, q.y);
    float branch = 1.0 - smoothstep(.026, .026 + aa, abs(q.y - abs(q.x - .42) * .68));
    branch *= smoothstep(.18, .26, q.x) * (1.0 - smoothstep(.58, .66, q.x));
    float crystal = max(spoke, branch) * (1.0 - smoothstep(.74, .90, r));
    // Soft radial powder glow blends seamlessly with the crisp crystal arms and stays clean at distance.
    float softCore = 1.0 - smoothstep(.10, .86, r);
    softCore = softCore * softCore;
    float detail = 1.0 - smoothstep(.04, .18, aa);
    float alpha = mix(softCore * .82, max(crystal * .80, softCore * .52), detail) * vertexColor.a;
    if (alpha < .002) discard;
    fragColor = vec4(vertexColor.rgb, alpha);
}
