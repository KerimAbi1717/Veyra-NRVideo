#include "veyra/source/MjpegTurboDecoder.h"

#ifdef VEYRA_HAS_LIBJPEG_TURBO

#include <algorithm>
#include <csetjmp>
#include <cstdio>
#include <cstring>
#include <emmintrin.h>
#include <vector>

extern "C" {
#include <jpeglib.h>
}

#ifdef _MSC_VER
// setjmp/longjmp is libjpeg's error contract. Only C frames and functions
// without destructors lie between the two.
#pragma warning(disable : 4611)
#endif

namespace veyra::source {

namespace {

// One interleaved NV12 chroma row from the average of two rows (or one row twice).
void writeChromaRow(const uint8_t* u0, const uint8_t* u1, const uint8_t* v0, const uint8_t* v1, uint8_t* out, unsigned chromaWidth)
{
    unsigned x = 0;
    for (; x + 16 <= chromaWidth; x += 16) {
        const __m128i u = _mm_avg_epu8(_mm_loadu_si128(reinterpret_cast<const __m128i*>(u0 + x)), _mm_loadu_si128(reinterpret_cast<const __m128i*>(u1 + x)));
        const __m128i v = _mm_avg_epu8(_mm_loadu_si128(reinterpret_cast<const __m128i*>(v0 + x)), _mm_loadu_si128(reinterpret_cast<const __m128i*>(v1 + x)));
        _mm_storeu_si128(reinterpret_cast<__m128i*>(out + 2 * x), _mm_unpacklo_epi8(u, v));
        _mm_storeu_si128(reinterpret_cast<__m128i*>(out + 2 * x + 16), _mm_unpackhi_epi8(u, v));
    }
    for (; x < chromaWidth; ++x) {
        out[2 * x] = uint8_t((unsigned(u0[x]) + u1[x] + 1) >> 1);
        out[2 * x + 1] = uint8_t((unsigned(v0[x]) + v1[x] + 1) >> 1);
    }
}

} // namespace

struct MjpegTurboDecoder::Impl {
    static constexpr unsigned kMaxRows = 16; // one MCU row

    jpeg_decompress_struct jpeg{};
    jpeg_error_mgr errors{};
    std::jmp_buf escape;
    bool created = false;
    Info info;
    std::vector<uint8_t> scratch;
    JSAMPROW rows[3][kMaxRows]{};
    size_t lumaStride = 0, chromaStride = 0;

    static void onError(j_common_ptr common)
    {
        std::longjmp(static_cast<Impl*>(common->client_data)->escape, 1);
    }
    // Level -1 is a corrupt-data warning; the library conceals it and goes on.
    static void onMessage(j_common_ptr common, int level)
    {
        if (level < 0) ++common->err->num_warnings;
    }
    static void onOutput(j_common_ptr) {}

    Impl()
    {
        jpeg.err = jpeg_std_error(&errors);
        errors.error_exit = &onError;
        errors.emit_message = &onMessage;
        errors.output_message = &onOutput;
        jpeg.client_data = this;
        if (setjmp(escape)) return;
        jpeg_create_decompress(&jpeg);
        created = true;
    }
    ~Impl() { if (created) jpeg_destroy_decompress(&jpeg); }

    void prepareScratch(unsigned width)
    {
        // Whole MCUs, plus a cache line so that rows do not alias at 4 KiB.
        const size_t luma = ((size_t(width) + 63) & ~size_t(63)) + 64;
        if (luma == lumaStride) return;
        lumaStride = luma;
        chromaStride = ((size_t(width) / 2 + 63) & ~size_t(63)) + 64;
        scratch.assign(size_t(kMaxRows) * (lumaStride + 2 * chromaStride) + 64, 0);
        uint8_t* base = scratch.data() + (64 - reinterpret_cast<uintptr_t>(scratch.data()) % 64) % 64;
        for (unsigned y = 0; y < kMaxRows; ++y) {
            rows[0][y] = base + y * lumaStride;
            rows[1][y] = base + kMaxRows * lumaStride + y * chromaStride;
            rows[2][y] = base + kMaxRows * (lumaStride + chromaStride) + y * chromaStride;
        }
    }

    bool headerSupported(unsigned width, unsigned height)
    {
        if (jpeg.image_width != width || jpeg.image_height != height || jpeg.data_precision != 8 ||
            jpeg.progressive_mode || jpeg.arith_code || jpeg.num_components != 3 || jpeg.comps_in_scan != 3 ||
            jpeg.jpeg_color_space != JCS_YCbCr) return false;
        const auto* c = jpeg.comp_info;
        // 4:2:2 is 2x1,1x1,1x1 or 2x2,1x2,1x2; 4:2:0 is 2x2,1x1,1x1.
        if (c[0].h_samp_factor != 2 || c[1].h_samp_factor != 1 || c[2].h_samp_factor != 1 ||
            c[1].v_samp_factor != c[2].v_samp_factor || c[0].v_samp_factor < 1 || c[0].v_samp_factor > 2 ||
            c[1].v_samp_factor > c[0].v_samp_factor) return false;
        info.is422 = c[1].v_samp_factor == c[0].v_samp_factor;
        info.restartInterval = jpeg.restart_interval;
        return true;
    }

    // Every early return and every longjmp leaves the object reusable.
    Result decode(const uint8_t* data, size_t bytes, unsigned width, unsigned height,
        const Target& target, LumaRows lumaRows, void* context)
    {
        if (setjmp(escape)) { jpeg_abort_decompress(&jpeg); return Result::Damaged; }
        errors.num_warnings = 0;
        jpeg_mem_src(&jpeg, data, static_cast<unsigned long>(bytes));
        // Missing Huffman tables (usual for UVC cameras) are filled in with the
        // standard ones by libjpeg-turbo.
        if (jpeg_read_header(&jpeg, TRUE) != JPEG_HEADER_OK || !headerSupported(width, height)) {
            jpeg_abort_decompress(&jpeg);
            return Result::Unsupported;
        }
        jpeg.raw_data_out = TRUE;
        jpeg.out_color_space = JCS_YCbCr;
        jpeg.do_fancy_upsampling = FALSE;
        jpeg.dct_method = JDCT_ISLOW;
        jpeg_start_decompress(&jpeg);
        const unsigned lumaRowsPerMcu = 8u * unsigned(jpeg.comp_info[0].v_samp_factor);
        JSAMPARRAY planes[3] = {rows[0], rows[1], rows[2]};
        while (jpeg.output_scanline < height) {
            const unsigned first = jpeg.output_scanline;
            if (jpeg_read_raw_data(&jpeg, planes, lumaRowsPerMcu) != lumaRowsPerMcu || errors.num_warnings) {
                jpeg_abort_decompress(&jpeg);
                return Result::Damaged;
            }
            const unsigned count = std::min(lumaRowsPerMcu, height - first);
            for (unsigned y = 0; y < count; ++y)
                std::memcpy(target.luma + ptrdiff_t(first + y) * target.lumaPitch, rows[0][y], width);
            for (unsigned y = 0; y < count / 2; ++y) {
                const unsigned upper = info.is422 ? 2 * y : y, lower = info.is422 ? upper + 1 : y;
                writeChromaRow(rows[1][upper], rows[1][lower], rows[2][upper], rows[2][lower],
                    target.chroma + ptrdiff_t(first / 2 + y) * target.chromaPitch, width / 2);
            }
            if (lumaRows) lumaRows(context, rows[0][0], lumaStride, first, count);
        }
        jpeg_finish_decompress(&jpeg);
        return errors.num_warnings ? Result::Damaged : Result::Decoded;
    }
};

bool MjpegTurboDecoder::available() { return true; }

MjpegTurboDecoder::Result MjpegTurboDecoder::decode(const uint8_t* data, size_t bytes, unsigned width, unsigned height,
    const Target& target, LumaRows lumaRows, void* context)
{
    if (!p_->created || !data || !bytes || !width || !height || width % 2 || height % 2 || !target.luma || !target.chroma ||
        target.lumaPitch < ptrdiff_t(width) || target.chromaPitch < ptrdiff_t(width)) return Result::Unsupported;
    p_->prepareScratch(width);
    return p_->decode(data, bytes, width, height, target, lumaRows, context);
}

} // namespace veyra::source

#else

namespace veyra::source {

struct MjpegTurboDecoder::Impl { Info info; };
bool MjpegTurboDecoder::available() { return false; }
MjpegTurboDecoder::Result MjpegTurboDecoder::decode(const uint8_t*, size_t, unsigned, unsigned, const Target&, LumaRows, void*)
{
    return Result::Unsupported;
}

} // namespace veyra::source

#endif

namespace veyra::source {

MjpegTurboDecoder::MjpegTurboDecoder() : p_(std::make_unique<Impl>()) {}
MjpegTurboDecoder::~MjpegTurboDecoder() = default;
const MjpegTurboDecoder::Info& MjpegTurboDecoder::info() const { return p_->info; }

} // namespace veyra::source
