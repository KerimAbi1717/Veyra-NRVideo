#pragma once

// Fast path for intra-only MJPEG capture: libjpeg-turbo decodes one MCU row at
// a time into a small cached buffer and the rows go straight to NV12.
//
// FFmpeg's mjpeg decoder writes three full planes that a second pass reads back
// from memory for the NV12 target; here the pixels are still in L1/L2 when they
// are copied out. The target is written once, in order, and never read, so it
// may be write-combined GPU upload memory.
//
// Anything but an undamaged baseline 8-bit YCbCr 4:2:2 / 4:2:0 picture of the
// expected size is refused. The caller then decodes the same payload with
// FFmpeg, which overwrites the target completely.
//
// Built without VEYRA_HAS_LIBJPEG_TURBO, available() is false. Not thread safe:
// one instance per decode worker.

#include <cstddef>
#include <cstdint>
#include <memory>

namespace veyra::source {

class MjpegTurboDecoder {
public:
    enum class Result { Decoded, Unsupported, Damaged };
    struct Target {
        uint8_t* luma = nullptr;
        ptrdiff_t lumaPitch = 0;
        uint8_t* chroma = nullptr;
        ptrdiff_t chromaPitch = 0;
    };
    // Cached luma rows [firstRow, firstRow + rows), valid during the call only.
    using LumaRows = void (*)(void* context, const uint8_t* luma, size_t pitch, unsigned firstRow, unsigned rows);
    // Of the last accepted header; restartInterval counts MCUs, 0 = no markers.
    struct Info { bool is422 = false; unsigned restartInterval = 0; };

    MjpegTurboDecoder();
    ~MjpegTurboDecoder();
    MjpegTurboDecoder(const MjpegTurboDecoder&) = delete;
    MjpegTurboDecoder& operator=(const MjpegTurboDecoder&) = delete;

    static bool available();
    Result decode(const uint8_t* data, size_t bytes, unsigned width, unsigned height,
        const Target& target, LumaRows lumaRows, void* context);
    const Info& info() const;

private:
    struct Impl;
    std::unique_ptr<Impl> p_;
};

} // namespace veyra::source
