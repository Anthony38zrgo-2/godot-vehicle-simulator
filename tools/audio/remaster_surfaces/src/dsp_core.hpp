#pragma once

#include <algorithm>
#include <cmath>
#include <complex>
#include <cstdint>
#include <numeric>
#include <vector>

namespace dsp {

constexpr double kPi = 3.14159265358979323846;
constexpr double kTwoPi = 2.0 * kPi;

inline double db_to_lin(double db) { return std::pow(10.0, db / 20.0); }
inline double lin_to_db(double lin) { return 20.0 * std::log10(std::max(lin, 1e-12)); }

// Modified Bessel function I0 for Kaiser window
inline double bessel_i0(double x) {
    double sum = 1.0;
    double term = 1.0;
    double y = 0.25 * x * x;
    for (int k = 1; k < 25; ++k) {
        term *= y / (k * k);
        sum += term;
        if (term < 1e-12 * sum) break;
    }
    return sum;
}

// Periodic windowed-sinc resampler: preserves exact loop continuity!
inline std::vector<double> resample_periodic_sinc(
    const std::vector<double>& in,
    int src_sr,
    int dst_sr,
    int half_taps = 32
) {
    if (src_sr == dst_sr || in.empty()) return in;
    const size_t n_in = in.size();
    const double ratio = static_cast<double>(dst_sr) / static_cast<double>(src_sr);
    const size_t n_out = static_cast<size_t>(std::llround(static_cast<double>(n_in) * ratio));
    std::vector<double> out(n_out, 0.0);

    const double cutoff = std::min(1.0, ratio) * 0.94;
    const double beta = 7.0;
    const double inv_i0_beta = 1.0 / bessel_i0(beta);

    for (size_t i = 0; i < n_out; ++i) {
        const double src_pos = static_cast<double>(i) * static_cast<double>(n_in) / static_cast<double>(n_out);
        const int64_t center = static_cast<int64_t>(std::floor(src_pos));
        double acc = 0.0;
        double wsum = 0.0;
        for (int k = -half_taps; k <= half_taps; ++k) {
            const int64_t idx = center + k;
            const double dx = src_pos - static_cast<double>(idx);
            const double u = dx / static_cast<double>(half_taps);
            if (std::abs(u) >= 1.0) continue;
            const double win = bessel_i0(beta * std::sqrt(std::max(0.0, 1.0 - u * u))) * inv_i0_beta;
            const double x = kPi * cutoff * dx;
            const double sinc = (std::abs(x) < 1e-12) ? 1.0 : (std::sin(x) / x);
            const double w = sinc * win * cutoff;
            int64_t wrapped = idx % static_cast<int64_t>(n_in);
            if (wrapped < 0) wrapped += static_cast<int64_t>(n_in);
            acc += in[static_cast<size_t>(wrapped)] * w;
            wsum += w;
        }
        out[i] = (std::abs(wsum) > 1e-12) ? (acc / wsum) : 0.0;
    }
    return out;
}

inline void remove_dc(std::vector<double>& x) {
    if (x.empty()) return;
    double mean = std::accumulate(x.begin(), x.end(), 0.0) / static_cast<double>(x.size());
    for (double& v : x) v -= mean;
}

inline double compute_rms(const std::vector<double>& x) {
    if (x.empty()) return 0.0;
    double s = 0.0;
    for (double v : x) s += v * v;
    return std::sqrt(s / static_cast<double>(x.size()));
}

inline double compute_peak(const std::vector<double>& x) {
    double p = 0.0;
    for (double v : x) p = std::max(p, std::abs(v));
    return p;
}

struct Biquad {
    double b0 = 1.0, b1 = 0.0, b2 = 0.0;
    double a1 = 0.0, a2 = 0.0;
    double z1 = 0.0, z2 = 0.0;

    void reset() { z1 = 0.0; z2 = 0.0; }

    double process(double x) {
        double y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        return y;
    }

    static Biquad make_hpf(double sr, double f0, double q = 0.70710678) {
        Biquad b;
        double w0 = kTwoPi * std::clamp(f0, 5.0, sr * 0.45) / sr;
        double c = std::cos(w0), s = std::sin(w0);
        double alpha = s / (2.0 * q);
        double a0 = 1.0 + alpha;
        b.b0 = ((1.0 + c) * 0.5) / a0;
        b.b1 = (-(1.0 + c)) / a0;
        b.b2 = ((1.0 + c) * 0.5) / a0;
        b.a1 = (-2.0 * c) / a0;
        b.a2 = (1.0 - alpha) / a0;
        return b;
    }

    static Biquad make_lpf(double sr, double f0, double q = 0.70710678) {
        Biquad b;
        double w0 = kTwoPi * std::clamp(f0, 5.0, sr * 0.45) / sr;
        double c = std::cos(w0), s = std::sin(w0);
        double alpha = s / (2.0 * q);
        double a0 = 1.0 + alpha;
        b.b0 = ((1.0 - c) * 0.5) / a0;
        b.b1 = (1.0 - c) / a0;
        b.b2 = ((1.0 - c) * 0.5) / a0;
        b.a1 = (-2.0 * c) / a0;
        b.a2 = (1.0 - alpha) / a0;
        return b;
    }

    static Biquad make_bpf(double sr, double f0, double q = 1.0) {
        Biquad b;
        double w0 = kTwoPi * std::clamp(f0, 5.0, sr * 0.45) / sr;
        double c = std::cos(w0), s = std::sin(w0);
        double alpha = s / (2.0 * q);
        double a0 = 1.0 + alpha;
        b.b0 = alpha / a0;
        b.b1 = 0.0;
        b.b2 = -alpha / a0;
        b.a1 = (-2.0 * c) / a0;
        b.a2 = (1.0 - alpha) / a0;
        return b;
    }

    static Biquad make_peak(double sr, double f0, double q, double gain_db) {
        Biquad b;
        double A = std::pow(10.0, gain_db / 40.0);
        double w0 = kTwoPi * std::clamp(f0, 5.0, sr * 0.45) / sr;
        double c = std::cos(w0), s = std::sin(w0);
        double alpha = s / (2.0 * q);
        double a0 = 1.0 + alpha / A;
        b.b0 = (1.0 + alpha * A) / a0;
        b.b1 = (-2.0 * c) / a0;
        b.b2 = (1.0 - alpha * A) / a0;
        b.a1 = (-2.0 * c) / a0;
        b.a2 = (1.0 - alpha / A) / a0;
        return b;
    }

    static Biquad make_low_shelf(double sr, double f0, double slope, double gain_db) {
        Biquad b;
        double A = std::pow(10.0, gain_db / 40.0);
        double w0 = kTwoPi * std::clamp(f0, 5.0, sr * 0.45) / sr;
        double c = std::cos(w0), s = std::sin(w0);
        double alpha = s * 0.5 * std::sqrt((A + 1.0 / A) * (1.0 / slope - 1.0) + 2.0);
        double two_sqrtA_alpha = 2.0 * std::sqrt(A) * alpha;
        double a0 = (A + 1.0) + (A - 1.0) * c + two_sqrtA_alpha;
        b.b0 = (A * ((A + 1.0) - (A - 1.0) * c + two_sqrtA_alpha)) / a0;
        b.b1 = (2.0 * A * ((A - 1.0) - (A + 1.0) * c)) / a0;
        b.b2 = (A * ((A + 1.0) - (A - 1.0) * c - two_sqrtA_alpha)) / a0;
        b.a1 = (-2.0 * ((A - 1.0) + (A + 1.0) * c)) / a0;
        b.a2 = ((A + 1.0) + (A - 1.0) * c - two_sqrtA_alpha) / a0;
        return b;
    }

    static Biquad make_high_shelf(double sr, double f0, double slope, double gain_db) {
        Biquad b;
        double A = std::pow(10.0, gain_db / 40.0);
        double w0 = kTwoPi * std::clamp(f0, 5.0, sr * 0.45) / sr;
        double c = std::cos(w0), s = std::sin(w0);
        double alpha = s * 0.5 * std::sqrt((A + 1.0 / A) * (1.0 / slope - 1.0) + 2.0);
        double two_sqrtA_alpha = 2.0 * std::sqrt(A) * alpha;
        double a0 = (A + 1.0) - (A - 1.0) * c + two_sqrtA_alpha;
        b.b0 = (A * ((A + 1.0) + (A - 1.0) * c + two_sqrtA_alpha)) / a0;
        b.b1 = (-2.0 * A * ((A - 1.0) + (A + 1.0) * c)) / a0;
        b.b2 = (A * ((A + 1.0) + (A - 1.0) * c - two_sqrtA_alpha)) / a0;
        b.a1 = (2.0 * ((A - 1.0) - (A + 1.0) * c)) / a0;
        b.a2 = ((A + 1.0) - (A - 1.0) * c - two_sqrtA_alpha) / a0;
        return b;
    }
};

// Apply biquad periodically (warm-up pass through the loop tail so start/end states match!)
inline std::vector<double> filter_circular(const std::vector<double>& in, Biquad bq) {
    if (in.empty()) return {};
    bq.reset();
    const size_t n = in.size();
    const size_t warmup = std::min<size_t>(n, 16384);
    for (size_t i = n - warmup; i < n; ++i) {
        (void)bq.process(in[i]);
    }
    std::vector<double> out(n);
    for (size_t i = 0; i < n; ++i) {
        out[i] = bq.process(in[i]);
    }
    return out;
}

// Compute single DFT bin (magnitude + phase) at exact frequency Hz over the whole loop
inline std::complex<double> dft_at_freq(const std::vector<double>& x, double sr, double freq_hz) {
    const size_t n = x.size();
    const double w = kTwoPi * freq_hz / sr;
    double re = 0.0, im = 0.0;
    for (size_t i = 0; i < n; ++i) {
        double ang = w * static_cast<double>(i);
        re += x[i] * std::cos(ang);
        im -= x[i] * std::sin(ang);
    }
    double scale = 2.0 / static_cast<double>(n);
    return {re * scale, im * scale};
}

// Estimate true recorded firing frequency near expected_f0 (flat-4 order 2 = 2 * RPM / 60),
// quantized to an exact integer number of cycles over the loop so additive synthesis is 100% click-free.
inline double estimate_loop_locked_firing_hz(
    const std::vector<double>& x,
    double sr,
    double expected_f0
) {
    const double dur = static_cast<double>(x.size()) / sr;
    const double df = 1.0 / dur;
    // Search +-35% around expected firing frequency using harmonic comb score (0.5x, 1x, 2x, 3x, 4x)
    const double f_min = std::max(20.0, expected_f0 * 0.65);
    const double f_max = expected_f0 * 1.45;
    int k_min = std::max(4, static_cast<int>(std::floor(f_min / df)));
    int k_max = static_cast<int>(std::ceil(f_max / df));

    double best_score = -1.0;
    int best_k = std::max(4, static_cast<int>(std::llround(expected_f0 / df)));

    for (int k = k_min; k <= k_max; ++k) {
        double f = static_cast<double>(k) * df;
        double score = 0.0;
        const double mults[5] = {0.5, 1.0, 2.0, 3.0, 4.0};
        const double wts[5] = {0.45, 1.0, 0.85, 0.55, 0.35};
        for (int m = 0; m < 5; ++m) {
            double fm = f * mults[m];
            if (fm < sr * 0.45) {
                score += wts[m] * std::abs(dft_at_freq(x, sr, fm));
            }
        }
        // Slight Gaussian prior toward expected_f0 so we don't jump an octave
        double rel = (f - expected_f0) / std::max(expected_f0, 1.0);
        score *= std::exp(-2.5 * rel * rel);
        if (score > best_score) {
            best_score = score;
            best_k = k;
        }
    }
    return static_cast<double>(best_k) * df;
}

// Extract normalized periodic combustion pulse envelope [~0.35 .. ~1.35] so additive layers breathe naturally
inline std::vector<double> extract_pulse_envelope(const std::vector<double>& x, double sr, double f_fire) {
    // Bandpass around 0.7*f_fire .. 3.5*f_fire to capture combustion rhythm
    auto bp = filter_circular(x, Biquad::make_hpf(sr, std::max(25.0, f_fire * 0.55), 0.707));
    bp = filter_circular(bp, Biquad::make_lpf(sr, std::min(sr * 0.4, f_fire * 4.5), 0.707));

    std::vector<double> rect(bp.size());
    for (size_t i = 0; i < bp.size(); ++i) rect[i] = std::abs(bp[i]);

    // Smooth with circular LPF at ~2.2 * f_fire
    auto env = filter_circular(rect, Biquad::make_lpf(sr, std::min(sr * 0.2, std::max(20.0, f_fire * 2.2)), 0.707));
    double mean = std::accumulate(env.begin(), env.end(), 0.0) / std::max<size_t>(env.size(), 1);
    if (mean < 1e-9) mean = 1.0;

    std::vector<double> out(env.size());
    for (size_t i = 0; i < env.size(); ++i) {
        double norm = env[i] / mean;
        // Softly bounded modulation so it adds organic breathing without pumping
        out[i] = std::clamp(0.65 + 0.35 * norm, 0.45, 1.45);
    }
    return out;
}

// Gentle combustion pulse transient expander (restores punch to squashed loops)
inline std::vector<double> apply_pulse_expander(
    const std::vector<double>& x,
    double sr,
    double amount // 0.0 = off, 0.25 = classic subtle punch
) {
    if (amount <= 1e-6 || x.empty()) return x;
    const size_t n = x.size();
    std::vector<double> rect(n);
    for (size_t i = 0; i < n; ++i) rect[i] = std::abs(x[i]);

    auto fast_env = filter_circular(rect, Biquad::make_lpf(sr, 120.0, 0.707));
    auto slow_env = filter_circular(rect, Biquad::make_lpf(sr, 18.0, 0.707));

    std::vector<double> out(n);
    for (size_t i = 0; i < n; ++i) {
        double ratio = fast_env[i] / std::max(slow_env[i], 1e-5);
        double gain = std::pow(std::clamp(ratio, 0.5, 2.0), amount);
        out[i] = x[i] * gain;
    }
    return out;
}

// Asymmetric warm analog-style saturation (generates even + odd harmonics organically)
inline double warm_saturate(double x, double drive, double bias) {
    if (drive <= 1e-6) return x;
    double y = std::tanh(drive * x + bias) - std::tanh(bias);
    double norm = drive / (1.0 - std::tanh(bias) * std::tanh(bias));
    return y / std::max(norm, 1e-6);
}

// Circular seam safety check: tiny 2 ms crossfade at wrap boundary only if needed
inline void ensure_seamless_loop(std::vector<double>& x, int sr, double fade_ms = 2.5) {
    const size_t n = x.size();
    const size_t fade = std::min<size_t>(n / 16, static_cast<size_t>(sr * fade_ms * 0.001));
    if (fade < 4) return;
    // Blend the last `fade` samples smoothly toward the start continuity
    double jump = x[0] - x[n - 1];
    if (std::abs(jump) < 1e-4) return;
    for (size_t i = 0; i < fade; ++i) {
        double t = static_cast<double>(i) / static_cast<double>(fade);
        double w = 0.5 * (1.0 - std::cos(kPi * t)); // 0 -> 1
        x[n - fade + i] += jump * w * 0.5;
        x[i] -= jump * (1.0 - w) * 0.5;
    }
}

struct SpectralStats {
    double peak_db = -99.0;
    double rms_db = -99.0;
    double crest_db = 0.0;
    double band_sub = 0.0;    // 20-80 Hz (%)
    double band_low = 0.0;    // 80-250 Hz (%)
    double band_mid = 0.0;    // 250-1000 Hz (%)
    double band_himid = 0.0;  // 1000-4000 Hz (%)
    double band_high = 0.0;   // 4000-22050 Hz (%)
};

// Simple radix-2 FFT for spectral diagnostics
inline void fft_inplace(std::vector<std::complex<double>>& a) {
    const size_t n = a.size();
    for (size_t i = 1, j = 0; i < n; ++i) {
        size_t bit = n >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j ^= bit;
        if (i < j) std::swap(a[i], a[j]);
    }
    for (size_t len = 2; len <= n; len <<= 1) {
        double ang = -kTwoPi / static_cast<double>(len);
        std::complex<double> wlen(std::cos(ang), std::sin(ang));
        for (size_t i = 0; i < n; i += len) {
            std::complex<double> w(1.0, 0.0);
            for (size_t j = 0; j < len / 2; ++j) {
                auto u = a[i + j];
                auto v = a[i + j + len / 2] * w;
                a[i + j] = u + v;
                a[i + j + len / 2] = u - v;
                w *= wlen;
            }
        }
    }
}

inline SpectralStats analyze_signal(const std::vector<double>& x, int sr) {
    SpectralStats st;
    double peak = compute_peak(x);
    double rms = compute_rms(x);
    st.peak_db = lin_to_db(peak);
    st.rms_db = lin_to_db(rms);
    st.crest_db = st.peak_db - st.rms_db;

    size_t nfft = 1;
    while (nfft < x.size() && nfft < 65536) nfft <<= 1;
    if (nfft < x.size()) nfft <<= 1;
    std::vector<std::complex<double>> buf(nfft, {0.0, 0.0});
    const size_t m = std::min(x.size(), nfft);
    for (size_t i = 0; i < m; ++i) {
        double win = 0.5 * (1.0 - std::cos(kTwoPi * static_cast<double>(i) / static_cast<double>(m)));
        buf[i] = {x[i] * win, 0.0};
    }
    fft_inplace(buf);

    double tot = 1e-18;
    double b0 = 0, b1 = 0, b2 = 0, b3 = 0, b4 = 0;
    for (size_t k = 1; k <= nfft / 2; ++k) {
        double f = static_cast<double>(k) * static_cast<double>(sr) / static_cast<double>(nfft);
        double p = std::norm(buf[k]);
        if (f < 20.0) continue;
        tot += p;
        if (f < 80.0) b0 += p;
        else if (f < 250.0) b1 += p;
        else if (f < 1000.0) b2 += p;
        else if (f < 4000.0) b3 += p;
        else b4 += p;
    }
    st.band_sub = 100.0 * b0 / tot;
    st.band_low = 100.0 * b1 / tot;
    st.band_mid = 100.0 * b2 / tot;
    st.band_himid = 100.0 * b3 / tot;
    st.band_high = 100.0 * b4 / tot;
    return st;
}

} // namespace dsp
