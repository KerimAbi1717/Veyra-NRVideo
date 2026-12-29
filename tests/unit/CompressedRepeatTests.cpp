// MJPEG picture numbers for the 60->30 grid (CompressedRepeat.h).
// With arguments "<width> <height> <gray file>": replays decoded luma, prints each verdict.
#include "veyra/engine/CaptureHalfRate.h"
#include "veyra/pipeline/CompressedRepeat.h"
#include <algorithm>
#include <array>
#include <cstdio>
#include <functional>
#include <random>
#include <string>

using veyra::engine::CaptureHalfRate;
using veyra::pipeline::CompressedRepeatDetector;
using veyra::pipeline::lumaBlockSums;

static int failures = 0;
static void check(bool ok, const char* what) { std::printf("%s: %s\n", ok ? "ok" : "FAIL", what); failures += !ok; }

namespace {
constexpr unsigned W = 1920, H = 1080;
constexpr int64_t kSlot = 166667;

// Block sums of picture n: a moving gradient, `moving` of the blocks change per
// picture; `noise` = largest per-block mean error (levels) of one encode.
std::vector<uint16_t> blocks(int n, double noise, std::mt19937& rng, double moving = 1) {
    std::vector<uint16_t> v(size_t(W / 8) * (H / 8));
    std::uniform_real_distribution<double> error(-noise, noise);
    for (size_t i = 0; i < v.size(); ++i) {
        const int phase = double(i % 1000) < moving * 1000 ? n * 7 : 0;
        v[i] = uint16_t(64 * (40 + (int(i) * 13 + phase) % 150 + error(rng)));
    }
    return v;
}
struct Run { int kept = 0, second = 0, lateSecond = 0, missed = 0; uint64_t shifts = 0; };
// pictureAt: transport sample -> picture shown.
Run run(const std::function<int(int)>& pictureAt, int samples, double noise, bool numbers, double moving = 1) {
    std::mt19937 rng(7); CompressedRepeatDetector detector; CaptureHalfRate sampler; Run r; int last = -1;
    for (int s = 0; s < samples; ++s) {
        const int picture = pictureAt(s);
        auto sums = blocks(picture, noise, rng, moving);
        const uint64_t id = numbers ? detector.observe(sums).id : 0;
        if (!sampler.accept(s * kSlot, kSlot, false, numbers ? &id : nullptr, uint64_t(s + 1))) continue;
        ++r.kept;
        const bool second = s > 0 && pictureAt(s - 1) == picture;
        r.second += second; r.lateSecond += second && s > samples / 2;
        if (last >= 0 && picture > last + 1) r.missed += picture - last - 1;
        last = picture;
    }
    r.shifts = sampler.shifts();
    return r;
}
int replay(unsigned width, unsigned height, const char* path) {
    FILE* file = std::fopen(path, "rb"); if (!file) return 2;
    std::vector<uint8_t> luma(size_t(width) * height); std::vector<uint16_t> sums; CompressedRepeatDetector detector;
    for (int n = 0; std::fread(luma.data(), 1, luma.size(), file) == luma.size(); ++n) {
        lumaBlockSums(luma.data(), width, width, height, sums);
        const auto r = detector.observe(sums);
        std::printf("%d repeat=%d changed=%zu limit=%zu\n", n, r.repeat, r.changed, r.limit);
    }
    std::fclose(file); return 0;
}
}

int main(int argc, char** argv) {
    if (argc == 4) return replay(unsigned(std::stoul(argv[1])), unsigned(std::stoul(argv[2])), argv[3]);

    {
        std::vector<uint8_t> luma(24 * 17, 0); std::vector<uint16_t> sums;
        for (unsigned y = 0; y < 8; ++y) for (unsigned x = 8; x < 16; ++x) luma[y * 24 + x] = 255;
        lumaBlockSums(luma.data(), 24, 20, 17, sums);
        check(sums.size() == 4 && sums[0] == 0 && sums[1] == 16320 && sums[2] == 0 && sums[3] == 0, "block sums cover whole blocks only");
    }
    // The first sample is a second copy, so the grid starts on the wrong one.
    const auto wrongPhase = [](int s) { return (s + 1) / 2; };
    const auto blind = run(wrongPhase, 1200, .5, false), numbered = run(wrongPhase, 1200, .5, true);
    check(blind.kept == 600 && blind.lateSecond >= 299, "without numbers the grid stays on second copies (+16.7 ms)");
    check(numbered.shifts == 1 && numbered.second <= 5 && numbered.lateSecond == 0 && numbered.missed == 0, "with numbers it moves to first copies once");
    // One three-slot game frame flips the parity of everything after it.
    const auto hitch = [](int s) { return s < 101 ? s / 2 : (s - 1) / 2; };
    check(run(hitch, 1200, .5, false).lateSecond >= 299, "a game hitch strands the blind grid on second copies");
    const auto recovered = run(hitch, 1200, .5, true);
    check(recovered.lateSecond == 0 && recovered.missed == 0, "numbers follow the hitch without losing a picture");
    const auto noisy = run(wrongPhase, 1200, 1.2, true);
    check(noisy.lateSecond == 0 && noisy.missed == 0, "re-quantised repeats are still repeats");
    const auto small = run(wrongPhase, 1200, .5, true, .01);
    check(small.lateSecond == 0 && small.missed == 0, "motion in 1 % of the blocks is enough");
    const auto sixty = run([](int s) { return s; }, 1200, .5, true);
    check(sixty.kept == 600 && sixty.shifts == 0, "60 fps content keeps the plain grid");
    const auto noise = run([](int) { return 0; }, 1200, .5, true);
    check(noise.kept >= 595 && noise.kept <= 601 && noise.shifts == 0, "a still picture is held on the grid");
    // Noise the detector cannot separate must behave like today's blind grid.
    const auto hopeless = run(wrongPhase, 1200, 2.5, true);
    check(hopeless.kept == 600 && hopeless.shifts == 0 && hopeless.missed == 0, "noise beyond the limit leaves the plain grid");
    // After violent motion a slow pan must not be swallowed as noise.
    const auto calm = [](int s) { return s / 2; };
    {
        std::mt19937 rng(3); CompressedRepeatDetector detector; int missed = 0;
        for (int s = 0; s < 240; ++s) {
            auto sums = blocks(calm(s), .5, rng, s < 120 ? 1 : .1);
            const auto r = detector.observe(sums);
            missed += s % 2 == 0 && s > 0 && r.repeat;
        }
        check(missed == 0, "a slow pan after violent motion is new at once");
    }
    // Picture numbers that call real pictures repeats (UGREEN 25854, 2026-12-29): the grid
    // must keep 30 per second and still leave second copies. startOdd = grid begins on them.
    const auto wrongCalls = [](bool skip, bool startOdd, double wrong) {
        std::mt19937 rng(11); std::uniform_real_distribution<double> chance(0, 1);
        CaptureHalfRate sampler; sampler.setSkipRepeats(skip);
        uint64_t id = 1; int shown = 0, worst = 0, last = 0, late = 0;
        for (int s = 0; s < 6000; ++s) {
            const int phase = s + (startOdd ? 1 : 0);
            if (phase % 2 == 0 && chance(rng) >= wrong) ++id;
            if (!sampler.accept(s * kSlot, kSlot, false, &id, uint64_t(s) + 1)) continue;
            ++shown; worst = std::max(worst, s - last); last = s; late += s > 200 && phase % 2;
        }
        std::printf("skip=%d startOdd=%d wrong=%.1f shown=%d worstGapSlots=%d late=%d\n", skip, startOdd, wrong, shown, worst, late);
        return std::array<int, 3>{shown, worst, late};
    };
    for (double wrong : {0.0, .2, .5, 1.0}) for (bool odd : {false, true}) {
        const auto r = wrongCalls(false, odd, wrong);
        check(r[0] >= 2999 && r[1] <= 2, "wrong repeat calls never drop a due picture");
        if (wrong < .6) check(r[2] == 0, "and the grid still ends on first copies");
    }
    check(wrongCalls(true, false, .5)[0] < 2700, "skipping on such calls is what dropped pictures");
    std::printf("failures=%d\n", failures);
    return failures ? 1 : 0;
}
