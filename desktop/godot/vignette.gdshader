shader_type canvas_item;
render_mode unshaded;

// Lens falloff only. The HUD draws in its own layer above this rectangle.
void fragment() {
    vec2 d = (UV - 0.5) * 2.0;
    float edge = smoothstep(0.28, 1.95, dot(d,d));
    COLOR = vec4(0.004, 0.007, 0.011, 0.125 * edge);
}
