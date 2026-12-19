#version 330

in vec2 fragTexCoord;
in vec4 fragColor;
out vec4 finalColor;

uniform sampler2D texture0;
uniform vec2 u_logical_size;
uniform vec2 u_render_size;
uniform int u_subframe;
uniform int u_subframe_count;
uniform float u_scanline_strength;
uniform float u_mask_strength;
uniform float u_phosphor_decay;

vec3 toLinear(vec3 c) {
    return pow(max(c, vec3(0.0)), vec3(2.2));
}

vec3 toSrgb(vec3 c) {
    return pow(max(c, vec3(0.0)), vec3(1.0 / 2.2));
}

// Rolling CRT electron beam simulator:
// - At 120 Hz (u_subframe_count = 2) or 240 Hz (u_subframe_count = 4), sweeps an
//   illuminated phosphor band from top to bottom per 60 Hz game frame to drastically
//   reduce sample-and-hold LCD/OLED motion blur while scrolling.
// - At 60 Hz (u_subframe_count = 1), degrades cleanly to a bright PVM CRT filter.
void main() {
    vec4 raw = texture(texture0, fragTexCoord) * fragColor;
    vec3 lin = toLinear(raw.rgb);

    // Top-to-bottom normalized raster Y (fragTexCoord.y = 1 at top in raylib FBO blits).
    float raster_y = clamp(1.0 - fragTexCoord.y, 0.0, 1.0);

    // 240p scanlines.
    float scan_wave = sin(raster_y * u_logical_size.y * 3.14159265);
    float beam_line = scan_wave * scan_wave;
    float luma = dot(lin, vec3(0.2126, 0.7152, 0.0722));
    float depth = clamp(u_scanline_strength * (1.0 - 0.30 * sqrt(clamp(luma, 0.0, 1.0))), 0.0, 0.85);
    lin *= mix(1.0 - depth, 1.0 + depth * 0.42, beam_line);

    // Subtle aperture grille.
    float px_scale = max(1.0, floor(u_render_size.y / 1080.0 + 0.5));
    float triad = mod(floor(gl_FragCoord.x / px_scale), 3.0);
    vec3 mask = vec3(1.0 - u_mask_strength);
    if (triad < 0.5) mask.r = 1.0 + u_mask_strength * 0.6;
    else if (triad < 1.5) mask.g = 1.0 + u_mask_strength * 0.6;
    else mask.b = 1.0 + u_mask_strength * 0.6;
    lin *= mask;

    // Rolling CRT electron beam sweep on high-refresh displays (120Hz / 240Hz).
    if (u_subframe_count > 1) {
        float count = float(u_subframe_count);
        float phase = (float(u_subframe) + 1.0) / count;
        // Circular distance behind the beam head (top -> bottom wrap).
        float behind = fract(phase - raster_y + 1.0);
        // Active lit slice + exponential phosphor decay tail; boost peak slightly for perceptual brightness.
        float slice = 1.0 / count;
        float gain = 0.0;
        if (behind <= slice) {
            float local = behind / slice;
            gain = mix(1.0, u_phosphor_decay, local * local);
        } else {
            float tail = (behind - slice) / max(1.0 - slice, 0.001);
            gain = u_phosphor_decay * exp(-tail * 5.2);
        }
        // Conserve average brightness across subframes without hard-clipping highlights.
        float energy_boost = mix(1.0, count * 0.72, 0.85);
        lin *= clamp(gain * energy_boost, 0.0, 2.2);
    }

    finalColor = vec4(toSrgb(lin), raw.a);
}
