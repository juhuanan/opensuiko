#version 330

in vec2 fragTexCoord;
in vec4 fragColor;
out vec4 finalColor;

uniform sampler2D texture0;
uniform vec2 u_source_size;
uniform vec2 u_logical_size;
uniform vec2 u_output_size;
uniform float u_scanline_strength;
uniform float u_beam_bloom;
uniform float u_vignette;

vec3 toLinear(vec3 c) {
    return pow(max(c, vec3(0.0)), vec3(2.2));
}

vec3 toSrgb(vec3 c) {
    return pow(max(c, vec3(0.0)), vec3(1.0 / 2.2));
}

void main() {
    // Sharp horizontal sampling keeps 640x480 UI crisp while projecting 240p scanlines.
    vec2 texel = fragTexCoord * u_source_size;
    vec2 scale = max(u_output_size / max(u_source_size, vec2(1.0)), vec2(1.0));
    vec2 region = 0.5 - 0.5 / scale;
    vec2 f = fract(texel) - 0.5;
    vec2 sharp = (f - clamp(f, -region, region)) / max(0.5 - region, vec2(0.0001));
    vec2 uv = (floor(texel) + 0.5 + 0.5 * sharp) / u_source_size;

    vec4 raw = texture(texture0, clamp(uv, vec2(0.0), vec2(1.0))) * fragColor;
    vec3 lin = toLinear(raw.rgb);

    // Authentic 240p scanline phase from logical retro height (240 lines).
    float luma = dot(lin, vec3(0.2126, 0.7152, 0.0722));
    float scan_phase = (1.0 - fragTexCoord.y) * u_logical_size.y * 3.14159265;
    float scan_wave = sin(scan_phase);
    float beam = scan_wave * scan_wave;

    // Brighter phosphors naturally widen the electron beam vertically.
    float depth = clamp(u_scanline_strength * (1.0 - u_beam_bloom * sqrt(clamp(luma, 0.0, 1.0))), 0.0, 0.85);
    float scan_mul = mix(1.0 - depth, 1.0 + depth * 0.42, beam);
    lin *= scan_mul;

    // Subtle PVM corner falloff.
    vec2 centered = fragTexCoord * 2.0 - 1.0;
    float vig = 1.0 - u_vignette * dot(centered, centered) * 0.45;
    lin *= max(vig, 0.0);

    finalColor = vec4(toSrgb(lin), raw.a);
}
