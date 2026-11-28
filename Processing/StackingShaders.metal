#include <metal_stdlib>
using namespace metal;

struct CalibrationParams {
    uint hasDarkFrame;
    uint removeHotPixels;
    float hotPixelThreshold;
};

struct AccumulateParams {
    uint frameIndex;
    float sigmaThreshold;
    float cometDecay;
};

struct FinalizeParams {
    uint mode; // 0=mean/welford/hdr, 1=direct(lighten/median)
    float sharpenAmount;
    float noiseReductionAmount;
    float contrastBoost;
    float dehazeAmount;
};

static inline float rgbLuma(float3 c) {
    return dot(c, float3(0.2126f, 0.7152f, 0.0722f));
}

/// 1. Dark frame subtraction + isolated hot-pixel suppression into a clean float working frame.
kernel void calibrateFrameKernel(
    texture2d<float, access::read> rawFrame [[texture(0)]],
    texture2d<float, access::read> darkFrame [[texture(1)]],
    texture2d<float, access::write> outFrame [[texture(2)]],
    constant CalibrationParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = outFrame.get_width();
    uint h = outFrame.get_height();
    if (gid.x >= w || gid.y >= h) { return; }

    float4 px = rawFrame.read(gid);
    if (params.hasDarkFrame != 0) {
        float4 dark = darkFrame.read(gid);
        px.rgb = max(float3(0.0f), px.rgb - dark.rgb);
    }

    if (params.removeHotPixels != 0 && gid.x >= 1 && gid.y >= 1 && gid.x + 1 < w && gid.y + 1 < h) {
        float3 n0 = rawFrame.read(uint2(gid.x - 1, gid.y)).rgb;
        float3 n1 = rawFrame.read(uint2(gid.x + 1, gid.y)).rgb;
        float3 n2 = rawFrame.read(uint2(gid.x, gid.y - 1)).rgb;
        float3 n3 = rawFrame.read(uint2(gid.x, gid.y + 1)).rgb;
        if (params.hasDarkFrame != 0) {
            n0 = max(float3(0.0f), n0 - darkFrame.read(uint2(gid.x - 1, gid.y)).rgb);
            n1 = max(float3(0.0f), n1 - darkFrame.read(uint2(gid.x + 1, gid.y)).rgb);
            n2 = max(float3(0.0f), n2 - darkFrame.read(uint2(gid.x, gid.y - 1)).rgb);
            n3 = max(float3(0.0f), n3 - darkFrame.read(uint2(gid.x, gid.y + 1)).rgb);
        }
        float3 neighborAvg = 0.25f * (n0 + n1 + n2 + n3);
        float3 neighborMax = max(max(n0, n1), max(n2, n3));
        // Replace isolated single-pixel spike that vastly exceeds all 4 cardinal neighbors
        float spike = rgbLuma(px.rgb) - rgbLuma(neighborMax);
        if (spike > params.hotPixelThreshold) {
            px.rgb = neighborAvg;
        }
    }

    outFrame.write(float4(px.rgb, 1.0f), gid);
}

/// 2. Running Mean Accumulator: sumTex += frame, countTex += 1 (O(1) memory).
kernel void accumulateMeanKernel(
    texture2d<float, access::read> frameTex [[texture(0)]],
    texture2d<float, access::read_write> sumTex [[texture(1)]],
    texture2d<float, access::read_write> weightTex [[texture(2)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= sumTex.get_width() || gid.y >= sumTex.get_height()) { return; }
    float4 incoming = frameTex.read(gid);
    float4 sum = sumTex.read(gid) + float4(incoming.rgb, 0.0f);
    float4 w = weightTex.read(gid) + float4(1.0f, 0.0f, 0.0f, 0.0f);
    sumTex.write(sum, gid);
    weightTex.write(w, gid);
}

/// 3. Streaming Welford Sigma-Clipped Mean Accumulator (rejects satellites/planes in O(1) VRAM).
///    sumTex.rgb = accepted running sum; sumTex.a = accepted count
///    statTex.rgb = running Welford mean; statTex.a = running Welford M2 (luma variance sum)
kernel void accumulateSigmaClippedKernel(
    texture2d<float, access::read> frameTex [[texture(0)]],
    texture2d<float, access::read_write> sumTex [[texture(1)]],
    texture2d<float, access::read_write> statTex [[texture(2)]],
    constant AccumulateParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= sumTex.get_width() || gid.y >= sumTex.get_height()) { return; }

    float3 x = frameTex.read(gid).rgb;
    float4 acc = sumTex.read(gid);
    float4 stat = statTex.read(gid);

    float n = acc.a;
    if (n < 0.5f) {
        sumTex.write(float4(x, 1.0f), gid);
        statTex.write(float4(x, 0.0f), gid);
        return;
    }

    float3 mean = stat.rgb;
    float m2 = stat.a;
    float xLuma = rgbLuma(x);
    float meanLuma = rgbLuma(mean);
    float diffLuma = xLuma - meanLuma;

    bool accept = true;
    if (n >= 4.0f) {
        float variance = m2 / max(1.0f, n - 1.0f);
        float sigma = max(0.015f, sqrt(max(0.0f, variance)));
        if (fabs(diffLuma) > params.sigmaThreshold * sigma) {
            accept = false;
        }
    }

    if (accept) {
        float newN = n + 1.0f;
        float3 delta = x - mean;
        float3 newMean = mean + delta / newN;
        float newDiffLuma = xLuma - rgbLuma(newMean);
        float newM2 = m2 + diffLuma * newDiffLuma;

        sumTex.write(float4(acc.rgb + x, newN), gid);
        statTex.write(float4(newMean, newM2), gid);
    }
}

/// 4. Streaming Online Median Accumulator (Robbins-Monro stochastic approximation, O(1) VRAM).
kernel void accumulateOnlineMedianKernel(
    texture2d<float, access::read> frameTex [[texture(0)]],
    texture2d<float, access::read_write> estTex [[texture(1)]],
    constant AccumulateParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= estTex.get_width() || gid.y >= estTex.get_height()) { return; }
    float3 x = frameTex.read(gid).rgb;
    if (params.frameIndex == 0) {
        estTex.write(float4(x, 1.0f), gid);
        return;
    }
    float3 current = estTex.read(gid).rgb;
    float step = 0.25f / sqrt(float(params.frameIndex) + 1.0f);
    float3 dir = clamp((x - current) * 16.0f, -1.0f, 1.0f);
    float3 updated = clamp(current + step * dir, 0.0f, 1.0f);
    estTex.write(float4(updated, 1.0f), gid);
}

/// 5. Max / Lighten Accumulator (Star Trails, Fireworks, Light Painting & optional Comet decay).
kernel void accumulateLightenKernel(
    texture2d<float, access::read> frameTex [[texture(0)]],
    texture2d<float, access::read_write> accumTex [[texture(1)]],
    constant AccumulateParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= accumTex.get_width() || gid.y >= accumTex.get_height()) { return; }
    float3 x = frameTex.read(gid).rgb;
    if (params.frameIndex == 0) {
        accumTex.write(float4(x, 1.0f), gid);
        return;
    }
    float3 prev = accumTex.read(gid).rgb * params.cometDecay;
    accumTex.write(float4(max(prev, x), 1.0f), gid);
}

/// 6. Mertens-style Exposure Fusion Accumulator for HDR brackets.
kernel void accumulateExposureFusionKernel(
    texture2d<float, access::read> frameTex [[texture(0)]],
    texture2d<float, access::read_write> weightedSumTex [[texture(1)]],
    texture2d<float, access::read_write> weightSumTex [[texture(2)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = weightedSumTex.get_width();
    uint h = weightedSumTex.get_height();
    if (gid.x >= w || gid.y >= h) { return; }

    float3 rgb = frameTex.read(gid).rgb;
    float y = rgbLuma(rgb);

    // Well-exposedness Gaussian centered at mid-gray 0.5
    float d = y - 0.5f;
    float exposedness = exp(-0.5f * (d * d) / (0.22f * 0.22f));

    // Saturation weight
    float meanC = (rgb.r + rgb.g + rgb.b) / 3.0f;
    float sat = sqrt(((rgb.r - meanC) * (rgb.r - meanC)
                    + (rgb.g - meanC) * (rgb.g - meanC)
                    + (rgb.b - meanC) * (rgb.b - meanC)) / 3.0f);

    // Local contrast weight via 4-neighbor Laplacian
    float contrast = 0.05f;
    if (gid.x >= 1 && gid.y >= 1 && gid.x + 1 < w && gid.y + 1 < h) {
        float l0 = rgbLuma(frameTex.read(uint2(gid.x - 1, gid.y)).rgb);
        float l1 = rgbLuma(frameTex.read(uint2(gid.x + 1, gid.y)).rgb);
        float l2 = rgbLuma(frameTex.read(uint2(gid.x, gid.y - 1)).rgb);
        float l3 = rgbLuma(frameTex.read(uint2(gid.x, gid.y + 1)).rgb);
        contrast = fabs(4.0f * y - (l0 + l1 + l2 + l3)) + 0.05f;
    }

    float weight = max(0.0001f, exposedness * (0.2f + sat) * (0.3f + contrast));

    float4 prevSum = weightedSumTex.read(gid);
    float4 prevW = weightSumTex.read(gid);
    weightedSumTex.write(float4(prevSum.rgb + rgb * weight, prevSum.a + weight), gid);
    weightSumTex.write(float4(prevW.r + weight, 0.0f, 0.0f, 1.0f), gid);
}

static inline float3 sampleNormalized(
    texture2d<float, access::read> accumTex,
    texture2d<float, access::read> weightTex,
    uint mode,
    uint2 p
) {
    float4 a = accumTex.read(p);
    if (mode == 1) {
        return clamp(a.rgb, 0.0f, 1.0f);
    }
    float denom = (a.a > 0.5f) ? a.a : max(1.0f, weightTex.read(p).r);
    return clamp(a.rgb / max(0.0001f, denom), 0.0f, 1.0f);
}

/// 7. Finalize + Edge-Preserving Noise Reduction + Unsharp Detail + Dehaze/Contrast into 16-bit output.
kernel void finalizeStackKernel(
    texture2d<float, access::read> accumTex [[texture(0)]],
    texture2d<float, access::read> weightTex [[texture(1)]],
    texture2d<float, access::write> outTex [[texture(2)]],
    constant FinalizeParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = outTex.get_width();
    uint h = outTex.get_height();
    if (gid.x >= w || gid.y >= h) { return; }

    float3 center = sampleNormalized(accumTex, weightTex, params.mode, gid);
    float3 result = center;

    if (gid.x >= 1 && gid.y >= 1 && gid.x + 1 < w && gid.y + 1 < h) {
        float3 n0 = sampleNormalized(accumTex, weightTex, params.mode, uint2(gid.x - 1, gid.y));
        float3 n1 = sampleNormalized(accumTex, weightTex, params.mode, uint2(gid.x + 1, gid.y));
        float3 n2 = sampleNormalized(accumTex, weightTex, params.mode, uint2(gid.x, gid.y - 1));
        float3 n3 = sampleNormalized(accumTex, weightTex, params.mode, uint2(gid.x, gid.y + 1));

        // Edge-preserving bilateral noise reduction
        if (params.noiseReductionAmount > 0.001f) {
            float3 sum = center;
            float wSum = 1.0f;
            float sigmaR = 0.06f + 0.08f * params.noiseReductionAmount;
            float3 neighbors[4] = { n0, n1, n2, n3 };
            for (int i = 0; i < 4; i++) {
                float3 diff = neighbors[i] - center;
                float dist2 = dot(diff, diff);
                float bw = exp(-dist2 / (2.0f * sigmaR * sigmaR)) * params.noiseReductionAmount;
                sum += neighbors[i] * bw;
                wSum += bw;
            }
            result = sum / wSum;
        }

        // Unsharp mask detail boost (ideal for lunar craters & Milky Way dust lanes)
        if (params.sharpenAmount > 0.001f) {
            float3 blur = 0.25f * (n0 + n1 + n2 + n3);
            result = clamp(result + params.sharpenAmount * (result - blur), 0.0f, 1.0f);
        }
    }

    // Dehaze / sky micro-contrast
    if (params.dehazeAmount > 0.001f) {
        float darkChannel = min(result.r, min(result.g, result.b));
        float hazeLift = params.dehazeAmount * 0.22f * darkChannel;
        result = clamp((result - hazeLift) / max(0.25f, 1.0f - params.dehazeAmount * 0.22f), 0.0f, 1.0f);
    }

    // Gentle S-curve contrast boost
    if (params.contrastBoost > 0.001f) {
        float3 sCurve = result * result * (3.0f - 2.0f * result);
        result = clamp(mix(result, sCurve, clamp(params.contrastBoost, 0.0f, 0.85f)), 0.0f, 1.0f);
    }

    outTex.write(float4(result, 1.0f), gid);
}
