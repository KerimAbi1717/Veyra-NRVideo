#pragma once
#include "veyra/pipeline/GpuPassUtils.h"

namespace veyra::pipeline {
// Compression clean-up of decoded MJPEG capture planes (shaders/CaptureDeblock.hlsl):
// JPEG block borders, ringing and flat-area noise, before the colour conversion and
// therefore before SR, NR and frame generation.
//
// Spatial only. It never sees another picture, so scene cuts, seeks and source or
// size changes need no reset (a new size builds a new graph). The graph creates it
// only for an 8-bit NV12 graph fed by MJPEG with the setting on; otherwise nothing
// here is allocated and the converter keeps reading the uploaded planes.
class CaptureDeblockPass {
public:
    // Both planes are borrowed: R8 luma, R8G8 chroma at half size per axis.
    bool initialize(ID3D12Device* device, ID3D12Resource* luma, ID3D12Resource* chroma);
    // Leaves both results readable by compute shaders.
    void run(ID3D12GraphicsCommandList* list, StateTracker& tracker, float strength);
    ID3D12Resource* luma() const { return outLuma_.Get(); }     // R16_UNORM
    ID3D12Resource* chroma() const { return outChroma_.Get(); } // R16G16_UNORM
    static constexpr uint64_t estimatedVramBytes(uint64_t width, uint64_t height) { return width * height * 3u; }

private:
    ComputePass pass_;
    ComPtr<ID3D12Resource> outLuma_, outChroma_;
    ID3D12Resource* luma_ = nullptr;
    ID3D12Resource* chroma_ = nullptr;
    uint32_t width_ = 0, height_ = 0, chromaWidth_ = 0, chromaHeight_ = 0;
};
}
