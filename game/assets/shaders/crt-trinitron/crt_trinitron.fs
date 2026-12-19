#version 330

in vec2 fragTexCoord;
in vec4 fragColor;
out vec4 finalColor;

uniform sampler2D texture0;
uniform vec2 u_source_size;
uniform vec2 u_logical_size;
uniform vec2 u_output_size;
uniform vec2 u_render_size;
uniform float u_curvature;
uniform float u_scanline_strength;
uniform float u_mask_strength;
uniform float u_halation;

vec3 toLinear(vec3 c) {
    return pow(max(c, vec3(0.0)), vec3(2.2));
}

vec3 toSrgb(vec3 c) {
    return pow(max(c, vec3(0.0)), vec3(1.0 / 2.2));
}

vec2 curveUV(vec2 uv, float k) {
    vec2 p = uv * 2.0 - 1.0;
    vec2 offset = p.yx * p.yx * vec2(k * 0.72, k);
    p = p + p * offset;
    return p * 0.5 + 0.5;
}

float roundedBezel(vec2 uv, float radius) {
    vec2 p = abs(uv * 2.0 - 1.0) - (vec2(1.0) - vec2(radius));
    float d = length(max(p, vec2(0.0))) + min(max(p.x, p.y), 0.0) - radius;
    return 1.0 - smoothstep(-0.008, 0.004, d);
}

void main() {
    vec2 uv = curveUV(fragTexCoord, u_curvature);
    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
        finalColor = vec4(0.0, 0.0, 0.0, 1.0);
        return;
    }

    // Subtle RGB phosphor convergence offset at screen edges + crisp horizontal tap.
    vec2 dx = vec2(1.0 / max(u_source_size.x, 1.0), 0.0);
    vec2 dy = vec2(0.0, 1.0 / max(u_source_size.y, 1.0));
    float edge = length(uv - 0.5);
    vec2 conv = dx * (0.28 * edge);

    vec3 c_r = toLinear(texture(texture0, clamp(uv + conv, vec2(0.0), vec2(1.0))).rgb);
    vec3 c_g = toLinear(texture(texture0, uv).rgb);
    vec3 c_b = toLinear(texture(texture0, clamp(uv - conv, vec2(0.0), vec2(1.0))).rgb);
    vec3 center = vec3(c_r.r, c_g.g, c_b.b);

    // Lightweight local halation tap for warm Trinitron phosphor bleed.
    vec3 halo = (
        toLinear(texture(texture0, clamp(uv - dx * 2.0, vec2(0.0), vec2(1.0))).rgb) +
        toLinear(texture(texture0, clamp(uv + dx * 2.0, vec2(0.0), vec2(1.0))).rgb) +
        toLinear(texture(texture0, clamp(uv - dy * 2.0, vec2(0.0), vec2(1.0))).rgb) +
        toLinear(texture(texture0, clamp(uv + dy * 2.0, vec2(0.0), vec2(1.0))).rgb)
    ) * 0.25;
    vec3 lin = mix(center, center + halo * 0.65, u_halation);

    // Luminance-widened 240p Gaussian-like scanline profile.
    float scan_pos = (1.0 - uv.y) * u_logical_size.y;
    float scan_dist = abs(fract(scan_pos) - 0.5) * 2.0;
    float luma = dot(lin, vec3(0.2126, 0.7152, 0.0722));
    float width = mix(1.85, 1.05, sqrt(clamp(luma, 0.0, 1.0)));
    float beam = exp(-scan_dist * scan_dist * width * 2.2);
    float scan_mul = mix(1.0 - u_scanline_strength, 1.0 + u_scanline_strength * 0.48, beam);
    lin *= scan_mul;

    // Physical-pixel Aperture Grille (Sony Trinitron RGB vertical stripes).
    // Adapts pitch on 4K/Retina displays so triads stay visible without moire.
    float px_scale = max(1.0, floor(u_render_size.y / 1080.0 + 0.5));
    float triad = mod(floor(gl_FragCoord.x / px_scale), 3.0);
    vec3 mask = vec3(1.0 - u_mask_strength);
    if (triad < 0.5) mask.r = 1.0 + u_mask_strength * 0.65;
    else if (triad < 1.5) mask.g = 1.0 + u_mask_strength * 0.65;
    else mask.b = 1.0 + u_mask_strength * 0.65;
    lin *= mask;

    // Warm subtle CRT phosphor grade + soft rounded glass edge vignette.
    lin *= vec3(1.02, 1.00, 0.985);
    vec2 vp = uv * 2.0 - 1.0;
    float vig = clamp(1.0 - 0.16 * dot(vp, vp), 0.72, 1.0);
    float bezel = roundedBezel(uv, 0.055);
    lin *= vig * bezel;

    finalColor = vec4(toSrgb(lin * fragColor.rgb), 1.0);
}
