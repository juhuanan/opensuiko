#version 330

// Blur Busters CRT Beam Simulator BFI (With Seamless Gamma Correction)
// CREDIT: Teamwork of Mark Rejhon (@BlurBusters) & Timothy Lottes (@NOTimothyLottes)
// Upstream: https://github.com/blurbusters/crt-beam-simulator/blob/main/crt-simulator.glsl
//
// MIT License
//
// Copyright 2024 Mark Rejhon (@BlurBusters) & Timothy Lottes (@NOTimothyLottes)
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in
// all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
// THE SOFTWARE.
//
// Adapted to OpenSuiko's raylib GLSL 330 3-frame trailing buffer (`texture0`, `u_prev_frame`, `u_prev_frame2`).

in vec2 fragTexCoord;
in vec4 fragColor;
out vec4 finalColor;

uniform sampler2D texture0;      // Current 60 Hz frame
uniform sampler2D u_prev_frame;  // 1 tick ago
uniform sampler2D u_prev_frame2; // 2 ticks ago
uniform vec2 u_logical_size;
uniform int u_frame;
uniform int u_subframe_count;
uniform float u_gain_vs_blur;
uniform float u_gamma;
uniform float u_scanlines;

float selF1(float a, float b, bool p) { return p ? b : a; }

float linear2srgb1(float c, float g) {
    c = clamp(c, 0.0, 1.0);
    vec3 j = vec3(0.0031308 * 12.92, 12.92, 1.0 / g);
    vec2 k = vec2(1.055, -0.055);
    return selF1(c * j.y, pow(c, j.z) * k.x + k.y, c > 0.0031308);
}

vec3 linear2srgb(vec3 c, float g) {
    return vec3(linear2srgb1(c.r, g), linear2srgb1(c.g, g), linear2srgb1(c.b, g));
}

float srgb2linear1(float c, float g) {
    c = clamp(c, 0.0, 1.0);
    vec3 j = vec3(0.04045, 1.0 / 12.92, g);
    vec2 k = vec2(1.0 / 1.055, 0.055 / 1.055);
    return selF1(c * j.y, pow(c * k.x + k.y, j.z), c > j.x);
}

vec3 srgb2linear(vec3 c, float g) {
    return vec3(srgb2linear1(c.r, g), srgb2linear1(c.g, g), srgb2linear1(c.b, g));
}

float intervalOverlap(float a_start, float a_end, float b_start, float b_end) {
    return max(0.0, min(a_end, b_end) - max(a_start, b_start));
}

void main() {
    float g = max(u_gamma, 1.2);
    vec2 uv = fragTexCoord;
    // Top-to-bottom scanline position in raylib FBO UV orientation (v=1 top, v=0 bottom).
    float tubePos = clamp(1.0 - uv.y, 0.0, 1.0);

    vec3 curr_lin = srgb2linear(texture(texture0, uv).rgb * fragColor.rgb, g);

    // Optional subtle 240p scanlines so CRT motion clarity pairs with retro raster lines.
    float scan_wave = sin(tubePos * max(u_logical_size.y, 1.0) * 3.14159265);
    float scan_mul = mix(1.0 - u_scanlines, 1.0 + u_scanlines * 0.35, scan_wave * scan_wave);

    if (u_subframe_count <= 1) {
        // 60 Hz display: no BFI flicker; show clean gamma-accurate scanlined output.
        finalColor = vec4(linear2srgb(curr_lin * scan_mul, g), 1.0);
        return;
    }

    // LCD Anti-Retention Slew (Blur Busters LCD Saver): prevents even integer divisor polarity retention.
    float base_fph = float(u_subframe_count);
    bool is_even = (mod(base_fph, 2.0) < 0.0001);
    float framesPerHz = is_even ? (base_fph + 0.001) : base_fph;

    float effectiveFrame = float(u_frame);
    float crtRasterPos = mod(effectiveFrame, framesPerHz) / framesPerHz;

    vec3 prev1_lin = srgb2linear(texture(u_prev_frame, uv).rgb * fragColor.rgb, g);
    vec3 prev2_lin = srgb2linear(texture(u_prev_frame2, uv).rgb * fragColor.rgb, g);

    float brightnessScale = framesPerHz * clamp(u_gain_vs_blur, 0.1, 1.0);
    vec3 colorPrev2 = prev2_lin * brightnessScale;
    vec3 colorPrev1 = prev1_lin * brightnessScale;
    vec3 colorCurr  = curr_lin  * brightnessScale;

    float tubeFrame = tubePos * framesPerHz;
    float fStart = crtRasterPos * framesPerHz;
    float fEnd = fStart + 1.0;

    vec3 result = vec3(0.0);
    for (int ch = 0; ch < 3; ch++) {
        float Lprev2 = colorPrev2[ch];
        float Lprev1 = colorPrev1[ch];
        float Lcurr  = colorCurr[ch];
        if (Lprev2 <= 0.0 && Lprev1 <= 0.0 && Lcurr <= 0.0) {
            result[ch] = 0.0;
            continue;
        }
        float startPrev2 = tubeFrame - framesPerHz;
        float startPrev1 = tubeFrame;
        float startCurr  = tubeFrame + framesPerHz;

        float overlapPrev2 = intervalOverlap(startPrev2, startPrev2 + Lprev2, fStart, fEnd);
        float overlapPrev1 = intervalOverlap(startPrev1, startPrev1 + Lprev1, fStart, fEnd);
        float overlapCurr  = intervalOverlap(startCurr,  startCurr  + Lcurr,  fStart, fEnd);

        result[ch] = overlapPrev2 + overlapPrev1 + overlapCurr;
    }

    finalColor = vec4(linear2srgb(result * scan_mul, g), 1.0);
}
