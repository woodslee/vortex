#include <metal_stdlib>
using namespace metal;

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

// Keep this layout in sync with VortexUniforms in VortexRenderer.swift.
struct Uniforms {
    float2 resolution;
    float2 center;
    float time;
    float radius;
    float strength;
    float composite;
    float deltaTime;
    float resetHistory;
    float effectKind;
    float reliefStrength;
    float4 vortex;      // rotation, suction, recovery time, eye depth
    float4 ballShape;   // radius ratio, absolute height ratio, blur, warp
    float4 ballFabric;  // fold strength, count, extent, rise time
    float4 ballSurface; // recovery time, tone limit, adaptive lighting, fold bend
};

constant float flowSupport = 1.65;

vertex VertexOut vortexVertex(uint id [[vertex_id]]) {
    float2 p = float2((id << 1) & 2, id & 2);
    VertexOut out;
    out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    out.uv = float2(p.x, 1.0 - p.y);
    return out;
}

float smoother(float low, float high, float x) {
    float t = saturate((x - low) / (high - low));
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
}

float2 waterVelocity(float2 point, constant Uniforms &u) {
    float2 q = (point - u.center) / u.radius;
    float r2 = dot(q, q);
    // Speed, slope, and curvature vanish at the outer boundary (C2).
    float taper = pow(max(0.0, 1.0 - r2 / (flowSupport * flowSupport)), 3.0);
    float angularRate = (1.2 + 5.0 / (1.0 + 4.0 * r2)) * taper * u.vortex.x;
    float inwardRate = 0.90 * taper / (0.16 + r2) * u.vortex.y;
    // Downward-positive screen y makes (-q.y, q.x) clockwise everywhere.
    return (angularRate * float2(-q.y, q.x) - inwardRate * q) * u.radius * u.strength;
}

float clothHeight(texture2d<half> flow, sampler s, float2 uv) {
    float4 state = float4(flow.sample(s, uv));
    return state.w + state.x;
}

// RG = source displacement in screen points, B = current/wake coverage.
// Each pixel has one transported source coordinate, rather than two images.
fragment half4 flowFragment(VertexOut in [[stage_in]],
                            texture2d<half> previousFlow [[texture(0)]],
                            constant Uniforms &u [[buffer(0)]]) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 point = in.uv * u.resolution;
    float dt = clamp(u.deltaTime, 0.0, 0.05);
    if (u.effectKind > 0.5) {
        // A cloth height field stays in desktop coordinates after the ball
        // leaves. It rises quickly and settles gradually at each location.
        float oldHeight = u.resetHistory > 0.5 ? 0.0 : clothHeight(previousFlow, s, in.uv);
        float ballRadius = u.radius * u.ballShape.x;
        float2 q = (point - u.center) / ballRadius;
        float r = length(q);
        float profile = pow(max(0.0, 1.0 - dot(q, q)), 3.0);
        // Raised fabric gathers into curved radial pleats around the ball's
        // foot. Keep the crown unchanged; smoothly taper the folds into the
        // surrounding desktop instead of giving the bump a circular rim.
        float theta = atan2(q.y, q.x);
        float foldEnvelope = smoother(0.58, 0.84, r) * (1.0 - smoother(1.04, u.ballFabric.z, r));
        float weave = sin(dot(point, float2(0.013, 0.009))) * 0.28;
        float foldPhase = theta * round(u.ballFabric.y) + sin(theta * 3.0 + r * 1.8) * u.ballSurface.w + r * 1.4 + weave;
        float ridges = pow(0.5 + 0.5 * cos(foldPhase), 4.0);
        float folds = foldEnvelope * ridges * 0.055 * u.ballFabric.x;
        float targetHeight = u.radius * u.ballShape.y * (profile + folds) * u.strength;
        float response = targetHeight > oldHeight ? 1.0 / u.ballFabric.w : 3.6 / u.ballSurface.x;
        float height = mix(oldHeight, targetHeight, 1.0 - exp(-dt * response));
        if (height < 0.015) { return half4(0.0); }
        float coverage = saturate(height / (ballRadius * 0.002));
        // Split height into high/low halves so the fabric normals stay smooth
        // even on a nearly flat crown, without increasing the field's memory.
        half high = half(height);
        return half4(half(height - float(high)), 0.0h, half(coverage), high);
    }
    float2 midpoint = point - waterVelocity(point, u) * dt * 0.5;
    float2 previousPoint = clamp(point - waterVelocity(midpoint, u) * dt,
                                 float2(0.0), u.resolution);
    float4 previous = float4(0.0);
    if (u.resetHistory < 0.5) {
        previous = float4(previousFlow.sample(s, previousPoint / u.resolution));
    }
    float r = length((point - u.center) / u.radius);
    float coverage = (1.0 - smoother(1.25, flowSupport, r)) * u.strength;
    float recoveryRate = mix(4.0, 0.08, 1.0 - smoother(1.25, flowSupport, r)) / u.vortex.z;
    float2 displacement = (previous.xy + previousPoint - point) * exp(-dt * recoveryRate);
    float wake = max(0.0, previous.z * exp(-dt * 4.5 / u.vortex.z) - dt * 0.02 / u.vortex.z);
    float alpha = max(coverage, wake);
    if (alpha < 0.003) { return half4(0.0); }
    return half4(half2(displacement), half(alpha), 0.0h);
}

float3 surfaceSample(texture2d<float> desktop, sampler s, float2 uv) {
    float2 dx = dfdx(uv) * 0.35;
    float2 dy = dfdy(uv) * 0.35;
    return desktop.sample(s, uv).rgb * 0.4
         + desktop.sample(s, uv + dx + dy).rgb * 0.15
         + desktop.sample(s, uv + dx - dy).rgb * 0.15
         + desktop.sample(s, uv - dx + dy).rgb * 0.15
         + desktop.sample(s, uv - dx - dy).rgb * 0.15;
}

float3 blurredClothSample(texture2d<float> desktop, sampler s, float2 uv, float2 blurUV) {
    // A symmetric soft footprint avoids a double image while visibly blurring
    // the raised fabric. Its radius converges to zero at the contact edge.
    float3 color = desktop.sample(s, uv).rgb * 0.20;
    for (int axis = 0; axis < 2; ++axis) {
        float2 direction = axis == 0 ? float2(1, 0) : float2(0, 1);
        color += (desktop.sample(s, uv + direction * blurUV * 0.4).rgb
                + desktop.sample(s, uv - direction * blurUV * 0.4).rgb) * 0.115;
        color += (desktop.sample(s, uv + direction * blurUV).rgb
                + desktop.sample(s, uv - direction * blurUV).rgb) * 0.025;
    }
    color += (desktop.sample(s, uv + float2(0.6, 0.6) * blurUV).rgb
            + desktop.sample(s, uv + float2(0.6, -0.6) * blurUV).rgb
            + desktop.sample(s, uv + float2(-0.6, 0.6) * blurUV).rgb
            + desktop.sample(s, uv - float2(0.6, 0.6) * blurUV).rgb) * 0.06;
    return color;
}

float4 localSurfaceDetail(texture2d<float> desktop, sampler s, float2 uv, float2 spacing) {
    float3 mean = float3(0.0);
    float3 squared = float3(0.0);
    for (int y = -1; y <= 1; ++y) {
        for (int x = -1; x <= 1; ++x) {
            float3 value = desktop.sample(s, uv + float2(x, y) * spacing).rgb;
            mean += value;
            squared += value * value;
        }
    }
    mean /= 9.0;
    float variance = dot(max(float3(0.0), squared / 9.0 - mean * mean), float3(0.2126, 0.7152, 0.0722));
    return float4(mean, variance);
}

fragment float4 presentFragment(VertexOut in [[stage_in]],
                               texture2d<float> desktop [[texture(0)]],
                               texture2d<half> flow [[texture(1)]],
                               constant Uniforms &u [[buffer(0)]]) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float4 state = float4(flow.sample(s, in.uv));
    float alpha = state.z;
    float3 original = desktop.sample(s, in.uv).rgb;
    if (alpha < 0.003) {
        return u.composite > 0.5 ? float4(original, 1.0) : float4(0.0);
    }
    if (u.effectKind > 0.5) {
        float2 texel = 1.0 / float2(flow.get_width(), flow.get_height());
        float dx = u.resolution.x * texel.x;
        float dy = u.resolution.y * texel.y;
        float2 slope = float2(
            clothHeight(flow, s, in.uv + float2(texel.x, 0))
                - clothHeight(flow, s, in.uv - float2(texel.x, 0)),
            clothHeight(flow, s, in.uv + float2(0, texel.y))
                - clothHeight(flow, s, in.uv - float2(0, texel.y))
        ) / float2(2.0 * dx, 2.0 * dy);
        float ballRadius = u.radius * u.ballShape.x;
        float height = state.w + state.x;
        // Bounded lens stretch adds stronger distortion without folding the
        // sampling map over itself on the now much taller, narrower bump.
        float warp = 0.32 * (1.0 - exp(-1.6739764 * u.ballShape.w));
        float stretch = warp / (1.0 + 2.0 * height / ballRadius + 0.25 * length(slope));
        float2 sourceUV = in.uv + slope * ballRadius * stretch / u.resolution;
        float heightFraction = height / (u.radius * u.ballShape.y);
        float blurPoints = u.ballShape.z * smoother(0.015, 0.70, heightFraction);
        float3 cloth = blurredClothSample(desktop, s, sourceUV, blurPoints / u.resolution);
        if (u.reliefStrength > 0.0) {
            // Stationary source-space texture analysis avoids moving/flickering
            // enhancement patches as the ball travels across desktop features.
            float4 detail = localSurfaceDetail(desktop, s, in.uv, ballRadius * 0.12 / u.resolution);
            float textureGain = u.ballSurface.z > 0.5 ? mix(1.0, 0.18, smoother(0.00025, 0.008, detail.w)) : 1.0;
            float luminance = dot(detail.rgb, float3(0.2126, 0.7152, 0.0722));
            float bias = u.ballSurface.z > 0.5 ? mix(0.45, -0.15, smoother(0.12, 0.88, luminance)) : 0.0;
            float3 normal = normalize(float3(-slope, 1.0));
            float3 light = normalize(float3(-0.40, -0.55, 0.82));
            // A soft response retains gradients on steep cloth instead of
            // flattening an entire side into the same gray tone.
            float shape = tanh((dot(normal, light) - light.z) * 0.8 + bias);
            float contact = smoother(0.0, 0.06, heightFraction);
            // Absolute bound: 8% at full strength, 4.8% at the 60% default.
            // White surfaces darken gently; black surfaces gain a soft highlight.
            float tone = shape * u.ballSurface.y * saturate(u.reliefStrength) * textureGain * contact;
            cloth = tone > 0.0 ? mix(cloth, float3(1.0), tone) : cloth * (1.0 + tone);
        }
        if (u.composite > 0.5) {
            return float4(cloth * alpha + original * (1.0 - alpha), 1.0);
        }
        return float4(cloth * alpha, alpha);
    }
    float2 sourceUV = in.uv + state.xy / u.resolution;
    float3 water = surfaceSample(desktop, s, sourceUV);
    float2 q = (in.uv * u.resolution - u.center) / u.radius;
    float r = length(q);
    // Preserve the surface's own hues. Only the eye has depth shading.
    float depth = 1.0 - smoother(0.015, 0.16, r);
    water *= 1.0 - depth * u.vortex.w * u.strength;
    float shimmer = sin(atan2(q.y, q.x) * 3.0 - u.time * 2.4 * u.vortex.x + r * 26.0)
                  * exp(-r * r * 18.0) * 0.012 * u.strength;
    water = saturate(water * (1.0 + shimmer));
    if (u.composite > 0.5) {
        return float4(water * alpha + original * (1.0 - alpha), 1.0);
    }
    // Displacement has already converged to identity before alpha reaches zero.
    return float4(water * alpha, alpha);
}
