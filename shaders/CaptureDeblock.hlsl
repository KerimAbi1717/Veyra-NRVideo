// SPDX-License-Identifier: GPL-3.0-only
// Compression clean-up for MJPEG capture (default off, one dispatch).
//
// A USB 2.0 capture card sends each picture as a JPEG. Its 8x8 blocks leave small
// steps at block borders and ringing in flat areas, and a neural or sharpening
// stage behind it treats both as detail. This pass runs on the decoded planes,
// before the colour conversion, where the block grid is still exact and one unit
// is one JPEG code value:
//   1. a block-border step that is small, and larger than the gradients on both
//      sides of it, becomes a ramp over the block half on each side;
//   2. a 5x5 bilateral mean with a range of about two code values removes ringing
//      and noise. The range grows with the local contrast, as JPEG ringing does, so
//      the surround of bright text is cleaned and its edge is not. Fainter coherent
//      structure (hair, thin lines) is excluded by its structure tensor, and the
//      whole change is limited.
// It reads one picture only: no history, so nothing to reset and nothing that can
// smear. scripts/acceptance/capture-deblock-model.py is the reference model.
Texture2D<float> Luma : register(t0);     // R8_UNORM
Texture2D<float2> Chroma : register(t1);  // R8G8_UNORM, half size per axis
RWTexture2D<unorm float> OutLuma : register(u0);     // R16_UNORM keeps the fractions
RWTexture2D<unorm float2> OutChroma : register(u1);  // R16G16_UNORM
cbuffer Params : register(b0) {
    uint2 Extent;       // luma
    uint2 ChromaExtent;
    float Strength;     // 0..1; the host skips the pass at 0
};

static const float MaxChange = 6.0;           // code values, plus ContrastChange * contrast
static const float ContrastChange = 0.06;
static const float ContrastRange = 0.10, MaxLumaRange = 14.0;
static const float StrongEdgeLow = 30.0, StrongEdgeHigh = 80.0;
static const float SeamGain = 0.7;
static const float LumaSeamLimit = 9.0, ChromaSeamLimit = 8.0;
static const float LumaRange = 2.2, ChromaRange = 2.5;
static const float Spatial[3] = {1.0, 0.61, 0.135};

// Raw samples cover the group plus 3, deblocked samples the group plus 2 (luma)
// or 1 (chroma). The group origin is a multiple of the block size, so every
// block border a needed sample belongs to lies inside the raw tile.
groupshared float rawLuma[22 * 22];
groupshared float cleanLuma[20 * 20];
groupshared float2 rawChroma[14 * 14];
groupshared float2 cleanChroma[10 * 10];

// Correction for a sample `side` steps from a border; p2 p1 p0 | q0 q1 q2.
float2 SeamStep(float2 p2, float2 p1, float2 p0, float2 q0, float2 q1, float2 q2, float limit) {
    const float2 raw = q0 - p0;
    const float2 beyond = raw - 0.5 * ((p0 - p1) + (q1 - q0));
    const float2 size = min(abs(raw), abs(beyond));
    const float2 activity = max(max(abs(p0 - p1), abs(p1 - p2)), max(abs(q0 - q1), abs(q1 - q2)));
    const float2 gate = SeamGain * (1.0 - smoothstep(0.5 * limit, limit, size)) *
                        (1.0 - smoothstep(0.5, 1.25, activity / (size + 0.5)));
    // Step and extrapolated step must agree in direction.
    return select(raw * beyond > 0.0, sign(raw) * size * gate, (float2)0.0);
}

// Distance to the nearest border and its position. The ramp spans half a block.
bool SeamOf(int at, int block, int extent, out int border, out float weight) {
    const int inside = at % block;
    const int reach = block / 2;
    const bool after = inside < reach;
    border = after ? at - inside : at - inside + block;
    const int steps = after ? inside : block - 1 - inside;
    weight = (float(reach - steps) - 0.5) / float(block);
    if (after) weight = -weight;
    return border >= block && border + 2 < extent;
}

float LumaSeam(int index, int stride) {
    return SeamStep(rawLuma[index - 3 * stride], rawLuma[index - 2 * stride], rawLuma[index - stride],
                    rawLuma[index], rawLuma[index + stride], rawLuma[index + 2 * stride], LumaSeamLimit).x;
}
float2 ChromaSeam(int index, int stride) {
    return SeamStep(rawChroma[index - 3 * stride], rawChroma[index - 2 * stride], rawChroma[index - stride],
                    rawChroma[index], rawChroma[index + stride], rawChroma[index + 2 * stride], ChromaSeamLimit);
}

[numthreads(16, 16, 1)]
void main(uint3 group : SV_GroupID, uint3 local : SV_GroupThreadID, uint lane : SV_GroupIndex) {
    const int2 origin = int2(group.xy) * 16;
    const int2 chromaOrigin = int2(group.xy) * 8;
    const int2 last = int2(Extent) - 1;
    const int2 chromaLast = int2(ChromaExtent) - 1;
    uint i;
    for (i = lane; i < 22 * 22; i += 256)
        rawLuma[i] = Luma.Load(int3(clamp(origin + int2(i % 22, i / 22) - 3, 0, last), 0)) * 255.0;
    if (lane < 14 * 14)
        rawChroma[lane] = Chroma.Load(int3(clamp(chromaOrigin + int2(lane % 14, lane / 14) - 3, 0, chromaLast), 0)) * 255.0;
    GroupMemoryBarrierWithGroupSync();

    for (i = lane; i < 20 * 20; i += 256) {
        // Samples outside the picture repeat the edge sample.
        const int2 at = clamp(origin + int2(i % 20, i / 20) - 2, 0, last);
        const int2 tile = at - origin + 3;
        float value = rawLuma[tile.y * 22 + tile.x];
        int border; float weight;
        if (SeamOf(at.x, 8, int(Extent.x), border, weight))
            value += weight * LumaSeam(tile.y * 22 + border - origin.x + 3, 1);
        if (SeamOf(at.y, 8, int(Extent.y), border, weight))
            value += weight * LumaSeam((border - origin.y + 3) * 22 + tile.x, 22);
        cleanLuma[i] = value;
    }
    if (lane < 10 * 10) {
        const int2 at = clamp(chromaOrigin + int2(lane % 10, lane / 10) - 1, 0, chromaLast);
        const int2 tile = at - chromaOrigin + 3;
        float2 value = rawChroma[tile.y * 14 + tile.x];
        int border; float weight;
        if (SeamOf(at.x, 8, int(ChromaExtent.x), border, weight))
            value += weight * ChromaSeam(tile.y * 14 + border - chromaOrigin.x + 3, 1);
        // 4:2:2 JPEG rows were averaged in pairs: its blocks are 4 rows high here.
        if (SeamOf(at.y, 4, int(ChromaExtent.y), border, weight))
            value += weight * ChromaSeam((border - chromaOrigin.y + 3) * 14 + tile.x, 14);
        cleanChroma[lane] = value;
    }
    GroupMemoryBarrierWithGroupSync();

    const int2 p = origin + int2(local.xy);
    if (all(p <= last)) {
        const int middle = (int(local.y) + 2) * 20 + int(local.x) + 2;
        const float center = cleanLuma[middle];
        float low = center, high = center;
        [unroll] for (int r = -2; r <= 2; ++r)
            [unroll] for (int s = -2; s <= 2; ++s) {
                const float value = cleanLuma[middle + r * 20 + s];
                low = min(low, value);
                high = max(high, value);
            }
        const float contrast = high - low;
        const float rangeScale = rcp(min(LumaRange + ContrastRange * max(contrast - 10.0, 0.0), MaxLumaRange));
        float sum = 0.0, weights = 0.0;
        [unroll] for (int y = -2; y <= 2; ++y)
            [unroll] for (int x = -2; x <= 2; ++x) {
                const float delta = cleanLuma[middle + y * 20 + x] - center;
                const float range = delta * rangeScale;
                const float w = Spatial[abs(x)] * Spatial[abs(y)] * exp2(-0.72 * range * range);
                sum += w * delta;
                weights += w;
            }
        float3 tensor = 0.0; // xx, yy, xy
        [unroll] for (int v = -1; v <= 1; ++v)
            [unroll] for (int u = -1; u <= 1; ++u) {
                const int at = middle + v * 20 + u;
                const float2 g = 0.5 * float2(cleanLuma[at + 1] - cleanLuma[at - 1], cleanLuma[at + 20] - cleanLuma[at - 20]);
                tensor += float3(g * g, g.x * g.y);
            }
        tensor /= 9.0;
        const float energy = tensor.x + tensor.y;
        const float difference = tensor.x - tensor.y;
        const float coherence = sqrt(difference * difference + 4.0 * tensor.z * tensor.z) / (energy + 0.25);
        const float structure = smoothstep(0.3, 0.65, coherence) * smoothstep(0.5, 4.0, energy) *
                                (1.0 - smoothstep(StrongEdgeLow, StrongEdgeHigh, contrast));
        const float source = rawLuma[(int(local.y) + 3) * 22 + int(local.x) + 3];
        const float change = center - source + (sum / weights) * (1.0 - structure);
        const float limit = MaxChange + ContrastChange * contrast;
        OutLuma[p] = saturate((source + Strength * clamp(change, -limit, limit)) / 255.0);
    }

    const int2 c = chromaOrigin + int2(local.xy);
    if (all(local.xy < 8) && all(c <= chromaLast)) {
        const int middle = (int(local.y) + 1) * 10 + int(local.x) + 1;
        const float2 center = cleanChroma[middle];
        float2 sum = 0.0, weights = 0.0;
        [unroll] for (int y = -1; y <= 1; ++y)
            [unroll] for (int x = -1; x <= 1; ++x) {
                const float2 delta = cleanChroma[middle + y * 10 + x] - center;
                const float2 range = delta / ChromaRange;
                const float2 w = exp2(-0.72 * range * range - 0.7 * float(x * x + y * y));
                sum += w * delta;
                weights += w;
            }
        const float2 source = rawChroma[(int(local.y) + 3) * 14 + int(local.x) + 3];
        const float2 change = center - source + sum / weights;
        OutChroma[c] = saturate((source + Strength * clamp(change, -MaxChange, MaxChange)) / 255.0);
    }
}
