#include <metal_stdlib>
using namespace metal;

// Neighbourhood filters. fetch() repeats the nearest edge pixel for positions outside the image.

// Luminance weights (ITU-R BT.601). A macro, so each .metal file can use it without duplicate symbols.
#define kLuma float3(0.299, 0.587, 0.114)

#define GUARD if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;

static inline float4 fetch(texture2d<float, access::read> t, int2 p) {
    int2 last = int2(t.get_width(), t.get_height()) - 1;
    return t.read(uint2(clamp(p, int2(0), last)));
}

// MARK: Filtro gaussiano

struct BlurParams {
    float sigma;
    int   radius;
};

static inline float3 gaussian_at(texture2d<float, access::read> src, int2 c, float sigma, int r) {
    float3 sum = 0;
    float weights = 0;
    float twoSigma2 = 2.0 * sigma * sigma;
    for (int dy = -r; dy <= r; dy++) {
        for (int dx = -r; dx <= r; dx++) {
            float w = exp(-float(dx * dx + dy * dy) / twoSigma2);
            sum += w * fetch(src, c + int2(dx, dy)).rgb;
            weights += w;
        }
    }
    return sum / weights;
}

kernel void gaussian_blur(texture2d<float, access::read>  src    [[texture(0)]],
                          texture2d<float, access::write> dst    [[texture(1)]],
                          constant BlurParams&            params [[buffer(0)]],
                          uint2 gid [[thread_position_in_grid]])
{
    GUARD
    dst.write(float4(gaussian_at(src, int2(gid), params.sigma, params.radius), 1), gid);
}

// MARK: Máscara de nitidez

struct UnsharpParams {
    float sigma;
    int   radius;
    float amount;
};

kernel void unsharp(texture2d<float, access::read>  src    [[texture(0)]],
                    texture2d<float, access::write> dst    [[texture(1)]],
                    constant UnsharpParams&         params [[buffer(0)]],
                    uint2 gid [[thread_position_in_grid]])
{
    GUARD
    float3 f = src.read(gid).rgb;
    float3 blurred = gaussian_at(src, int2(gid), params.sigma, params.radius);
    float3 g = f + params.amount * (f - blurred);
    dst.write(float4(saturate(g), 1), gid);
}

// MARK: Filtros de ordem (mínimo, máximo, mediana)

// The k-th smallest value of one channel in the window, found by binary search on the value:
// the answer is the smallest v (0...255) with at least k pixels <= v. Eight passes, no sorting.
static inline float window_kth(texture2d<float, access::read> src, int2 c, int r, int channel, int k) {
    int lo = 0, hi = 255;
    for (int step = 0; step < 8; step++) {
        int mid = (lo + hi) / 2;
        int count = 0;
        for (int dy = -r; dy <= r; dy++) {
            for (int dx = -r; dx <= r; dx++) {
                int v = int(round(fetch(src, c + int2(dx, dy))[channel] * 255.0));
                count += v <= mid ? 1 : 0;
            }
        }
        if (count >= k) hi = mid; else lo = mid + 1;
    }
    return float(lo) / 255.0;
}

static inline float window_median(texture2d<float, access::read> src, int2 c, int r, int channel) {
    int n = (2 * r + 1) * (2 * r + 1);
    return window_kth(src, c, r, channel, n / 2 + 1);
}

struct OrderParams {
    int radius;
    int mode;       // 0 mínimo, 1 máximo, 2 mediana
    int channels;   // 1 gray, 3 colour
};

kernel void order_statistic(texture2d<float, access::read>  src    [[texture(0)]],
                            texture2d<float, access::write> dst    [[texture(1)]],
                            constant OrderParams&           params [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]])
{
    GUARD
    int r = params.radius;
    int2 c = int2(gid);
    float3 out = 0;
    if (params.mode == 2) {
        for (int ch = 0; ch < params.channels; ch++) out[ch] = window_median(src, c, r, ch);
    } else {
        float3 lowest = 1, highest = 0;
        for (int dy = -r; dy <= r; dy++) {
            for (int dx = -r; dx <= r; dx++) {
                float3 v = fetch(src, c + int2(dx, dy)).rgb;
                lowest = min(lowest, v);
                highest = max(highest, v);
            }
        }
        out = params.mode == 0 ? lowest : highest;
    }
    dst.write(float4(out, 1), gid);
}

// MARK: Mediana adaptativa

struct AdaptiveParams {
    int maxRadius;
    int channels;
};

kernel void adaptive_median(texture2d<float, access::read>  src    [[texture(0)]],
                            texture2d<float, access::write> dst    [[texture(1)]],
                            constant AdaptiveParams&        params [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]])
{
    GUARD
    int2 c = int2(gid);
    float3 center = src.read(gid).rgb;
    float3 out = center;

    for (int ch = 0; ch < params.channels; ch++) {
        float zxy = center[ch];
        float result = zxy;
        bool done = false;
        for (int r = 1; r <= params.maxRadius && !done; r++) {
            float zmin = 1, zmax = 0;
            for (int dy = -r; dy <= r; dy++) {
                for (int dx = -r; dx <= r; dx++) {
                    float v = fetch(src, c + int2(dx, dy))[ch];
                    zmin = min(zmin, v);
                    zmax = max(zmax, v);
                }
            }
            float zmed = window_median(src, c, r, ch);
            if (zmin < zmed && zmed < zmax) {
                // Stage B: the median is not an impulse. Keep the pixel unless it is one.
                result = (zmin < zxy && zxy < zmax) ? zxy : zmed;
                done = true;
            } else {
                // Window too small; grow it. At the largest size, give up with the median.
                result = zmed;
            }
        }
        out[ch] = result;
    }
    dst.write(float4(out, 1), gid);
}

// MARK: Laplaciano

struct LaplacianParams {
    int   radius;
    float gain;
    int   mode;     // 0 show the Laplacian, 1 sharpened image
};

kernel void laplacian(texture2d<float, access::read>  src    [[texture(0)]],
                      texture2d<float, access::write> dst    [[texture(1)]],
                      constant LaplacianParams&       params [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]])
{
    GUARD
    int r = params.radius;
    int2 c = int2(gid);
    float3 f = src.read(gid).rgb;
    float3 sum = 0;
    for (int dy = -r; dy <= r; dy++) {
        for (int dx = -r; dx <= r; dx++) {
            sum += fetch(src, c + int2(dx, dy)).rgb;
        }
    }
    float neighbours = float((2 * r + 1) * (2 * r + 1) - 1);
    // Σ neighbours − (n² − 1)·f, rescaled so every window size matches the 3×3 kernel's strength.
    float3 lap = (sum - f - neighbours * f) * (8.0 / neighbours);
    float3 out = params.mode == 0
        ? 0.5 + 0.5 * params.gain * lap     // zero shows as mid gray
        : f - params.gain * lap;            // centre is negative, so subtract to sharpen
    dst.write(float4(saturate(out), 1), gid);
}

// MARK: Sobel

struct SobelParams {
    int   radius;
    int   mode;     // 0 magnitude, 1 Gx, 2 Gy
    float norm;
    uint  isGray;
};

kernel void sobel(texture2d<float, access::read>  src     [[texture(0)]],
                  texture2d<float, access::write> dst     [[texture(1)]],
                  constant SobelParams&           params  [[buffer(0)]],
                  constant float*                 weights [[buffer(1)]],
                  uint2 gid [[thread_position_in_grid]])
{
    GUARD
    int r = params.radius;
    int size = 2 * r + 1;
    int2 c = int2(gid);
    float gx = 0, gy = 0;
    for (int y = 0; y < size; y++) {
        for (int x = 0; x < size; x++) {
            float4 p = fetch(src, c + int2(x - r, y - r));
            float v = params.isGray ? p.r : dot(p.rgb, kLuma);
            gx += weights[y * size + x] * v;   // Gx
            gy += weights[x * size + y] * v;   // Gy is Gx transposed
        }
    }
    gx /= params.norm;
    gy /= params.norm;
    float out;
    if (params.mode == 0)      out = sqrt(gx * gx + gy * gy);
    else if (params.mode == 1) out = 0.5 + 0.5 * gx;
    else                       out = 0.5 + 0.5 * gy;
    out = saturate(out);
    dst.write(float4(out, out, out, 1), gid);
}
