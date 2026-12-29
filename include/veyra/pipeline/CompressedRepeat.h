#pragma once
// Repeated-picture detection for decoded MJPEG capture (latency fork, opt-in).
//
// CaptureHalfRate moves its 60->30 grid onto the first copy of each picture only
// when it gets picture numbers. Upload-backed MJPEG frames have none: the pixels
// sit in write-combined memory that must not be read back, and the parallel
// decoders finish out of order, so PictureReference cannot run in the worker.
// The grid then stays on whichever copy it started on (or on whichever a dropped
// game frame moved it to), and on the second copy every picture is 16.7 ms older.
//
// The worker therefore stores the 8x8 luma block sums of its cached planes, which
// needs no order, and the engine compares them in read order. Block sums average
// JPEG rounding out; a per-component band like PictureCompare.h would not.
#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <emmintrin.h>
#include <vector>

namespace veyra::pipeline {

// Sums of whole 8x8 luma blocks (0..16320); a partial right/bottom block is ignored.
inline void lumaBlockSums(const uint8_t* luma, size_t pitch, unsigned width, unsigned height, std::vector<uint16_t>& out) {
    const unsigned columns = width / 8, rows = height / 8;
    out.resize(size_t(columns) * rows);
    const __m128i zero = _mm_setzero_si128();
    for (unsigned by = 0; by < rows; ++by)
        for (unsigned bx = 0; bx < columns; ++bx) {
            const uint8_t* p = luma + size_t(by) * 8 * pitch + size_t(bx) * 8;
            __m128i sum = zero;
            for (unsigned y = 0; y < 8; ++y, p += pitch)
                sum = _mm_add_epi32(sum, _mm_sad_epu8(_mm_loadl_epi64(reinterpret_cast<const __m128i*>(p)), zero));
            out[size_t(by) * columns + bx] = uint16_t(_mm_cvtsi128_si32(sum));
        }
}

class CompressedRepeatDetector {
public:
    static constexpr int kBandSum = 2 * 64;        // two levels of a block's mean
    static constexpr size_t kHistory = 16, kWarm = 8;
    struct Result { uint64_t id = 0; bool repeat = false; size_t changed = 0, limit = 0; };
    void reset() { reference_.clear(); count_ = next_ = 0; }
    // Compares with the last NEW picture, so a slow change accumulates. Swaps
    // `blocks` into the reference for a new picture.
    Result observe(std::vector<uint16_t>& blocks) {
        Result r;
        if (!blocks.empty() && blocks.size() == reference_.size()) {
            for (size_t i = 0; i < blocks.size(); ++i)
                r.changed += std::abs(int(blocks[i]) - int(reference_[i])) > kBandSum;
            r.limit = limit(blocks.size());
            r.repeat = r.changed <= r.limit;
            history_[next_] = r.changed; next_ = (next_ + 1) % kHistory; count_ = std::min(count_ + 1, kHistory);
        } else count_ = next_ = 0;
        if (!r.repeat) { reference_.swap(blocks); ++id_; }
        r.id = kSpace | id_;
        return r;
    }
private:
    // Encoder rate control can re-quantise a repeated picture. In a moving 24-30 fps
    // game at least three in eight samples are new, so the upper quartile of recent
    // distances is a new picture's; an eighth of it still counts as noise. The cap
    // keeps any picture with 1/16 of its blocks changed new, whatever came before.
    size_t limit(size_t blocks) const {
        const size_t floor = blocks / 4096;
        if (count_ < kWarm) return floor;
        auto sorted = history_;
        const auto at = sorted.begin() + std::ptrdiff_t(count_ * 3 / 4);
        std::nth_element(sorted.begin(), at, sorted.begin() + std::ptrdiff_t(count_));
        return std::clamp(*at / 8, floor, std::max(floor, blocks / 16));
    }
    static constexpr uint64_t kSpace = uint64_t(3) << 56; // PictureReference ids use other spaces
    std::vector<uint16_t> reference_;
    std::array<size_t, kHistory> history_{};
    size_t count_ = 0, next_ = 0;
    uint64_t id_ = 0;
};

} // namespace veyra::pipeline
