#version 450
// Three positions by gl_VertexIndex, without a vertex buffer.
layout(location = 0) out vec3 vColour;

const vec2 kPos[3] = vec2[3](
    vec2( 0.0, -0.6),   // top
    vec2( 0.6,  0.6),   // bottom right
    vec2(-0.6,  0.6));  // bottom left

const vec3 kCol[3] = vec3[3](
    vec3(1.0, 0.0, 0.0),
    vec3(0.0, 1.0, 0.0),
    vec3(0.0, 0.0, 1.0));

void main() {
    gl_Position = vec4(kPos[gl_VertexIndex], 0.0, 1.0);
    vColour     = kCol[gl_VertexIndex];
}
