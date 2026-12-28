#version 440
// Draws a picture cropped to its frame ("cover"), with round corners.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float radius;
    vec2 frame;   // size of the frame
    float aspect; // of the picture
};
layout(binding = 1) uniform sampler2D source;
void main() {
    float f = frame.x / max(frame.y, 1.0);
    vec2 part = f > aspect ? vec2(1.0, aspect / f) : vec2(f / aspect, 1.0);
    vec4 c = texture(source, (qt_TexCoord0 - 0.5) * part + 0.5);
    vec2 q = abs(qt_TexCoord0 - 0.5) * frame - 0.5 * frame + radius;
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
    float edge = radius > 0.0 ? 1.0 - smoothstep(-0.6, 0.6, d) : 1.0;
    fragColor = c * edge * qt_Opacity;
}
