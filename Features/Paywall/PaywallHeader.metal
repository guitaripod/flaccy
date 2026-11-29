#include <metal_stdlib>
using namespace metal;

struct PaywallHeaderUniforms {
    float2 size;
    float2 coverCenter;
    float coverHalf;
    float coverRadius;
    float flow;
    float rings;
    float energy;
    float level;
    float fade;
    float blurLevel;
};

struct PaywallHeaderVaryings {
    float4 position [[position]];
    float2 uv;
};

vertex PaywallHeaderVaryings paywall_header_vertex(uint vertexID [[vertex_id]]) {
    float2 positions[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
    PaywallHeaderVaryings out;
    out.position = float4(positions[vertexID], 0.0, 1.0);
    out.uv = float2(positions[vertexID].x * 0.5 + 0.5, 0.5 - positions[vertexID].y * 0.5);
    return out;
}

static float headerHash(float2 p) {
    p = fract(p * float2(127.1, 311.7));
    p += dot(p, p + 34.23);
    return fract(p.x * p.y);
}

static float headerNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = headerHash(i);
    float b = headerHash(i + float2(1.0, 0.0));
    float c = headerHash(i + float2(0.0, 1.0));
    float d = headerHash(i + float2(1.0, 1.0));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

static float headerFbm(float2 p) {
    float value = 0.0;
    float amplitude = 0.5;
    for (int octave = 0; octave < 3; octave++) {
        value += amplitude * headerNoise(p);
        p = p * 2.07 + float2(1.7, 9.2);
        amplitude *= 0.5;
    }
    return value;
}

static float roundedSquareDistance(float2 p, float halfSide, float radius) {
    float2 q = abs(p) - float2(halfSide - radius);
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

static float3 saturated(float3 color, float amount) {
    float luma = dot(color, float3(0.2126, 0.7152, 0.0722));
    return max(mix(float3(luma), color, amount), 0.0);
}

static float3 litFrom(float3 color) {
    float luma = dot(color, float3(0.2126, 0.7152, 0.0722));
    float lift = clamp(0.55 / max(luma, 0.03), 1.0, 5.0);
    return min(color * lift, float3(1.0));
}

static float expandingRings(float outside, float phase) {
    float light = 0.0;
    for (int k = 0; k < 3; k++) {
        float age = fract(phase + float(k) / 3.0);
        float radius = 0.02 + age * 0.85;
        float width = 0.010 + 0.035 * age;
        float ring = exp(-pow((outside - radius) / width, 2.0));
        light += ring * (1.0 - age) * (1.0 - age);
    }
    return light;
}

static float driftingDust(float2 p, float outside, float flow) {
    float angle = atan2(p.y, p.x);
    float2 polar = float2((angle + 3.14159265) * 8.0, outside * 20.0 - flow * 0.5);
    float2 cell = floor(polar);
    float2 local = fract(polar) - 0.5;
    float seed = headerHash(cell);
    float2 offset = (float2(headerHash(cell + 3.1), headerHash(cell + 7.7)) - 0.5) * 0.6;
    float speck = smoothstep(0.09, 0.0, length(local - offset));
    float twinkle = 0.55 + 0.45 * sin(flow * 1.7 + seed * 40.0);
    return speck * step(0.8, seed) * twinkle * exp(-outside * 2.6);
}

fragment float4 paywall_header_fragment(
    PaywallHeaderVaryings in [[stage_in]],
    constant PaywallHeaderUniforms &u [[buffer(0)]],
    texture2d<float> cover [[texture(0)]],
    sampler coverSampler [[sampler(0)]]
) {
    float aspect = u.size.x / max(u.size.y, 1.0);
    float2 p = (in.uv - u.coverCenter) * float2(aspect, 1.0);
    float t = u.flow;
    float outside = max(roundedSquareDistance(p, u.coverHalf, u.coverRadius), 0.0);

    float2 swirl = float2(
        headerFbm(p * 2.3 + float2(t * 0.05, -t * 0.035)),
        headerFbm(p * 2.3 + float2(5.2 - t * 0.04, 1.3 + t * 0.045))
    ) - 0.5;
    float2 drifted = p + swirl * (0.16 + 0.55 * outside);
    float2 nearestEdge = clamp(drifted, -u.coverHalf * 0.78, u.coverHalf * 0.78);
    float2 coverUV = nearestEdge / (2.0 * u.coverHalf) + 0.5;
    float3 edgeColor = cover.sample(coverSampler, coverUV, level(u.blurLevel)).rgb;
    float3 bodyColor = cover.sample(coverSampler, coverUV * 0.6 + 0.2, level(u.blurLevel + 1.5)).rgb;
    float3 light = litFrom(saturated(mix(bodyColor, edgeColor, 0.6), 1.35));

    float reach = 3.9 - 1.1 * u.energy - 0.8 * u.level;
    float glow = exp(-outside * reach) * (0.95 + 0.35 * u.level);

    float angle = atan2(p.y, p.x);
    float rays = headerFbm(float2(angle * 2.6 + swirl.x * 1.4, outside * 3.2 - t * 0.2));
    rays = smoothstep(0.4, 0.9, rays) * exp(-outside * 2.0) * (0.5 + 0.3 * u.energy);

    float rings = expandingRings(outside, u.rings) * (0.2 * u.energy + 0.22 * u.level);
    float dust = driftingDust(p, outside, t);

    float3 color = light * (glow + rays) + (light * 0.7 + 0.3) * rings + float3(0.95, 0.97, 1.0) * dust * 0.7;
    float alpha = clamp(glow * 0.92 + rays * 0.8 + rings + dust * 0.6, 0.0, 1.0);

    float bottomFade = smoothstep(1.0, 0.6, in.uv.y);
    float sideFade = smoothstep(0.0, 0.1, in.uv.x) * smoothstep(1.0, 0.9, in.uv.x);
    alpha *= bottomFade * sideFade * u.fade;
    color = min(color, float3(1.0));
    float dither = (headerHash(in.position.xy) - 0.5) / 255.0;
    return float4(color * alpha + dither * alpha, alpha);
}
