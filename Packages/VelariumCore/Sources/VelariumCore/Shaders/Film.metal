#include <metal_stdlib>
using namespace metal;

// The film look, built from the course operations:
//   film_grade      tone (exposure, log curve, gamma) and colour (RGB gains, HSV saturation, faded blacks)
//   film_highlights threshold on luminance, the bright areas that glow (halation)
//   blur_h / blur_v Gaussian blur split into a horizontal and a vertical pass (same result, much faster)
//   film_composite  softness (mix with the blur), halation (add the blurred highlights, tinted red),
//                   grain (Gaussian noise, strongest in the midtones)

#define kLuma float3(0.299, 0.587, 0.114)
#define GUARD if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;

static inline float3 rgb_to_hsv(float3 c) {
    float v = max(c.r, max(c.g, c.b));
    float m = min(c.r, min(c.g, c.b));
    float delta = v - m;
    float s = v > 0 ? delta / v : 0;
    float h = 0;
    if (delta > 0) {
        if (v == c.r)      h = (c.g - c.b) / delta;
        else if (v == c.g) h = 2.0 + (c.b - c.r) / delta;
        else               h = 4.0 + (c.r - c.g) / delta;
        h /= 6.0;
        if (h < 0) h += 1.0;
    }
    return float3(h, s, v);
}

static inline float3 hsv_to_rgb(float3 hsv) {
    float h = hsv.x * 6.0, s = hsv.y, v = hsv.z;
    float c = v * s;
    float x = c * (1.0 - fabs(fmod(h, 2.0) - 1.0));
    float3 rgb;
    if (h < 1)      rgb = float3(c, x, 0);
    else if (h < 2) rgb = float3(x, c, 0);
    else if (h < 3) rgb = float3(0, c, x);
    else if (h < 4) rgb = float3(0, x, c);
    else if (h < 5) rgb = float3(x, 0, c);
    else            rgb = float3(c, 0, x);
    return rgb + (v - c);
}

static inline uint pcg(uint v) {
    uint state = v * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

static inline float uniform01(uint2 p, uint seed, uint stream) {
    uint h = pcg(p.x + pcg(p.y + pcg(seed * 8u + stream)));
    return float((h >> 8) + 1u) / 16777218.0;
}

static inline float normal01(uint2 p, uint seed) {
    float u1 = uniform01(p, seed, 0);
    float u2 = uniform01(p, seed, 1);
    return sqrt(-2.0 * log(u1)) * cos(2.0 * M_PI_F * u2);
}

struct GradeParams {
    float exposure;     // stops
    float logMix;       // 0 straight line, 1 full log curve
    float gamma;
    float red;
    float green;
    float blue;
    float saturation;
    float fade;         // how far black is lifted
};

kernel void film_grade(texture2d<float, access::read>  src    [[texture(0)]],
                       texture2d<float, access::write> dst    [[texture(1)]],
                       constant GradeParams&           params [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]])
{
    GUARD
    float3 c = saturate(src.read(gid).rgb * exp2(params.exposure));
    float3 logCurve = log(1.0 + 255.0 * c) / log(256.0);
    c = mix(c, logCurve, params.logMix);
    c = pow(c, float3(params.gamma));
    c = saturate(c * float3(params.red, params.green, params.blue));
    float3 hsv = rgb_to_hsv(c);
    hsv.y = saturate(hsv.y * params.saturation);
    c = hsv_to_rgb(hsv);
    c = params.fade + (1.0 - params.fade) * c;
    dst.write(float4(c, 1), gid);
}

struct HighlightParams {
    float threshold;
};

kernel void film_highlights(texture2d<float, access::read>  src    [[texture(0)]],
                            texture2d<float, access::write> dst    [[texture(1)]],
                            constant HighlightParams&       params [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]])
{
    GUARD
    float l = dot(src.read(gid).rgb, kLuma);
    float h = saturate((l - params.threshold) / max(1.0 - params.threshold, 1e-3));
    dst.write(float4(h, h, h, 1), gid);
}

struct Blur1DParams {
    float sigma;
    int   radius;
};

kernel void blur_h(texture2d<float, access::read>  src    [[texture(0)]],
                   texture2d<float, access::write> dst    [[texture(1)]],
                   constant Blur1DParams&          params [[buffer(0)]],
                   uint2 gid [[thread_position_in_grid]])
{
    GUARD
    int last = int(src.get_width()) - 1;
    float3 sum = 0;
    float weights = 0;
    float twoSigma2 = 2.0 * params.sigma * params.sigma;
    for (int d = -params.radius; d <= params.radius; d++) {
        float w = exp(-float(d * d) / twoSigma2);
        sum += w * src.read(uint2(clamp(int(gid.x) + d, 0, last), gid.y)).rgb;
        weights += w;
    }
    dst.write(float4(sum / weights, 1), gid);
}

kernel void blur_v(texture2d<float, access::read>  src    [[texture(0)]],
                   texture2d<float, access::write> dst    [[texture(1)]],
                   constant Blur1DParams&          params [[buffer(0)]],
                   uint2 gid [[thread_position_in_grid]])
{
    GUARD
    int last = int(src.get_height()) - 1;
    float3 sum = 0;
    float weights = 0;
    float twoSigma2 = 2.0 * params.sigma * params.sigma;
    for (int d = -params.radius; d <= params.radius; d++) {
        float w = exp(-float(d * d) / twoSigma2);
        sum += w * src.read(uint2(gid.x, clamp(int(gid.y) + d, 0, last))).rgb;
        weights += w;
    }
    dst.write(float4(sum / weights, 1), gid);
}

struct CompositeParams {
    float softness;
    float halation;
    float haloR;
    float haloG;
    float haloB;
    float grain;
    uint  seed;
};

kernel void film_composite(texture2d<float, access::read>  graded [[texture(0)]],
                           texture2d<float, access::read>  soft   [[texture(1)]],
                           texture2d<float, access::read>  halo   [[texture(2)]],
                           texture2d<float, access::write> dst    [[texture(3)]],
                           constant CompositeParams&       params [[buffer(0)]],
                           uint2 gid [[thread_position_in_grid]])
{
    GUARD
    float3 c = mix(graded.read(gid).rgb, soft.read(gid).rgb, params.softness);
    // Screen blend: light adds up without clipping as hard as a plain sum.
    float3 glow = halo.read(gid).r * params.halation * float3(params.haloR, params.haloG, params.haloB);
    c = 1.0 - (1.0 - c) * (1.0 - saturate(glow));
    float l = dot(c, kLuma);
    float midtones = 0.4 + 2.4 * l * (1.0 - l);
    c += params.grain * midtones * normal01(gid, params.seed);
    dst.write(float4(saturate(c), 1), gid);
}
