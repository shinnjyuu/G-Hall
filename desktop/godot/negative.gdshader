shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Packed as scene-linear diffuse irradiance / pi. The live key was excluded
// from the bake. The map is never sampled in sRGB or multiplied by UV0 twice.
uniform sampler2D lightmap : filter_linear, repeat_disable;
uniform sampler2D grain : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D relief : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D orm : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D display_map : source_color, hint_default_white;
uniform bool baked;
uniform bool tiled;
uniform bool has_orm;
uniform vec3 reflectance;
uniform vec3 filament;
uniform float exposure_units;
uniform vec2 dry_range;
uniform float specular_level;
uniform float metal;
uniform float coat;
uniform float micro_normal;
varying vec2 chart;

void vertex() {
    chart = UV2;
    if (tiled) {
        chart += INSTANCE_CUSTOM.xy;
    }
}

void fragment() {
    vec3 base = texture(grain, UV).rgb * reflectance;
    vec3 pbr = has_orm ? texture(orm, UV).rgb : vec3(1.0, 0.765, 1.0);
    ALBEDO = base;
    METALLIC = metal * pbr.b;
    SPECULAR = specular_level;
    ROUGHNESS = mix(dry_range.x, dry_range.y, clamp((pbr.g - 0.53) / 0.47, 0.0, 1.0));
    CLEARCOAT = coat;
    CLEARCOAT_ROUGHNESS = 0.39;
    NORMAL_MAP = texture(relief, UV).rgb;
    NORMAL_MAP_DEPTH = micro_normal;
    AO = pbr.r;
    vec3 radiance = filament * texture(display_map, UV).rgb;
    if (baked) {
        vec3 bounce = texture(lightmap, chart).rgb;
        // Cool low exposures without adding a constant grey ambient term.
        float shade = 1.0 - smoothstep(0.01, 0.38, dot(bounce, vec3(0.2126, 0.7152, 0.0722)));
        bounce *= mix(vec3(1.0), vec3(0.82, 0.95, 1.12), shade);
        // Retain the rough, diffuse component of aged metal. Probes and
        // the live key supply its view-dependent reflections.
        radiance += base * bounce * (1.0 - METALLIC * 0.66) * mix(1.0, pbr.r, 0.30);
    }
    EMISSION = radiance * exposure_units;
}
