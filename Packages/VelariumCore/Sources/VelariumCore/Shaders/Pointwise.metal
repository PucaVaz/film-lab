#include <metal_stdlib>
using namespace metal;

// Point operations: each output pixel depends only on the same input pixel.
// Textures read as float4 in 0...1. A gray (r8Unorm) texture has its value in .r,
// and writing float4 to it keeps only .r, so the same kernel works for gray and RGB.

// Luminance weights (ITU-R BT.601). A macro, so each .metal file can use it without duplicate symbols.
#define kLuma float3(0.299, 0.587, 0.114)

#define GUARD if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;

// MARK: Limiarização

struct ThresholdParams {
    float threshold;   // 0...1 (T / 255)
    uint  isGray;      // 1 for a one-channel image, else 0
};

kernel void threshold(texture2d<float, access::read>  src    [[texture(0)]],
                      texture2d<float, access::write> dst    [[texture(1)]],
                      constant ThresholdParams&       params [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]])
{
    GUARD
    float4 p = src.read(gid);
    float value = params.isGray ? p.r : dot(p.rgb, kLuma);
    float s = value >= params.threshold ? 1.0 : 0.0;
    dst.write(float4(s, s, s, 1), gid);
}

// MARK: Transformação logarítmica

struct LogParams {
    float c;
};

kernel void log_transform(texture2d<float, access::read>  src    [[texture(0)]],
                          texture2d<float, access::write> dst    [[texture(1)]],
                          constant LogParams&             params [[buffer(0)]],
                          uint2 gid [[thread_position_in_grid]])
{
    GUARD
    float3 r = src.read(gid).rgb * 255.0;
    // s = c · log(1 + r), scaled so that c = 1 sends 255 to 255.
    float3 s = params.c * log(1.0 + r) / log(256.0);
    dst.write(float4(saturate(s), 1), gid);
}

// MARK: Transformação de potência

struct GammaParams {
    float gamma;
    float c;
};

kernel void gamma(texture2d<float, access::read>  src    [[texture(0)]],
                  texture2d<float, access::write> dst    [[texture(1)]],
                  constant GammaParams&           params [[buffer(0)]],
                  uint2 gid [[thread_position_in_grid]])
{
    GUARD
    float4 p = src.read(gid);
    float3 s = saturate(params.c * pow(p.rgb, float3(params.gamma)));
    dst.write(float4(s, 1), gid);
}

// MARK: Fatiamento de intensidade

struct SlicingParams {
    float low;
    float high;
    uint  keepOutside;
    uint  isGray;
};

kernel void slicing(texture2d<float, access::read>  src    [[texture(0)]],
                    texture2d<float, access::write> dst    [[texture(1)]],
                    constant SlicingParams&         params [[buffer(0)]],
                    uint2 gid [[thread_position_in_grid]])
{
    GUARD
    float4 p = src.read(gid);
    float value = params.isGray ? p.r : dot(p.rgb, kLuma);
    bool inside = value >= params.low && value <= params.high;
    float3 s = inside ? float3(1) : (params.keepOutside ? p.rgb : float3(0));
    dst.write(float4(s, 1), gid);
}

// MARK: Separar canais

struct SplitParams {
    uint channel;
};

kernel void split_rgb(texture2d<float, access::read>  src    [[texture(0)]],
                      texture2d<float, access::write> dst    [[texture(1)]],
                      constant SplitParams&           params [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]])
{
    GUARD
    float v = src.read(gid)[min(params.channel, 2u)];
    dst.write(float4(v, v, v, 1), gid);
}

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
    return float3(h, s, v);   // all three in 0...1 (h = degrees / 360)
}

kernel void split_hsv(texture2d<float, access::read>  src    [[texture(0)]],
                      texture2d<float, access::write> dst    [[texture(1)]],
                      constant SplitParams&           params [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]])
{
    GUARD
    float v = rgb_to_hsv(src.read(gid).rgb)[min(params.channel, 2u)];
    dst.write(float4(v, v, v, 1), gid);
}

// MARK: Resample (thumbnails and camera display, not a course operation)

struct ResampleParams {
    int dstOriginX;
    int dstOriginY;
    int dstWidth;     // size of the region to fill in dst
    int dstHeight;
    int mirror;       // 1 flips left and right (front camera)
    int fill;         // 1 crops to fill the region, 0 scales to fit it exactly
};

kernel void resample(texture2d<float, access::sample> src    [[texture(0)]],
                     texture2d<float, access::write>  dst    [[texture(1)]],
                     constant ResampleParams&         params [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]])
{
    if (int(gid.x) >= params.dstWidth || int(gid.y) >= params.dstHeight) return;
    uint2 out = uint2(int2(gid) + int2(params.dstOriginX, params.dstOriginY));
    if (out.x >= dst.get_width() || out.y >= dst.get_height()) return;

    constexpr sampler linear(filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(params.dstWidth, params.dstHeight);
    if (params.fill) {
        float srcAspect = float(src.get_width()) / float(src.get_height());
        float dstAspect = float(params.dstWidth) / float(params.dstHeight);
        if (srcAspect > dstAspect) {
            float visible = dstAspect / srcAspect;
            uv.x = 0.5 + (uv.x - 0.5) * visible;
        } else {
            float visible = srcAspect / dstAspect;
            uv.y = 0.5 + (uv.y - 0.5) * visible;
        }
    }
    if (params.mirror) uv.x = 1.0 - uv.x;
    dst.write(src.sample(linear, uv), out);
}
