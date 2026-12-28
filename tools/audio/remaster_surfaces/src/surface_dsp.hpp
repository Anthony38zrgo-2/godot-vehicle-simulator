#pragma once

#include "dsp_core.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

namespace surface_dsp {

struct Rng {
    uint64_t state;
    explicit Rng(uint64_t seed) : state(seed ? seed : 0x50F4CE123456789ULL) {}
    double uniform01() {
        state ^= state >> 12;
        state ^= state << 25;
        state ^= state >> 27;
        return static_cast<double>((state * 0x2545F4914F6CDD1DULL) >> 11) * (1.0 / 9007199254740992.0);
    }
    double range(double lo, double hi) { return lo + (hi - lo) * uniform01(); }
};

// Periodic equal-power crossfade bake: guarantees seamless wrap with zero click!
inline std::vector<double> bake_seamless_loop(const std::vector<double>& in, int sr, double fade_ms = 60.0) {
    const size_t fade = std::min<size_t>(in.size() / 6, static_cast<size_t>(sr * fade_ms * 0.001));
    if (fade < 8 || in.size() <= fade * 2) return in;
    const size_t body = in.size() - fade;
    std::vector<double> out(body);
    for (size_t i = 0; i < body; ++i) out[i] = in[i];
    for (size_t i = 0; i < fade; ++i) {
        double t = static_cast<double>(i) / static_cast<double>(fade - 1);
        double w_in = std::sin(0.5 * dsp::kPi * t);
        double w_tail = std::cos(0.5 * dsp::kPi * t);
        out[i] = in[i] * w_in + in[body + i] * w_tail;
    }
    return out;
}

// Periodic granular micro-impact layer (stones, gravel spray, asphalt grain, snow crystals).
// Every grain wraps modulo N so the output is 100% periodic and click-free.
inline std::vector<double> generate_granular_layer(
    size_t n,
    int sr,
    double rate_hz,       // average grains per second
    double f_lo,          // min grain center freq Hz
    double f_hi,          // max grain center freq Hz
    double attack_ms,     // grain rise time (0.3ms sharp stone, 2.5ms soft snow crunch)
    double decay_ms_lo,
    double decay_ms_hi,
    uint64_t seed
) {
    std::vector<double> out(n, 0.0);
    Rng rng(seed);
    const double dur = static_cast<double>(n) / static_cast<double>(sr);
    const int num_grains = std::max(8, static_cast<int>(std::llround(rate_hz * dur)));

    for (int g = 0; g < num_grains; ++g) {
        const size_t start = static_cast<size_t>(rng.uniform01() * static_cast<double>(n)) % n;
        const double freq = rng.range(f_lo, f_hi);
        const double decay_s = rng.range(decay_ms_lo, decay_ms_hi) * 0.001;
        const double atk_s = std::max(0.00015, attack_ms * 0.001);
        const double amp = rng.range(0.35, 1.0) * ((rng.uniform01() < 0.15) ? 1.5 : 1.0);
        const double phase0 = rng.range(0.0, dsp::kTwoPi);
        const size_t len = std::min<size_t>(n, static_cast<size_t>(std::ceil((atk_s + 5.0 * decay_s) * sr)));

        const double w = dsp::kTwoPi * freq / static_cast<double>(sr);
        for (size_t i = 0; i < len; ++i) {
            double t = static_cast<double>(i) / static_cast<double>(sr);
            double env = (1.0 - std::exp(-t / atk_s)) * std::exp(-t / decay_s);
            // Mix resonant tone + noise burst for organic tactile impact
            double noise = rng.range(-1.0, 1.0);
            double tone = std::sin(w * static_cast<double>(i) + phase0);
            double sample = amp * env * (0.45 * tone + 0.55 * noise);
            out[(start + i) % n] += sample;
        }
    }
    return out;
}

// Band-limited periodic colored noise layer (for powdery snow hiss, sand sizzle, asphalt fine grain)
inline std::vector<double> generate_band_noise(
    size_t n,
    int sr,
    double hpf_hz,
    double lpf_hz,
    uint64_t seed
) {
    std::vector<double> x(n, 0.0);
    Rng rng(seed);
    for (size_t i = 0; i < n; ++i) x[i] = rng.range(-1.0, 1.0);
    x = dsp::filter_circular(x, dsp::Biquad::make_hpf(sr, hpf_hz, 0.707));
    x = dsp::filter_circular(x, dsp::Biquad::make_lpf(sr, lpf_hz, 0.707));
    return x;
}

// Slow periodic amplitude modulation (natural organic undulation of tire-road contact)
inline std::vector<double> extract_slow_envelope(const std::vector<double>& x, int sr, double cutoff_hz = 12.0) {
    std::vector<double> rect(x.size());
    for (size_t i = 0; i < x.size(); ++i) rect[i] = std::abs(x[i]);
    auto env = dsp::filter_circular(rect, dsp::Biquad::make_lpf(sr, cutoff_hz, 0.707));
    double mean = 0.0;
    for (double v : env) mean += v;
    mean /= std::max<size_t>(env.size(), 1);
    if (mean < 1e-9) mean = 1.0;
    for (double& v : env) v = std::clamp(0.60 + 0.40 * (v / mean), 0.45, 1.55);
    return env;
}

// Add layer scaled to rel_mix * rms(base)
inline void add_scaled_layer(std::vector<double>& base, const std::vector<double>& layer, double rel_mix) {
    if (rel_mix <= 1e-6 || base.size() != layer.size()) return;
    double b_rms = dsp::compute_rms(base);
    double l_rms = dsp::compute_rms(layer);
    if (l_rms < 1e-12 || b_rms < 1e-12) return;
    double g = (b_rms * rel_mix) / l_rms;
    for (size_t i = 0; i < base.size(); ++i) base[i] += layer[i] * g;
}

// Blend secondary loop stretched/wrapped periodically onto base length
inline std::vector<double> tile_to_length(const std::vector<double>& src, size_t target_n) {
    std::vector<double> out(target_n, 0.0);
    if (src.empty()) return out;
    for (size_t i = 0; i < target_n; ++i) out[i] = src[i % src.size()];
    return out;
}

// Normalize to target RMS dBFS with soft-knee peak ceiling at -1.0 dBFS (0.891) -> guaranteed 0 clipping!
inline void finalize_surface_loop(std::vector<double>& x, int sr, double target_rms_db) {
    dsp::remove_dc(x);
    double target_rms = dsp::db_to_lin(target_rms_db);
    double cur_rms = dsp::compute_rms(x);
    if (cur_rms > 1e-9) {
        double g = target_rms / cur_rms;
        for (double& v : x) v *= g;
    }
    // Soft-knee true-peak safety limiter: knee -2.8 dBFS (0.72), ceiling -1.05 dBFS (0.886)
    constexpr double kKnee = 0.72;
    constexpr double kCeil = 0.886;
    for (double& v : x) {
        double a = std::abs(v);
        if (a > kKnee) {
            double ex = a - kKnee;
            double shaped = kKnee + (kCeil - kKnee) * std::tanh(ex / (kCeil - kKnee));
            v = (v >= 0.0) ? shaped : -shaped;
        }
    }
    dsp::ensure_seamless_loop(x, sr, 4.0);
}

} // namespace surface_dsp
