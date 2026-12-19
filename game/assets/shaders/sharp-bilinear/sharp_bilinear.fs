#version 330

in vec2 fragTexCoord;
in vec4 fragColor;
out vec4 finalColor;

uniform sampler2D texture0;
uniform vec2 u_source_size;
uniform vec2 u_output_size;
uniform float u_sharpness;

// Anti-shimmer sharp bilinear pixel filter for clean non-integer / Fit-to-Height scaling.
void main() {
    vec2 texel = fragTexCoord * u_source_size;
    vec2 scale = max(u_output_size / max(u_source_size, vec2(1.0)), vec2(1.0));
    vec2 region_range = 0.5 - 0.5 / mix(vec2(1.0), scale, clamp(u_sharpness, 0.0, 1.0));

    vec2 f = fract(texel);
    vec2 center_dist = f - 0.5;
    vec2 clamped = (center_dist - clamp(center_dist, -region_range, region_range)) / max(0.5 - region_range, vec2(0.0001));
    vec2 sharp_uv = (floor(texel) + 0.5 + 0.5 * clamped) / u_source_size;

    finalColor = texture(texture0, clamp(sharp_uv, vec2(0.0), vec2(1.0))) * fragColor;
}
