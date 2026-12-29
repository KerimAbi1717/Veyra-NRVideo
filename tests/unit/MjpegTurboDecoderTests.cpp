// MjpegTurboDecoder against FFmpeg's mjpeg decoder plus the capture path's own
// NV12 conversion. The pictures are synthetic and encoded here; no file, GPU or
// capture card is needed. "bench" as the first argument also prints timings.
#include "veyra/source/MjpegTurboDecoder.h"
#ifdef _WIN32
#include "veyra/pipeline/CaptureUploadFrame.h"
#endif

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

extern "C" {
#include <jpeglib.h>
#include <libavcodec/avcodec.h>
}

using veyra::source::MjpegTurboDecoder;
using Result = MjpegTurboDecoder::Result;
using Bytes = std::vector<uint8_t>;

namespace {

int failures = 0;
void check(bool ok, const std::string& what)
{
    std::printf("%s %s\n", ok ? "PASS" : "FAIL", what.c_str());
    failures += !ok;
}

struct Shape { int h[3], v[3]; };
constexpr Shape k422{{2, 1, 1}, {1, 1, 1}}, k422Tall{{2, 1, 1}, {2, 2, 2}}, k420{{2, 1, 1}, {2, 1, 1}}, k444{{1, 1, 1}, {1, 1, 1}};

struct Options { int quality = 60; int restart = 0; bool progressive = false, gray = false, noTables = false; };

Bytes encode(unsigned width, unsigned height, const Shape& shape, const Options& options)
{
    Bytes rgb(size_t(width) * height * 3);
    uint32_t seed = 12345;
    for (unsigned y = 0; y < height; ++y)
        for (unsigned x = 0; x < width; ++x) {
            seed = seed * 1664525u + 1013904223u;
            const double wave = 60 * std::sin(x * .021 + y * .007) + 40 * std::sin(x * .19) * std::cos(y * .23);
            const int noise = int(seed >> 28), edge = ((x / 97 + y / 61) & 1) ? 35 : 0;
            uint8_t* p = &rgb[(size_t(y) * width + x) * 3];
            p[0] = uint8_t(std::clamp(int(110 + wave) + edge + noise, 0, 255));
            p[1] = uint8_t(std::clamp(int(120 - wave / 2) + edge + noise, 0, 255));
            p[2] = uint8_t(std::clamp(int(90 + 80 * std::sin(y * .013)) + noise, 0, 255));
        }
    jpeg_compress_struct c{}; jpeg_error_mgr e{}; c.err = jpeg_std_error(&e);
    jpeg_create_compress(&c);
    unsigned char* data = nullptr; unsigned long bytes = 0;
    jpeg_mem_dest(&c, &data, &bytes);
    c.image_width = width; c.image_height = height; c.input_components = 3; c.in_color_space = JCS_RGB;
    jpeg_set_defaults(&c);
    if (options.gray) jpeg_set_colorspace(&c, JCS_GRAYSCALE);
    else for (int i = 0; i < 3; ++i) { c.comp_info[i].h_samp_factor = shape.h[i]; c.comp_info[i].v_samp_factor = shape.v[i]; }
    jpeg_set_quality(&c, options.quality, TRUE);
    c.restart_interval = unsigned(options.restart);
    if (options.progressive) jpeg_simple_progression(&c);
    jpeg_start_compress(&c, TRUE);
    for (unsigned y = 0; y < height; ++y) { JSAMPROW row = &rgb[size_t(y) * width * 3]; jpeg_write_scanlines(&c, &row, 1); }
    jpeg_finish_compress(&c);
    Bytes out(data, data + bytes);
    std::free(data); jpeg_destroy_compress(&c);
    if (options.noTables) // UVC cameras leave out the standard Huffman tables
        for (size_t i = 2; i + 4 < out.size() && out[i] == 0xFF && out[i + 1] != 0xDA;) {
            const size_t length = 2 + (size_t(out[i + 2]) << 8 | out[i + 3]);
            if (out[i + 1] == 0xC4) out.erase(out.begin() + ptrdiff_t(i), out.begin() + ptrdiff_t(i + length)); else i += length;
        }
    return out;
}

struct Nv12 {
    unsigned width, height; size_t pitch; Bytes luma, chroma;
    Nv12(unsigned w, unsigned h) : width(w), height(h), pitch((w + 255) & ~255u), luma(pitch * (h + 2), 0xA5), chroma(pitch * (h / 2 + 2), 0xA5) {}
    MjpegTurboDecoder::Target target() { return {luma.data(), ptrdiff_t(pitch), chroma.data(), ptrdiff_t(pitch)}; }
    bool guardsIntact() const
    {
        const auto plane = [&](const Bytes& data, unsigned rows) {
            for (size_t y = 0; y < data.size() / pitch; ++y)
                for (size_t x = y < rows ? width : 0; x < pitch; ++x) if (data[y * pitch + x] != 0xA5) return false;
            return true;
        };
        return plane(luma, height) && plane(chroma, height / 2);
    }
};

class Reference {
    AVCodecContext* context_ = nullptr; AVFrame* frame_ = av_frame_alloc();
public:
    Reference()
    {
        const AVCodec* codec = avcodec_find_decoder(AV_CODEC_ID_MJPEG);
        context_ = avcodec_alloc_context3(codec); context_->thread_count = 1; context_->flags |= AV_CODEC_FLAG_LOW_DELAY;
        if (avcodec_open2(context_, codec, nullptr) < 0) std::exit(2);
    }
    ~Reference() { av_frame_free(&frame_); avcodec_free_context(&context_); }
    // Same arithmetic as CaptureCompressedDecoder::planarToNv12.
    bool decode(const Bytes& data, Nv12& out)
    {
        AVPacket* packet = av_packet_alloc();
        if (av_new_packet(packet, int(data.size())) < 0) return false;
        std::memcpy(packet->data, data.data(), data.size());
        const bool ok = avcodec_send_packet(context_, packet) >= 0 && avcodec_receive_frame(context_, frame_) >= 0;
        av_packet_free(&packet);
        if (!ok) return false;
        const bool is422 = frame_->format == AV_PIX_FMT_YUVJ422P || frame_->format == AV_PIX_FMT_YUV422P;
        for (unsigned y = 0; y < out.height; ++y)
            std::memcpy(&out.luma[y * out.pitch], frame_->data[0] + ptrdiff_t(y) * frame_->linesize[0], out.width);
        for (unsigned y = 0; y < out.height / 2; ++y)
            for (unsigned x = 0; x < out.width / 2; ++x)
                for (int c = 0; c < 2; ++c) {
                    const uint8_t* a = frame_->data[1 + c] + ptrdiff_t(is422 ? 2 * y : y) * frame_->linesize[1 + c];
                    const uint8_t* b = is422 ? a + frame_->linesize[1 + c] : a;
                    out.chroma[y * out.pitch + 2 * x + c] = uint8_t((unsigned(a[x]) + b[x] + 1) >> 1);
                }
        return true;
    }
};

int maxDifference(const Bytes& a, const Bytes& b)
{
    int worst = 0;
    for (size_t i = 0; i < a.size(); ++i) worst = std::max(worst, std::abs(int(a[i]) - int(b[i])));
    return worst;
}

struct Bands {
    const Nv12* picture; unsigned next = 0; bool ok = true;
#ifdef _WIN32
    veyra::pipeline::CaptureUploadFrame* proxy = nullptr;
#endif
    static void receive(void* context, const uint8_t* luma, size_t pitch, unsigned firstRow, unsigned rows)
    {
        auto& self = *static_cast<Bands*>(context);
        self.ok = self.ok && firstRow == self.next && rows > 0;
        for (unsigned y = 0; self.ok && y < rows; ++y)
            self.ok = std::memcmp(luma + y * pitch, &self.picture->luma[(firstRow + y) * self.picture->pitch], self.picture->width) == 0;
        self.next = firstRow + rows;
#ifdef _WIN32
        if (self.proxy) veyra::pipeline::sampleCaptureUploadProxyRows(*self.proxy, luma, pitch, firstRow, rows);
#endif
    }
};

Result plain(MjpegTurboDecoder& decoder, const Bytes& data, Nv12& out)
{
    return decoder.decode(data.data(), data.size(), out.width, out.height, out.target(), nullptr, nullptr);
}

void comparePicture(MjpegTurboDecoder& decoder, const char* name, unsigned width, unsigned height, const Shape& shape, const Options& options, bool is422)
{
    const auto data = encode(width, height, shape, options);
    Nv12 fast(width, height), slow(width, height);
    Bands bands{&fast};
    const auto label = std::string(name) + " " + std::to_string(width) + "x" + std::to_string(height);
#ifdef _WIN32
    veyra::pipeline::CaptureUploadFrame banded, whole;
    for (auto* info : {&banded, &whole}) { info->width = width; info->height = height; info->pixelBytes = 1; }
    bands.proxy = &banded;
#endif
    const auto result = decoder.decode(data.data(), data.size(), width, height, fast.target(), &Bands::receive, &bands);
    check(result == Result::Decoded && decoder.info().is422 == is422 && decoder.info().restartInterval == unsigned(options.restart), label + " decoded");
    check(fast.guardsIntact(), label + " writes only its picture");
    check(bands.ok && bands.next == height, label + " hands out every luma row once");
#ifdef _WIN32
    for (unsigned y = 0; y < whole.kProxyHeight; ++y)
        for (unsigned x = 0; x < whole.kProxyWidth; ++x)
            whole.proxy[y * whole.kProxyWidth + x] = fast.luma[size_t(y * height / whole.kProxyHeight) * fast.pitch + x * width / whole.kProxyWidth];
    check(std::memcmp(banded.proxy, whole.proxy, whole.kProxyWidth * whole.kProxyHeight) == 0, label + " analysis pixels");
#endif
    Reference reference;
    const bool decoded = reference.decode(data, slow);
    const int luma = maxDifference(fast.luma, slow.luma), chroma = maxDifference(fast.chroma, slow.chroma);
    check(decoded && luma <= 1 && chroma <= 1, label + " within one level of FFmpeg (luma " + std::to_string(luma) + ", chroma " + std::to_string(chroma) + ")");
}

void bench(const char* name, const Shape& shape, int quality)
{
    Options options; options.quality = quality;
    const auto data = encode(1920, 1080, shape, options);
    MjpegTurboDecoder decoder; Reference reference; Nv12 out(1920, 1080);
    std::vector<double> times;
    for (int i = 0; i < 200; ++i) {
        const auto start = std::chrono::steady_clock::now();
        if (plain(decoder, data, out) != Result::Decoded) return;
        times.push_back(std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count());
    }
    std::sort(times.begin(), times.end());
    std::printf("BENCH %s bytes=%zu medianMs=%.3f p95Ms=%.3f\n", name, data.size(), times[100], times[190]);
}

} // namespace

int main(int argc, char** argv)
{
    if (!MjpegTurboDecoder::available()) { std::puts("FAIL built without libjpeg-turbo"); return 1; }
    MjpegTurboDecoder decoder;
    Options plainOptions, restart, bare;
    restart.restart = 120; bare.noTables = true;
    for (const auto& [width, height] : {std::pair{1920u, 1080u}, std::pair{1280u, 720u}, std::pair{1366u, 770u}, std::pair{640u, 478u}}) {
        comparePicture(decoder, "4:2:2", width, height, k422, plainOptions, true);
        comparePicture(decoder, "4:2:0", width, height, k420, plainOptions, false);
    }
    comparePicture(decoder, "4:2:2 (2x2,1x2,1x2)", 1920, 1080, k422Tall, plainOptions, true);
    comparePicture(decoder, "4:2:2 with restart markers", 1920, 1080, k422, restart, true);
    comparePicture(decoder, "4:2:2 without Huffman tables", 1920, 1080, k422, bare, true);

    Nv12 out(1920, 1080);
    const auto good = encode(1920, 1080, k422, plainOptions);
    Options gray, progressive; gray.gray = true; progressive.progressive = true;
    check(plain(decoder, encode(1920, 1080, k444, plainOptions), out) == Result::Unsupported, "4:4:4 refused");
    check(plain(decoder, encode(1920, 1080, k422, gray), out) == Result::Unsupported, "grayscale refused");
    check(plain(decoder, encode(1920, 1080, k422, progressive), out) == Result::Unsupported, "progressive refused");
    check(plain(decoder, encode(1920, 1088, k422, plainOptions), out) == Result::Unsupported, "other picture size refused");
    check(plain(decoder, Bytes(good.begin(), good.begin() + ptrdiff_t(good.size() / 2)), out) == Result::Damaged, "truncated picture reported");
    check(plain(decoder, Bytes(5000, 0x5A), out) == Result::Damaged, "payload that is no JPEG reported");
    check(out.guardsIntact(), "refused and damaged pictures stay inside the target");
    check(plain(decoder, good, out) == Result::Decoded, "decoder usable after refused and damaged pictures");
    auto padded = good; padded.insert(padded.end(), 777, 0);
    check(plain(decoder, padded, out) == Result::Decoded, "padding after the picture is ignored");

    uint32_t seed = 99; unsigned decoded = 0, damaged = 0;
    for (int run = 0; run < 400; ++run) {
        auto broken = good;
        for (int k = 0; k < 1 + run % 6; ++k) { seed = seed * 1664525u + 1013904223u; broken[2 + (seed >> 4) % (run % 2 ? 700 : broken.size() - 2)] = uint8_t(seed >> 24); }
        const auto result = plain(decoder, broken, out);
        decoded += result == Result::Decoded; damaged += result == Result::Damaged;
    }
    check(out.guardsIntact() && plain(decoder, good, out) == Result::Decoded,
        "400 randomly corrupted payloads stay bounded (decoded " + std::to_string(decoded) + ", damaged " + std::to_string(damaged) + ")");

    if (argc > 1 && std::strcmp(argv[1], "bench") == 0) { bench("4:2:2", k422, 30); bench("4:2:0", k420, 30); }
    std::printf("%s failures=%d\n", failures ? "FAILED" : "OK", failures);
    return failures ? 1 : 0;
}
