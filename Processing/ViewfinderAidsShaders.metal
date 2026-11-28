#include <metal_stdlib>
using namespace metal;

struct ViewfinderAidsParams {
    uint enablePeaking;
    uint enableZebras;
    uint redNightMode;
    float peakingThreshold;
    float zebraThreshold;
    float phase;
};

static inline float luma(float3 rgb) {
    return dot(rgb, float3(0.2126f, 0.7152f, 0.0722f));
}

/// Computes real-time GPU Focus Peaking (Sobel gradient) and diagonal Zebra Stripes
/// into a transparent RGBA overlay texture composited over the live viewfinder.
kernel void viewfinderAidsKernel(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant ViewfinderAidsParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint outW = outputTex.get_width();
    uint outH = outputTex.get_height();
    if (gid.x >= outW || gid.y >= outH) {
        return;
    }

    uint inW = inputTex.get_width();
    uint inH = inputTex.get_height();

    // Map output pixel coordinate to input texture coordinate
    uint sx = min(inW - 1, (gid.x * inW) / max(1u, outW));
    uint sy = min(inH - 1, (gid.y * inH) / max(1u, outH));

    float4 center = inputTex.read(uint2(sx, sy));
    float centerLuma = luma(center.rgb);
    float4 overlay = float4(0.0f, 0.0f, 0.0f, 0.0f);

    // 1. Zebra stripes for clipped highlights
    if (params.enableZebras != 0 && centerLuma >= params.zebraThreshold) {
        float diag = fmod(float(gid.x + gid.y) + params.phase, 10.0f);
        if (diag < 4.5f) {
            if (params.redNightMode != 0) {
                overlay = float4(0.95f, 0.12f, 0.12f, 0.72f);
            } else {
                overlay = float4(1.0f, 0.32f, 0.16f, 0.68f);
            }
        }
    }

    // 2. Focus peaking via 3x3 Sobel edge magnitude
    if (params.enablePeaking != 0 && sx >= 1 && sy >= 1 && sx + 1 < inW && sy + 1 < inH) {
        float tl = luma(inputTex.read(uint2(sx - 1, sy - 1)).rgb);
        float tc = luma(inputTex.read(uint2(sx,     sy - 1)).rgb);
        float tr = luma(inputTex.read(uint2(sx + 1, sy - 1)).rgb);
        float ml = luma(inputTex.read(uint2(sx - 1, sy    )).rgb);
        float mr = luma(inputTex.read(uint2(sx + 1, sy    )).rgb);
        float bl = luma(inputTex.read(uint2(sx - 1, sy + 1)).rgb);
        float bc = luma(inputTex.read(uint2(sx,     sy + 1)).rgb);
        float br = luma(inputTex.read(uint2(sx + 1, sy + 1)).rgb);

        float gx = -tl - 2.0f * ml - bl + tr + 2.0f * mr + br;
        float gy = -tl - 2.0f * tc - tr + bl + 2.0f * bc + br;
        float mag = sqrt(gx * gx + gy * gy);

        if (mag > params.peakingThreshold) {
            float strength = clamp((mag - params.peakingThreshold) * 2.2f, 0.35f, 0.92f);
            if (params.redNightMode != 0) {
                overlay = float4(1.0f, 0.10f, 0.10f, strength);
            } else {
                overlay = float4(0.15f, 0.98f, 0.62f, strength);
            }
        }
    }

    outputTex.write(overlay, gid);
}
