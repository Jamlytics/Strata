// ggml-cpu dot A/B on this PC (Ryzen 9 9950X, Zen 5), three builds of the same pinned ggml commit, all with GCC 15.3.0:
//   base   = build-rdna3            : ggml's -march=native dropped by the Nix cc-wrapper -> scalar _generic dots
//   isa    = build-rdna3-znver5     : ISA switches + -mtune=znver5  (what the patch builds)
//   nomtune= same ISA switches, no -mtune (isolate what -mtune contributes)
// Types are those this PC's IQ3_XXS pack actually carries (native_experts.txt): gu 16/17/21/22, down 20.
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <chrono>
#include <vector>

typedef void (*dot_t)(int, float *, size_t, const uint8_t *, size_t, const uint8_t *, size_t, int);
extern "C" void ggml_vec_dot_iq2_xxs_q8_K(int, float *, size_t, const uint8_t *, size_t, const uint8_t *, size_t, int);
extern "C" void ggml_vec_dot_iq2_s_q8_K(int, float *, size_t, const uint8_t *, size_t, const uint8_t *, size_t, int);
extern "C" void ggml_vec_dot_iq3_s_q8_K(int, float *, size_t, const uint8_t *, size_t, const uint8_t *, size_t, int);
extern "C" void ggml_vec_dot_iq4_nl_q8_0(int, float *, size_t, const uint8_t *, size_t, const uint8_t *, size_t, int);
extern "C" void ggml_vec_dot_q8_0_q8_0(int, float *, size_t, const uint8_t *, size_t, const uint8_t *, size_t, int);
extern "C" int ggml_cpu_has_avx2(void);
extern "C" int ggml_cpu_has_avx512(void);

int main(int argc, char ** argv) {
    const int n      = argc > 1 ? atoi(argv[1]) : 2560;                 // weights in one expert row (this model: 2560)
    const size_t stride = (size_t) n * 17 / 16;                         // bigger than every row size below
    const size_t target = argc > 2 ? (size_t) atol(argv[2]) : (size_t) 256 << 20;
    const int rows = (int) (target / stride);

    std::vector<uint8_t> w(stride * rows + 256), a((size_t) n * 17 / 16 + 256);
    uint64_t s = 0x9E3779B97F4A7C15ull;
    auto rnd = [&] { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return (uint8_t) (s >> 24); };
    for (auto & b : w) b = rnd();
    for (auto & b : a) b = rnd();

    printf("ggml runtime says: avx2=%d avx512=%d   n=%d  rows=%d  %.0f MiB of weight rows\n",
           ggml_cpu_has_avx2(), ggml_cpu_has_avx512(), n, rows, (double) w.size() / 1048576.0);

    const struct { const char * name; dot_t fn; } cases[] = {
        {"iq2_xxs_q8_K", ggml_vec_dot_iq2_xxs_q8_K},   // pack gu_type 17
        {"iq2_s_q8_K",   ggml_vec_dot_iq2_s_q8_K},     // pack gu_type 22
        {"iq3_s_q8_K",   ggml_vec_dot_iq3_s_q8_K},     // pack gu_type 21
        {"iq4_nl_q8_0",  ggml_vec_dot_iq4_nl_q8_0},    // pack d_type 20
        {"q8_0_q8_0",    ggml_vec_dot_q8_0_q8_0},
    };

    for (const auto & c : cases) {
        float acc = 0.f;
        double best = 1e30;
        for (int trial = 0; trial < 3; ++trial) {
            float out = 0.f;
            auto t0 = std::chrono::steady_clock::now();
            for (int r = 0; r < rows; ++r) {
                c.fn(n, &out, 0, w.data() + (size_t) r * stride, 0, a.data(), 0, 1);
                acc += out;
            }
            double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
            if (ms < best) best = ms;
        }
        volatile float keep = acc; (void) keep;
        printf("  %-14s %7.3f ms per %d-weight row   %7.0f Mweight/s\n", c.name, best / rows, n, (double) n * rows / best / 1000.0);
    }
    return 0;
}
