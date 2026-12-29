#pragma once
// The one place that defines what the start page calls "Schnell".
//
// These are the effective settings of the measured run on 2026-12-29 (GTA 6 at 30 fps, PS5,
// UGREEN 25854, RTX 5070, 240 Hz display): 37.3 ms P95 from capture callback to Present and a
// steady 60 fps. Origin of every value, and what could not be read back: docs/SCHNELL_MODUS.md.
//
// Applied on a new data directory and whenever a capture session starts (QmlPlayerBridge::
// startCaptureSession), never while one is running. Pure logic, no device or UI access:
// tests/unit/CaptureRecipeTests.cpp.
#include "veyra/engine/EnhancementSettings.h"
#include "veyra/engine/PresentationSettings.h"
#include "veyra/source/CaptureAutoAdapt.h"
#include <cmath>
#include <span>
#include <string>
#include <tuple>

namespace veyra::engine {

// "Schnell · weniger Körnung" is the same recipe plus the MJPEG deblocking filter.
inline constexpr double kCaptureRecipeDeblockStrength = 0.5;

// The filter's own switch (bridge captureDeblock) is set separately, so the recipe passes the
// current value through where the settings carry it.
template <class S> void keepCaptureDeblock(S& to, const S& from) {
    if constexpr (requires { to.captureDeblock; }) to.captureDeblock = from.captureDeblock;
    if constexpr (requires { to.captureDeblockStrength; }) to.captureDeblockStrength = from.captureDeblockStrength;
}

inline EnhancementSettings captureRecipe(const EnhancementSettings& current) {
    // Everything not named here is at its default: one plain NR layer at full strength, no
    // colour grade, denoise, anti-aliasing, beauty, Video HDR, second SR or NR lab.
    EnhancementSettings r;

    // Super resolution: RTX Video SR (high), 1080p to 1440p, no shrink back afterwards.
    r.sr = true;
    r.srTarget = pipeline::SrTarget::Qhd;
    r.videoSrQuality = 2;
    r.srOutput = pipeline::SrOutput::Target;
    r.vsrStrength = 100;

    // NR: SF runtime with the fast model, processed at 1080p after SR.
    r.nr = true;
    r.nrRuntime = NrRuntime::Ampere;
    r.model.performance = true;
    r.nrPolicy = pipeline::NrSizePolicy::Realtime;
    r.nrHoldStrength = 0.8f;
    r.nrHoldTolerance = 0.02f;
    r.nrReuse = NrReuseMode::Auto;
    r.flow = FlowQuality::Quality;
    r.opticalFlowBackend = OpticalFlowBackend::Nvidia;
    r.nvidiaFlowGrid = 4;

    // Frame generation: NVIDIA VFG 2X, medium model on the DirectML engine, 864p flow.
    r.multiplier = 2;
    r.frameGenerationBackend = FrameGenerationBackend::Vfg;
    r.vfgQuality = 1;
    r.vfgPerfOptimized = true;
    r.vfgFlowResolution = 864;
    r.vfgHighFlowResolution = 540;
    r.vfgAutoRegulate = false;
    r.fgSmooth = false;
    r.fgAdaptive = false;
    r.pacingRepair = false;
    r.fgAntiFlicker = false;
    r.fgBorderGuard = false;

    // 60 Hz transport to the game's 30 fps, looking for repeated pictures.
    r.content = ContentRate::Capture60To30;

    // Static HUD lock on generated frames (keeps the minimap still).
    r.hudLock = true;
    r.hudProtect = HudProtectMode::Off;
    r.dynamicHud = false;
    r.subtitleHold = false;
    r.hudAllEffects = false;

    // Not part of the mode: device, audio, export and HDR display choices stay the user's.
    r.revision = current.revision;
    r.captureCompatible = current.captureCompatible;
    r.captureAudio = current.captureAudio;
    r.captureBuffer = current.captureBuffer;
    r.captureFlipVertical = current.captureFlipVertical;
    r.forceSdrPreview = current.forceSdrPreview;
    r.audioSync = current.audioSync;
    r.audioOffsetMs = current.audioOffsetMs;
    r.exportBitrateMbps = current.exportBitrateMbps;
    r.hdrOutputMode = current.hdrOutputMode;
    r.hdrCurve = current.hdrCurve;
    r.hdrMetadata = current.hdrMetadata;
    r.doviFollow = current.doviFollow;
    r.doviFollowAverage = current.doviFollowAverage;
    r.doviP7Compose = current.doviP7Compose;
    r.dlssgLite = current.dlssgLite;
    keepCaptureDeblock(r, current);

    // Switched off, but hand-made values are kept for the next time they are switched on.
    r.color = current.color;
    r.color.enabled = false;
    r.additionalColors = current.additionalColors;
    r.additionalColorCount = current.additionalColorCount;
    for (auto& color : r.additionalColors) color.enabled = false;
    // The measured session had an empty protection mask and Video HDR switched on. Both did
    // nothing there (no region; SDR display), so they stay out of the recipe.
    r.protection = current.protection;
    r.protection.enabled = false;
    r.exclusion = current.exclusion;
    r.exclusion.enabled = false;
    return r;
}

inline PresentationSettings captureRecipe(PresentationSettings p) {
    p.enabled = true;                               // DXGI queue of one frame
    p.nvidiaLowLatency = NvidiaLowLatency::On;      // Reflex without Boost
    p.latencyProfile = LatencyProfile::UltraLow;
    p.display = DisplaySync::Automatic;
    p.variableRefresh = true;                       // on a VRR monitor Automatic presents as VSync
    p.outputRate = OutputRateMode::Custom;          // cap above the 60 fps output: never reached
    p.customFps = 90.0;
    p.highQualityScaling = true;
    return p;                                       // fullscreen and HDR compatibility untouched
}

// Whether the picture settings are the recipe's. The deblocking filter is judged by the
// caller: it is what tells the two modes apart.
inline bool matchesCaptureRecipe(const EnhancementSettings& current) {
    const auto wanted = captureRecipe(current);
    return current.sameActiveVideoParameters(wanted) &&
        // sameActiveVideoParameters treats these as live details.
        current.content == wanted.content && current.pacingRepair == wanted.pacingRepair;
}
// `nvidia`: the Reflex choice only exists on an NVIDIA adapter.
inline bool matchesCaptureRecipe(const PresentationSettings& current, bool nvidia) {
    auto wanted = captureRecipe(current);
    if (!nvidia) wanted.nvidiaLowLatency = current.nvidiaLowLatency;
    return current == wanted;
}

// A webcam beside the capture card must not make the first start ambiguous. Hardware webcams
// look like capture cards to DirectShow, so only the name and Logitech's USB vendor id tell.
inline bool captureRecipeWebcam(std::wstring name, std::wstring path) {
    for (auto* text : {&name, &path}) for (auto& c : *text) if (c >= L'A' && c <= L'Z') c += L'a' - L'A';
    if (name.find(L"cam link") != name.npos) return false; // Elgato capture stick
    return name.find(L"cam") != name.npos || name.find(L"kamera") != name.npos || path.find(L"vid_046d") != path.npos;
}

// Format for a first start without saved capture settings: 1920x1080 progressive at 60 or
// 59.94 fps, uncompressed 8-bit when the card reaches that rate with it, otherwise MJPEG.
// 10-bit formats come last: they need the HDR colour choice. Null when nothing fits.
inline const source::CaptureFormat* captureRecipeFormat(std::span<const source::CaptureFormat> formats) {
    using source::CaptureAdaptChroma;
    const auto order = [](const source::CaptureFormat& f) {
        const auto pixel = source::captureAdaptPixel(f.pixel);
        const int kind = pixel.tenBit ? 4 : pixel.chroma == CaptureAdaptChroma::Yuv420 ? 0
            : pixel.chroma == CaptureAdaptChroma::Yuv422 ? 1 : pixel.chroma == CaptureAdaptChroma::Rgb ? 2
            : source::captureMjpegFormat(f) ? 3 : 5;
        // 60.000 before 59.940, then the type that states its scan (the measured MJPEG format).
        return std::tuple{kind, std::lround(std::abs(f.fps - 60.0) * 100), f.scan.empty(), pixel.preference, f.index};
    };
    const source::CaptureFormat* best = nullptr;
    for (const auto& f : formats) {
        if (!f.supported || f.automatic || f.interlaced || f.width != 1920 || f.height != 1080) continue;
        if (f.fps < 59.9 || f.fps > 60.1) continue;
        if (source::captureAdaptPixel(f.pixel).chroma == CaptureAdaptChroma::Unknown) continue;
        if (!best || order(f) < order(*best)) best = &f;
    }
    return best;
}

} // namespace veyra::engine
