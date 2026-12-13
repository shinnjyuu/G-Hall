shader_type spatial;
render_mode cull_disabled, blend_mix, specular_disabled;

// Integral of a periodic train of strings. UV.x is measured in pitches.
// Filtering the whole pixel footprint (including adjacent strings) avoids
// a flashing line when a dolly carries a string between two pixel centres.
float accumulated(float x, float duty) {
	return floor(x)*duty + clamp(fract(x) - 0.5 + 0.5*duty, 0.0, duty);
}

void fragment() {
	float duty = UV2.x;
	float width = max(fwidth(UV.x),0.0001);
	float coverage = (accumulated(UV.x+0.5*width,duty)-accumulated(UV.x-0.5*width,duty))/width;
	float distant = smoothstep(0.54,1.12,width);
	// Natural gut, C and F, in linear colour. At subpixel pitch the seven
	// adjacent colours converge to their average instead of a coloured moire.
	vec3 gut = vec3(0.776,0.672,0.479);
	vec3 red = vec3(0.485,0.076,0.053);
	vec3 blue = vec3(0.048,0.125,0.279);
	vec3 dye = UV2.y < 0.5 ? gut : (UV2.y < 1.5 ? red : blue);
	float radius = clamp((fract(UV.x)-0.5)*2.0/duty,-1.0,1.0);
	float roundness = mix(1.0-0.24*radius*radius,0.92,smoothstep(0.02,duty,width));
	ALBEDO = mix(dye,(5.0*gut+red+blue)/7.0,distant)*roundness;
	ROUGHNESS = 0.67;
	ALPHA = clamp(mix(coverage,duty,distant),0.0,1.0);
}
