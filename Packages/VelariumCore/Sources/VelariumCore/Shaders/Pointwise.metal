#include <metal_stdlib>
using namespace metal;

// Point operations: each output pixel depends only on the same input pixel.
// Textures read as float4 in 0...1. A gray (r8Unorm) texture has its value in .r,
// and writing float4 to it keeps only .r, so the same kernel works for gray and RGB.

constant float3 kLuma = float3(0.299, 0.587, 0.114);

struct ThresholdParams {
    float threshold;   // 0...1 (T / 255)
    uint  isGray;      // 1 for a one-channel image, else 0
};

kernel void threshold(texture2d<float, access::read>  src    [[texture(0)]],
                      texture2d<float, access::write> dst    [[texture(1)]],
                      constant ThresholdParams&       params [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= src.get_width() || gid.y >= src.get_height()) return;
    float4 p = src.read(gid);
    float value = params.isGray ? p.r : dot(p.rgb, kLuma);
    float s = value >= params.threshold ? 1.0 : 0.0;
    dst.write(float4(s, s, s, 1), gid);
}

struct GammaParams {
    float gamma;
    float c;
};

kernel void gamma(texture2d<float, access::read>  src    [[texture(0)]],
                  texture2d<float, access::write> dst    [[texture(1)]],
                  constant GammaParams&           params [[buffer(0)]],
                  uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= src.get_width() || gid.y >= src.get_height()) return;
    float4 p = src.read(gid);
    float3 s = saturate(params.c * pow(p.rgb, float3(params.gamma)));
    dst.write(float4(s, 1), gid);
}
