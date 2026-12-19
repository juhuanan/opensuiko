#version 330

// SPDX-FileCopyrightText:  2020-2026 The DOSBox Staging Team
// SPDX-FileCopyrightText:  2011-2021 Hyllian <sergiogdb@gmail.com>
// SPDX-FileCopyrightText:  2020-2020 Tyrells
// SPDX-License-Identifier: MIT
//
// Hyllian's CRT Shader
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
// The above copyright notice and this permission notice shall be included in
// all copies or substantial portions of the Software.
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
//
// Includes hunterk's CRT phosphor mask_weights (Public Domain).
// Upstream: https://github.com/dosbox-staging/dosbox-staging/blob/main/resources/shaders/crt/crt-hyllian.glsl
// Adapted to OpenSuiko's raylib GLSL 330 uniform contract.

in vec2 fragTexCoord;
in vec4 fragColor;
out vec4 finalColor;

uniform sampler2D texture0;
uniform vec2 u_source_size;
uniform vec2 u_logical_size;
uniform vec2 u_render_size;

uniform float BEAM_PROFILE;
uniform float HFILTER_PROFILE;
uniform float BEAM_MIN_WIDTH;
uniform float BEAM_MAX_WIDTH;
uniform float SCANLINES_STRENGTH;
uniform float COLOR_BOOST;
uniform float SHARPNESS_HACK;
uniform float PHOSPHOR_LAYOUT;
uniform float MASK_INTENSITY;
uniform float CRT_ANTI_RINGING;
uniform float INPUT_GAMMA;
uniform float OUTPUT_GAMMA;

vec4 gammaIn(vec4 color) {
    return pow(max(color, vec4(0.0)), vec4(INPUT_GAMMA));
}

vec4 gammaOut(vec4 color) {
    return pow(max(color, vec4(0.0)), vec4(1.0 / max(OUTPUT_GAMMA, 0.1)));
}

// CRT mask effects by hunterk (Public Domain)
vec3 mask_weights(vec2 coord, float mask_intensity, int phosphor_layout) {
    vec3 weights = vec3(1.0, 1.0, 1.0);
    float on = 1.0;
    float off = 1.0 - mask_intensity;

    vec3 red     = vec3(on,  off, off);
    vec3 green   = vec3(off, on,  off);
    vec3 blue    = vec3(off, off, on );
    vec3 magenta = vec3(on,  off, on );
    vec3 yellow  = vec3(on,  on,  off);
    vec3 cyan    = vec3(off, on,  on );
    vec3 black   = vec3(off, off, off);

    vec3 aperture_weights = mix(magenta, green, floor(mod(coord.x, 2.0)));

    if (phosphor_layout == 0) {
        return weights;
    } else if (phosphor_layout == 1) {
        return aperture_weights;
    } else if (phosphor_layout == 2) {
        vec3 inverse_aperture = mix(green, magenta, floor(mod(coord.x, 2.0)));
        return mix(aperture_weights, inverse_aperture, floor(mod(coord.y, 2.0)));
    } else if (phosphor_layout == 4) {
        return mix(yellow, blue, floor(mod(coord.x, 2.0)));
    } else if (phosphor_layout == 9) {
        vec3 big_ap_rgb[4] = vec3[4](red, yellow, cyan, blue);
        int w = int(floor(mod(coord.x, 4.0)));
        return big_ap_rgb[w];
    } else if (phosphor_layout == 11) {
        vec3 delta_1_1[4] = vec3[4](red, green, blue, black);
        vec3 delta_1_2[4] = vec3[4](blue, black, red, green);
        int w = int(floor(mod(coord.y, 2.0)));
        int z = int(floor(mod(coord.x, 4.0)));
        return (w == 1) ? delta_1_1[z] : delta_1_2[z];
    } else if (phosphor_layout == 14) {
        vec3 slot2_1[6] = vec3[6](magenta, green, black, black,   black, black);
        vec3 slot2_2[6] = vec3[6](magenta, green, black, magenta, green, black);
        vec3 slot2_3[6] = vec3[6](black,   black, black, magenta, green, black);
        int w = int(floor(mod(coord.y, 3.0)));
        int z = int(floor(mod(coord.x, 6.0)));
        return (w == 1) ? slot2_1[z] : (w == 2) ? slot2_2[z] : slot2_3[z];
    }
    return weights;
}

mat4 get_hfilter_profile() {
    float bf = 0.0;
    float cf = (HFILTER_PROFILE >= 0.5) ? 0.5 : 0.0;

    return mat4(
                   (-bf - 6.0 * cf) / 6.0,          (3.0 * bf + 12.0 * cf) / 6.0, (-3.0 * bf - 6.0 * cf) / 6.0,              bf / 6.0,
         (12.0 - 9.0 * bf - 6.0 * cf) / 6.0, (-18.0 + 12.0 * bf + 6.0 * cf) / 6.0,                         0.0, (6.0 - 2.0 * bf) / 6.0,
        -(12.0 - 9.0 * bf - 6.0 * cf) / 6.0,  (18.0 - 15.0 * bf - 12.0 * cf) / 6.0,  (3.0 * bf + 6.0 * cf) / 6.0,              bf / 6.0,
                    (bf + 6.0 * cf) / 6.0,                                    -cf,                         0.0,                   0.0
    );
}

vec4 get_beam_profile() {
    vec4 bp = vec4(SCANLINES_STRENGTH, BEAM_MIN_WIDTH, BEAM_MAX_WIDTH, COLOR_BOOST);
    if (BEAM_PROFILE == 1.0) {
        bp = vec4(0.62, 1.00, 1.00, 1.40);
    } else if (BEAM_PROFILE == 2.0) {
        bp = vec4(0.72, 1.00, 1.00, 1.20);
    }
    return bp;
}

void main() {
    vec4 profile = get_beam_profile();
    float scanlines_strength = 4.0 * profile.x;
    float beam_min_width = profile.y;
    float beam_max_width = profile.z;
    float color_boost = profile.w;

    // 640px horizontal text clarity + authentic 240p vertical scanlines.
    vec2 TextureSize = vec2(max(u_source_size.x, 1.0) * SHARPNESS_HACK, max(u_logical_size.y, 1.0));
    vec2 dx = vec2(1.0 / TextureSize.x, 0.0);
    vec2 dy = vec2(0.0, 1.0 / TextureSize.y);

    vec2 pix_coord = fragTexCoord * TextureSize + vec2(-0.5, 0.5);
    vec2 tc = (floor(pix_coord) + vec2(0.5, 0.5)) / TextureSize;
    vec2 fp = fract(pix_coord);

    vec4 c00 = gammaIn(texture(texture0, clamp(tc - dx - dy, vec2(0.0), vec2(1.0))));
    vec4 c01 = gammaIn(texture(texture0, clamp(tc - dy,      vec2(0.0), vec2(1.0))));
    vec4 c02 = gammaIn(texture(texture0, clamp(tc + dx - dy, vec2(0.0), vec2(1.0))));
    vec4 c03 = gammaIn(texture(texture0, clamp(tc + 2.0 * dx - dy, vec2(0.0), vec2(1.0))));

    vec4 c10 = gammaIn(texture(texture0, clamp(tc - dx,      vec2(0.0), vec2(1.0))));
    vec4 c11 = gammaIn(texture(texture0, clamp(tc,           vec2(0.0), vec2(1.0))));
    vec4 c12 = gammaIn(texture(texture0, clamp(tc + dx,      vec2(0.0), vec2(1.0))));
    vec4 c13 = gammaIn(texture(texture0, clamp(tc + 2.0 * dx, vec2(0.0), vec2(1.0))));

    mat4 invX = get_hfilter_profile();
    mat4 color_matrix0 = mat4(c00, c01, c02, c03);
    mat4 color_matrix1 = mat4(c10, c11, c12, c13);

    vec4 invX_Px = vec4(fp.x * fp.x * fp.x, fp.x * fp.x, fp.x, 1.0) * invX;
    vec4 color0 = color_matrix0 * invX_Px;
    vec4 color1 = color_matrix1 * invX_Px;

    vec4 min_sample0 = min(c01, c02);
    vec4 max_sample0 = max(c01, c02);
    vec4 min_sample1 = min(c11, c12);
    vec4 max_sample1 = max(c11, c12);

    vec4 aux = color0;
    color0 = clamp(color0, min_sample0, max_sample0);
    color0 = mix(aux, color0, CRT_ANTI_RINGING * step(0.0, (c00 - c01) * (c02 - c03)));

    aux = color1;
    color1 = clamp(color1, min_sample1, max_sample1);
    color1 = mix(aux, color1, CRT_ANTI_RINGING * step(0.0, (c10 - c11) * (c12 - c13)));

    float pos0 = fp.y;
    float pos1 = 1.0 - fp.y;

    vec4 lum0 = mix(vec4(beam_min_width), vec4(beam_max_width), clamp(color0, 0.0, 1.0));
    vec4 lum1 = mix(vec4(beam_min_width), vec4(beam_max_width), clamp(color1, 0.0, 1.0));

    vec4 d0 = scanlines_strength * pos0 / (lum0 + 0.0000001);
    vec4 d1 = scanlines_strength * pos1 / (lum1 + 0.0000001);

    d0 = exp(-d0 * d0);
    d1 = exp(-d1 * d1);

    vec4 color = color_boost * (color0 * d0 + color1 * d1);

    float px_scale = max(1.0, floor(u_render_size.y / 1080.0 + 0.5));
    color.rgb *= mask_weights(gl_FragCoord.xy / px_scale, MASK_INTENSITY, int(PHOSPHOR_LAYOUT));

    color = clamp(gammaOut(color * vec4(fragColor.rgb, 1.0)), 0.0, 1.0);
    finalColor = vec4(color.rgb, 1.0);
}
