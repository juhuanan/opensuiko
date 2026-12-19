#version 330

in vec2 fragTexCoord;
in vec4 fragColor;
out vec4 finalColor;

uniform sampler2D texture0;    // Pass 1 blurred phosphor glow
uniform sampler2D u_original;  // Original sharp game canvas
uniform vec2 u_logical_size;
uniform vec2 u_render_size;
uniform float u_bloom_strength;
uniform float u_curvature;
uniform float u_scanline_strength;
uniform float u_mask_strength;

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

    vec3 sharp = toLinear(texture(u_original, uv).rgb);
    vec3 glow = toLinear(texture(texture0, uv).rgb);

    // 240p bloom-modulated scanlines on sharp signal.
    float scan_pos = (1.0 - uv.y) * u_logical_size.y;
    float scan_dist = abs(fract(scan_pos) - 0.5) * 2.0;
    float luma = dot(sharp, vec3(0.2126, 0.7152, 0.0722));
    float beam = exp(-scan_dist * scan_dist * mix(2.1, 1.1, sqrt(clamp(luma, 0.0, 1.0))) * 2.1);
    vec3 scanned = sharp * mix(1.0 - u_scanline_strength, 1.0 + u_scanline_strength * 0.5, beam);

    // Classic staggered slot / shadow mask adapted to display physical pixel pitch.
    float px_scale = max(1.0, floor(u_render_size.y / 1080.0 + 0.5));
    float cell_x = floor(gl_FragCoord.x / px_scale);
    float cell_y = floor(gl_FragCoord.y / px_scale);
    float stagger = mod(cell_y, 2.0) * 1.5;
    float triad = mod(cell_x + stagger, 3.0);
    vec3 mask = vec3(1.0 - u_mask_strength);
    if (triad < 1.0) mask.r = 1.0 + u_mask_strength * 0.65;
    else if (triad < 2.0) mask.g = 1.0 + u_mask_strength * 0.65;
    else mask.b = 1.0 + u_mask_strength * 0.65;
    scanned *= mask;

    // Add wide glass halation on top of masked phosphors (physical CRT glass scattering).
    vec3 lin = scanned + glow * u_bloom_strength;

    vec2 vp = uv * 2.0 - 1.0;
    float vig = clamp(1.0 - 0.18 * dot(vp, vp), 0.70, 1.0);
    float bezel = roundedBezel(uv, 0.06);
    lin *= vig * bezel;

    finalColor = vec4(toSrgb(lin * fragColor.rgb), 1.0);
}
