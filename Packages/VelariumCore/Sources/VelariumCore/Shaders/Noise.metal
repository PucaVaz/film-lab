#include <metal_stdlib>
using namespace metal;

#define GUARD if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;

// PCG hash: turns any integer into a well-mixed 32-bit number.
static inline uint pcg(uint v) {
    uint state = v * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

// A uniform random number strictly between 0 and 1 for this pixel, seed and stream.
static inline float uniform01(uint2 p, uint seed, uint stream) {
    uint h = pcg(p.x + pcg(p.y + pcg(seed * 8u + stream)));
    return float((h >> 8) + 1u) / 16777218.0;
}

// Box–Muller: two uniform numbers give one normally distributed number (mean 0, deviation 1).
static inline float normal01(uint2 p, uint seed, uint stream) {
    float u1 = uniform01(p, seed, stream * 2u);
    float u2 = uniform01(p, seed, stream * 2u + 1u);
    return sqrt(-2.0 * log(u1)) * cos(2.0 * M_PI_F * u2);
}

// MARK: Ruído gaussiano

struct GaussianNoiseParams {
    float mean;
    float sigma;
    uint  seed;
};

kernel void gaussian_noise(texture2d<float, access::read>  src    [[texture(0)]],
                           texture2d<float, access::write> dst    [[texture(1)]],
                           constant GaussianNoiseParams&   params [[buffer(0)]],
                           uint2 gid [[thread_position_in_grid]])
{
    GUARD
    float3 f = src.read(gid).rgb;
    float3 n = float3(normal01(gid, params.seed, 0), normal01(gid, params.seed, 1), normal01(gid, params.seed, 2));
    dst.write(float4(saturate(f + params.mean + params.sigma * n), 1), gid);
}

// MARK: Ruído sal e pimenta

struct SaltPepperParams {
    float salt;
    float pepper;
    uint  seed;
};

kernel void salt_pepper(texture2d<float, access::read>  src    [[texture(0)]],
                        texture2d<float, access::write> dst    [[texture(1)]],
                        constant SaltPepperParams&      params [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]])
{
    GUARD
    float u = uniform01(gid, params.seed, 7);
    float4 p = src.read(gid);
    float3 out = p.rgb;
    if (u < params.pepper) out = float3(0);
    else if (u < params.pepper + params.salt) out = float3(1);
    dst.write(float4(out, 1), gid);
}
