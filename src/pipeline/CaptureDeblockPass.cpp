#include "veyra/pipeline/CaptureDeblockPass.h"
#include <bit>

namespace veyra::pipeline {

bool CaptureDeblockPass::initialize(ID3D12Device* device, ID3D12Resource* luma, ID3D12Resource* chroma)
{
    if (!device || !luma || !chroma) return false;
    const auto lumaDesc = luma->GetDesc(), chromaDesc = chroma->GetDesc();
    luma_ = luma;
    chroma_ = chroma;
    width_ = uint32_t(lumaDesc.Width);
    height_ = lumaDesc.Height;
    chromaWidth_ = uint32_t(chromaDesc.Width);
    chromaHeight_ = chromaDesc.Height;
    outLuma_ = makeTexture(device, width_, height_, DXGI_FORMAT_R16_UNORM, true);
    outChroma_ = makeTexture(device, chromaWidth_, chromaHeight_, DXGI_FORMAT_R16G16_UNORM, true);
    if (!outLuma_ || !outChroma_) return false;
    std::vector<uint8_t> shader;
    if (!pass_.loadShader("CaptureDeblock.dxil", shader) || !pass_.create(device, shader, 4, 2, 2)) return false;
    DescriptorStager staging;
    if (!staging.initialize(device, 2)) return false;
    staging.stageSrv(luma, nullptr, pass_.heap.Get(), 0);
    staging.stageSrv(chroma, nullptr, pass_.heap.Get(), 1);
    makeUav(device, outLuma_.Get(), DXGI_FORMAT_R16_UNORM, cpuHandleOf(pass_, 2));
    makeUav(device, outChroma_.Get(), DXGI_FORMAT_R16G16_UNORM, cpuHandleOf(pass_, 3));
    return true;
}

void CaptureDeblockPass::run(ID3D12GraphicsCommandList* list, StateTracker& tracker, float strength)
{
    const float constants[8] = {
        std::bit_cast<float>(width_), std::bit_cast<float>(height_),
        std::bit_cast<float>(chromaWidth_), std::bit_cast<float>(chromaHeight_), strength};
    tracker.queueTransition(list, luma_, D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE);
    tracker.queueTransition(list, chroma_, D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE);
    tracker.queueTransition(list, outLuma_.Get(), D3D12_RESOURCE_STATE_UNORDERED_ACCESS);
    tracker.queueTransition(list, outChroma_.Get(), D3D12_RESOURCE_STATE_UNORDERED_ACCESS);
    tracker.flushBarriers(list);
    pass_.bind(list, constants, gpuHandleOf(pass_, 0).ptr, gpuHandleOf(pass_, 2).ptr);
    list->Dispatch((width_ + 15) / 16, (height_ + 15) / 16, 1);
    // The transition out of UAV state orders the converter behind this dispatch.
    tracker.queueTransition(list, outLuma_.Get(), D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE);
    tracker.queueTransition(list, outChroma_.Get(), D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE);
    tracker.flushBarriers(list);
}

} // namespace veyra::pipeline
