// The built-in "Schnell" recipe (engine/CaptureRecipe.h).
#include "veyra/engine/CaptureRecipe.h"
#include "veyra/engine/EffectChain.h"
#include <cstdio>
#include <memory>
#include <vector>

using namespace veyra;
using namespace veyra::engine;

static int failures = 0;
static void check(bool ok, const char* what) { std::printf("%s: %s\n", ok ? "ok" : "FAIL", what); failures += !ok; }

// The settings as the player holds them after the chain has been written back.
static EnhancementSettings throughChain(EnhancementSettings s) {
    const auto chain = std::make_unique<EffectChain>(toChain(s));
    fromChain(*chain, s);
    return s;
}
static source::CaptureFormat format(int index, const wchar_t* pixel, double fps, unsigned w = 1920, unsigned h = 1080) {
    source::CaptureFormat f;
    f.index = index; f.width = w; f.height = h; f.fps = fps; f.pixel = pixel;
    f.key = std::to_wstring(index);
    return f;
}

int main() {
    const auto fresh = std::make_unique<EnhancementSettings>();
    const auto recipe = std::make_unique<EnhancementSettings>(throughChain(captureRecipe(*fresh)));
    check(recipe->validate().empty(), "recipe is valid");
    check(!matchesCaptureRecipe(*fresh), "defaults are not the recipe");
    check(matchesCaptureRecipe(*recipe), "recipe survives the chain round trip");
    check(throughChain(captureRecipe(*recipe)) == *recipe, "applying it twice changes nothing");

    ChainExecutionRequest request;
    request.source = {1920, 1080}; request.srTarget = recipe->srTarget; request.srOutput = recipe->srOutput;
    ChainExecutionPlan plan;
    check(compileChainExecutionPlan(toChain(*recipe), request, plan).accepted, "plan accepted");
    check(plan.stepCount == 4 && plan.output == pipeline::Extent{2560, 1440}, "SR, NR, hold and FG at 1440p");
    check(plan.steps[0].type == EffectType::SuperResolution && plan.steps[1].type == EffectType::NrEnhance &&
          plan.steps[1].processing == pipeline::Extent{1920, 1080}, "NR behind SR, processed at 1080p");

    // The saved session of the measured run differed from the recipe in these two switches only.
    // They account for its six logged steps; an empty mask and Video HDR on SDR do no work.
    auto measured = std::make_unique<EnhancementSettings>(*recipe);
    measured->protection.enabled = true; measured->videoHdr.enabled = true;
    check(compileChainExecutionPlan(toChain(*measured), request, plan).accepted && plan.stepCount == 6, "measured run: six steps");
    check(throughChain(captureRecipe(*measured)) == *recipe, "measured session becomes the recipe");

    const auto changed = [&](auto edit) {
        auto s = std::make_unique<EnhancementSettings>(*recipe);
        edit(*s);
        return !matchesCaptureRecipe(*s);
    };
    check(changed([](auto& s) { s.nr = false; }), "NR off is a change");
    check(changed([](auto& s) { s.model.intensity = .5f; }), "NR intensity is a change");
    check(changed([](auto& s) { s.vfgQuality = 2; }), "VFG tier is a change");
    check(changed([](auto& s) { s.multiplier = 3; }), "3X is a change");
    check(changed([](auto& s) { s.hudLock = false; }), "HUD lock is a change");
    check(changed([](auto& s) { s.content = ContentRate::Capture60To30Original; }), "plain 60->30 is a change");
    check(changed([](auto& s) { s.pacingRepair = true; }), "pacing repair is a change");
    check(changed([](auto& s) { s.videoDenoiseEnabled = true; }), "denoise is a change");
    check(!changed([](auto& s) { s.audioOffsetMs = 40; s.captureFlipVertical = true; }), "audio and device choices are not");

    auto user = std::make_unique<EnhancementSettings>();
    user->color.enabled = true; user->color.exposure = .9f; user->audioOffsetMs = 40;
    user->videoHdr.enabled = true; user->hdrCurve.displayPeakNits = 800;
    const auto reset = std::make_unique<EnhancementSettings>(captureRecipe(*user));
    check(!reset->color.enabled && reset->color.exposure == .9f, "colour grade off, values kept");
    check(!reset->videoHdr.enabled && reset->audioOffsetMs == 40 && reset->hdrCurve.displayPeakNits == 800,
          "Video HDR off, audio and display values kept");

    PresentationSettings shown;
    shown.fullscreen = true;
    const auto low = captureRecipe(shown);
    check(low.valid() && low.fullscreen && low.latencyProfile == LatencyProfile::UltraLow, "presentation recipe");
    check(!matchesCaptureRecipe(shown, true) && matchesCaptureRecipe(low, true), "presentation match");
    auto amd = low; amd.nvidiaLowLatency = NvidiaLowLatency::Off;
    check(matchesCaptureRecipe(amd, false) && !matchesCaptureRecipe(amd, true), "Reflex only counts on NVIDIA");

    // UGREEN 25854: only MJPEG, the second entry states "progressive".
    std::vector<source::CaptureFormat> card{format(0, L"MJPEG", 60), format(1, L"MJPEG", 60),
        format(2, L"MJPEG", 59.94), format(3, L"MJPEG", 60, 1280, 720), format(4, L"YUY2", 10)};
    card[1].scan = L"progressive";
    const auto pick = [](const std::vector<source::CaptureFormat>& list) {
        const auto* f = captureRecipeFormat(list);
        return f ? f->index : -1;
    };
    check(pick(card) == 1, "MJPEG when nothing else reaches 60 fps");
    card.push_back(format(5, L"YUY2", 59.94)); check(pick(card) == 5, "uncompressed 59.94 before MJPEG");
    card.push_back(format(6, L"NV12", 60)); check(pick(card) == 6, "NV12 first");
    card.back().supported = false; check(pick(card) == 5, "unsupported formats skipped");
    check(pick({format(0, L"NV12", 60, 3840, 2160), format(1, L"NV12", 30)}) == -1, "nothing fits: the user chooses");
    check(pick({format(0, L"P010", 60), format(1, L"MJPEG", 60)}) == 1, "10-bit needs the HDR choice");
    check(captureRecipeWebcam(L"USB Webcam", L"") && captureRecipeWebcam(L"Brio", L"usb#VID_046D&pid_0000"), "webcams");
    check(!captureRecipeWebcam(L"UGREEN 25854", L"usb#vid_2b89") && !captureRecipeWebcam(L"Cam Link 4K", L""), "capture cards");
    return failures ? 1 : 0;
}
