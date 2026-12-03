shader_type canvas_item;

uniform float strength : hint_range(0.0, 0.5) = 0.10;
uniform float vignette : hint_range(0.0, 1.0) = 0.22;

void fragment() {
	float line = step(0.5, fract(SCREEN_UV.y * 240.0));
	float vig = smoothstep(0.55, 1.05, distance(SCREEN_UV, vec2(0.5)) * 1.4);
	COLOR = vec4(0.0, 0.0, 0.0, strength * line + vignette * vig);
}
