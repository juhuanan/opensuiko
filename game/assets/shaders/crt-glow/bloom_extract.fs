#version 330

in vec2 fragTexCoord;
in vec4 fragColor;
out vec4 finalColor;

uniform sampler2D texture0;
uniform vec2 u_source_size;

vec3 toLinear(vec3 c) {
    return pow(max(c, vec3(0.0)), vec3(2.2));
}

vec3 toSrgb(vec3 c) {
    return pow(max(c, vec3(0.0)), vec3(1.0 / 2.2));
}

vec3 sampleGlow(vec2 uv) {
    vec3 s = toLinear(texture(texture0, clamp(uv, vec2(0.0), vec2(1.0))).rgb);
    return s * smoothstep(0.12, 0.95, max(s.r, max(s.g, s.b)));
}

// Pass 1 (runs at source 640x480 once per 60 Hz tick): wide phosphor halation blur.
void main() {
    vec2 px = 1.0 / max(u_source_size, vec2(1.0));
    vec3 acc = sampleGlow(fragTexCoord) * 0.24;
    acc += sampleGlow(fragTexCoord + vec2(-2.0,  0.0) * px) * 0.13;
    acc += sampleGlow(fragTexCoord + vec2( 2.0,  0.0) * px) * 0.13;
    acc += sampleGlow(fragTexCoord + vec2( 0.0, -2.0) * px) * 0.13;
    acc += sampleGlow(fragTexCoord + vec2( 0.0,  2.0) * px) * 0.13;
    acc += sampleGlow(fragTexCoord + vec2(-4.0, -3.0) * px) * 0.06;
    acc += sampleGlow(fragTexCoord + vec2( 4.0, -3.0) * px) * 0.06;
    acc += sampleGlow(fragTexCoord + vec2(-4.0,  3.0) * px) * 0.06;
    acc += sampleGlow(fragTexCoord + vec2( 4.0,  3.0) * px) * 0.06;

    finalColor = vec4(toSrgb(acc), 1.0);
}
