#include <flutter/runtime_effect.glsl>

uniform vec2 u_size;      // 引擎注入：backdrop 纹理尺寸（物理像素）
uniform vec2 u_center;    // 控件中心（物理像素，相对 snapshot 左上角）
uniform float u_radius;   // 折射半径（物理像素）
uniform float u_strength; // 边缘偏移强度（物理像素）
uniform sampler2D u_texture;

out vec4 frag_color;

void main() {
  vec2 coord = FlutterFragCoord().xy;
  vec2 p = coord - u_center;
  float d = length(p);
  vec2 uv = coord / u_size;

  if (d < u_radius) {
    vec2 dir = p / max(d, 0.0001);
    float t = d / u_radius;
    float t4 = t * t * t * t;             // 四次方衰减：中心不动，边缘偏移最大
    vec2 offset = -dir * u_strength * t4; // 向内收缩（照片公式）
    frag_color = texture(u_texture, uv + offset / u_size);
  } else {
    frag_color = texture(u_texture, uv);
  }
}
