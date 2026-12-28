#include "dsp_core.hpp"
#include "game_sampler.hpp"
#include "sha256.hpp"
#include "wav_io.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <string>
#include <vector>

namespace fs = std::filesystem;

struct PartialSpec {
    double mult_of_fire; // 1.0 = firing freq (order 2 for flat-4), 0.5 = crank (order 1), 2.0 = order 4...
    double weight;
};

struct LayerPreset {
    std::string file;
    bool is_exhaust = false;
    double ref_rpm = 1100.0;
    double lower_rpm = 0.0;
    double upper_rpm = 1500.0;
    std::string mode = "continuous";
    double orig_gain = 0.4;
    double target_eff_rms = 0.16; // rms * gain in manifest (keeps game loudness calibrated)
    double target_wav_rms = 0.27; // healthy non-squashed WAV RMS

    // Classic Porsche 356B 2000 GS DSP parameters
    double hpf_hz = 32.0;
    double mud_cut_hz = 195.0;
    double mud_cut_db = -3.0;
    double mud_cut_q = 1.0;

    double body_hz = 95.0;
    double body_db = 2.0;
    double body_q = 0.9;

    double presence_hz = 1600.0;
    double presence_db = 4.0;
    double presence_q = 0.8;

    double air_shelf_hz = 3400.0;
    double air_shelf_db = 2.5;
    double lpf_hz = 9000.0; // classic warm roll-off

    // Phase-locked additive synthesis
    double additive_mix = 0.16; // relative RMS of additive layer vs original
    double mech_air_mix = 0.0;  // subtle air-cooled fan / intake texture (FE only)
    double mech_air_hz = 3400.0;
    std::vector<PartialSpec> partials;

    // Dynamics & warm classic saturation
    double pulse_expand = 0.20;
    double sat_low_drive = 1.15;
    double sat_mid_drive = 1.55;
    double sat_hi_drive = 2.10;
    double sat_mix = 0.22; // parallel warm harmonic glue
    double exciter_mix = 0.22; // organic 2nd/3rd harmonic exciter feeding 900Hz-4.2kHz
};

static std::vector<LayerPreset> build_classic_presets() {
    // Classic 1962 Porsche 356B 2000 GS Carrera 2 (air-cooled flat-4 boxer, 4-cam, dual carbs, classic sport muffler)
    // Warm, organic, woody/mechanical punch with restored midrange throat & classic presence (no harsh modern fizz).
    std::vector<LayerPreset> p;

    // --- ENGINE (FE_*) ---
    {
        LayerPreset s;
        s.file = "FE_Idle1.wav"; s.is_exhaust = false;
        s.ref_rpm = 1100; s.lower_rpm = 0; s.upper_rpm = 1500; s.mode = "idle";
        s.orig_gain = 0.4131; s.target_eff_rms = 0.160; s.target_wav_rms = 0.26;
        s.hpf_hz = 44.0;
        s.mud_cut_hz = 170.0; s.mud_cut_db = -3.8; s.mud_cut_q = 0.85;
        s.body_hz = 90.0; s.body_db = 0.8; s.body_q = 0.9;
        s.presence_hz = 1250.0; s.presence_db = 5.5; s.presence_q = 0.72;
        s.air_shelf_hz = 2600.0; s.air_shelf_db = 3.5; s.lpf_hz = 6800.0;
        s.additive_mix = 0.16;
        s.mech_air_mix = 0.035; s.mech_air_hz = 2600.0;
        s.partials = {
            {1.0, 0.45}, {2.0, 0.55}, {3.0, 0.50}, {4.0, 0.45},
            {6.0, 0.35}, {8.0, 0.28}, {10.0, 0.22}, {12.0, 0.18}, {16.0, 0.14}, {20.0, 0.10}
        };
        s.pulse_expand = 0.20;
        s.sat_low_drive = 1.15; s.sat_mid_drive = 1.65; s.sat_hi_drive = 2.10; s.sat_mix = 0.22;
        s.exciter_mix = 0.26;
        p.push_back(s);
    }
    {
        LayerPreset s;
        s.file = "FE_2k1.wav"; s.is_exhaust = false;
        s.ref_rpm = 1500; s.lower_rpm = 1100; s.upper_rpm = 3000; s.mode = "continuous";
        s.orig_gain = 0.3403; s.target_eff_rms = 0.160; s.target_wav_rms = 0.27;
        // FE_2k1 had 85.6% energy stuck in 80-250 Hz! Clean boxiness and restore classic boxer throat.
        s.hpf_hz = 42.0;
        s.mud_cut_hz = 195.0; s.mud_cut_db = -6.5; s.mud_cut_q = 0.75;
        s.body_hz = 95.0; s.body_db = 1.5; s.body_q = 0.9;
        s.presence_hz = 1400.0; s.presence_db = 6.5; s.presence_q = 0.70;
        s.air_shelf_hz = 2800.0; s.air_shelf_db = 4.0; s.lpf_hz = 7400.0;
        s.additive_mix = 0.20;
        s.mech_air_mix = 0.045; s.mech_air_hz = 3000.0;
        s.partials = {
            {1.0, 0.38}, {2.0, 0.50}, {3.0, 0.52}, {4.0, 0.48},
            {5.0, 0.36}, {6.0, 0.34}, {8.0, 0.28}, {10.0, 0.22}, {12.0, 0.18}, {16.0, 0.14}
        };
        s.pulse_expand = 0.24;
        s.sat_low_drive = 1.15; s.sat_mid_drive = 1.75; s.sat_hi_drive = 2.35; s.sat_mix = 0.25;
        s.exciter_mix = 0.30;
        p.push_back(s);
    }
    {
        LayerPreset s;
        s.file = "FE_4k1.wav"; s.is_exhaust = false;
        s.ref_rpm = 3000; s.lower_rpm = 1500; s.upper_rpm = 5000; s.mode = "continuous";
        s.orig_gain = 0.3279; s.target_eff_rms = 0.160; s.target_wav_rms = 0.27;
        s.hpf_hz = 45.0;
        s.mud_cut_hz = 220.0; s.mud_cut_db = -4.2; s.mud_cut_q = 0.85;
        s.body_hz = 105.0; s.body_db = 1.5; s.body_q = 0.95;
        s.presence_hz = 1650.0; s.presence_db = 6.5; s.presence_q = 0.70;
        s.air_shelf_hz = 3200.0; s.air_shelf_db = 4.2; s.lpf_hz = 8200.0;
        s.additive_mix = 0.21;
        s.mech_air_mix = 0.055; s.mech_air_hz = 3500.0;
        s.partials = {
            {1.0, 0.35}, {2.0, 0.52}, {3.0, 0.50}, {4.0, 0.46},
            {5.0, 0.36}, {6.0, 0.34}, {8.0, 0.28}, {10.0, 0.22}, {12.0, 0.16}
        };
        s.pulse_expand = 0.24;
        s.sat_low_drive = 1.15; s.sat_mid_drive = 1.80; s.sat_hi_drive = 2.40; s.sat_mix = 0.26;
        s.exciter_mix = 0.32;
        p.push_back(s);
    }
    {
        LayerPreset s;
        s.file = "FE_6k1.wav"; s.is_exhaust = false;
        s.ref_rpm = 5000; s.lower_rpm = 3000; s.upper_rpm = 7200; s.mode = "continuous";
        s.orig_gain = 0.2884; s.target_eff_rms = 0.160; s.target_wav_rms = 0.27;
        s.hpf_hz = 48.0;
        s.mud_cut_hz = 250.0; s.mud_cut_db = -3.8; s.mud_cut_q = 0.85;
        s.body_hz = 120.0; s.body_db = 1.5; s.body_q = 0.95;
        s.presence_hz = 1850.0; s.presence_db = 6.2; s.presence_q = 0.70;
        s.air_shelf_hz = 3600.0; s.air_shelf_db = 4.0; s.lpf_hz = 8800.0;
        s.additive_mix = 0.22;
        s.mech_air_mix = 0.060; s.mech_air_hz = 4000.0;
        s.partials = {
            {0.5, 0.18}, {1.0, 0.40}, {2.0, 0.55}, {3.0, 0.52},
            {4.0, 0.46}, {5.0, 0.36}, {6.0, 0.32}, {8.0, 0.24}, {10.0, 0.16}
        };
        s.pulse_expand = 0.25;
        s.sat_low_drive = 1.15; s.sat_mid_drive = 1.85; s.sat_hi_drive = 2.45; s.sat_mix = 0.26;
        s.exciter_mix = 0.32;
        p.push_back(s);
    }

    // --- EXHAUST (FX_*) ---
    {
        LayerPreset s;
        s.file = "FX_Idle1.wav"; s.is_exhaust = true;
        s.ref_rpm = 1100; s.lower_rpm = 0; s.upper_rpm = 1500; s.mode = "idle";
        s.orig_gain = 0.65; s.target_eff_rms = 0.180; s.target_wav_rms = 0.27;
        s.hpf_hz = 44.0;
        s.mud_cut_hz = 180.0; s.mud_cut_db = -2.2; s.mud_cut_q = 0.95;
        s.body_hz = 85.0; s.body_db = 1.2; s.body_q = 0.85;
        s.presence_hz = 1050.0; s.presence_db = 4.2; s.presence_q = 0.75;
        s.air_shelf_hz = 2400.0; s.air_shelf_db = 2.2; s.lpf_hz = 6400.0;
        s.additive_mix = 0.18;
        s.partials = {{0.5, 0.30}, {1.0, 0.65}, {1.5, 0.35}, {2.0, 0.55}, {3.0, 0.45}, {4.0, 0.36}, {6.0, 0.26}, {8.0, 0.18}};
        s.pulse_expand = 0.18;
        s.sat_low_drive = 1.25; s.sat_mid_drive = 1.65; s.sat_hi_drive = 2.00; s.sat_mix = 0.22;
        s.exciter_mix = 0.22;
        p.push_back(s);
    }
    {
        LayerPreset s;
        s.file = "FX_2k1.wav"; s.is_exhaust = true;
        s.ref_rpm = 1500; s.lower_rpm = 1100; s.upper_rpm = 3000; s.mode = "continuous";
        s.orig_gain = 0.65; s.target_eff_rms = 0.180; s.target_wav_rms = 0.27;
        s.hpf_hz = 44.0;
        s.mud_cut_hz = 190.0; s.mud_cut_db = -2.5; s.mud_cut_q = 0.95;
        s.body_hz = 90.0; s.body_db = 1.8; s.body_q = 0.85;
        s.presence_hz = 1200.0; s.presence_db = 4.5; s.presence_q = 0.75;
        s.air_shelf_hz = 2600.0; s.air_shelf_db = 2.4; s.lpf_hz = 6800.0;
        s.additive_mix = 0.19;
        s.partials = {{0.5, 0.28}, {1.0, 0.62}, {1.5, 0.36}, {2.0, 0.58}, {3.0, 0.48}, {4.0, 0.38}, {6.0, 0.28}, {8.0, 0.20}};
        s.pulse_expand = 0.20;
        s.sat_low_drive = 1.25; s.sat_mid_drive = 1.70; s.sat_hi_drive = 2.10; s.sat_mix = 0.24;
        s.exciter_mix = 0.24;
        p.push_back(s);
    }
    {
        LayerPreset s;
        s.file = "FX_4k1.wav"; s.is_exhaust = true;
        s.ref_rpm = 3000; s.lower_rpm = 1500; s.upper_rpm = 5000; s.mode = "continuous";
        s.orig_gain = 0.429; s.target_eff_rms = 0.210; s.target_wav_rms = 0.28;
        s.hpf_hz = 42.0;
        s.mud_cut_hz = 205.0; s.mud_cut_db = -3.8; s.mud_cut_q = 0.85;
        s.body_hz = 100.0; s.body_db = 2.2; s.body_q = 0.85;
        s.presence_hz = 1400.0; s.presence_db = 5.8; s.presence_q = 0.72;
        s.air_shelf_hz = 3000.0; s.air_shelf_db = 3.0; s.lpf_hz = 7600.0;
        s.additive_mix = 0.22;
        s.partials = {{0.5, 0.28}, {1.0, 0.62}, {1.5, 0.36}, {2.0, 0.60}, {3.0, 0.52}, {4.0, 0.42}, {5.0, 0.32}, {6.0, 0.26}, {8.0, 0.18}};
        s.pulse_expand = 0.24;
        s.sat_low_drive = 1.25; s.sat_mid_drive = 1.80; s.sat_hi_drive = 2.30; s.sat_mix = 0.26;
        s.exciter_mix = 0.30;
        p.push_back(s);
    }
    {
        LayerPreset s;
        s.file = "FX_6k1.wav"; s.is_exhaust = true;
        s.ref_rpm = 5000; s.lower_rpm = 3000; s.upper_rpm = 7200; s.mode = "continuous";
        s.orig_gain = 0.3477; s.target_eff_rms = 0.210; s.target_wav_rms = 0.28;
        s.hpf_hz = 42.0;
        s.mud_cut_hz = 235.0; s.mud_cut_db = -3.6; s.mud_cut_q = 0.85;
        s.body_hz = 95.0; s.body_db = 3.8; s.body_q = 0.85;
        s.presence_hz = 1600.0; s.presence_db = 6.0; s.presence_q = 0.72;
        s.air_shelf_hz = 3200.0; s.air_shelf_db = 3.2; s.lpf_hz = 8200.0;
        s.additive_mix = 0.24;
        s.partials = {{0.5, 0.42}, {1.0, 0.65}, {1.5, 0.38}, {2.0, 0.60}, {3.0, 0.52}, {4.0, 0.42}, {5.0, 0.34}, {6.0, 0.26}, {8.0, 0.18}};
        s.pulse_expand = 0.25;
        s.sat_low_drive = 1.25; s.sat_mid_drive = 1.85; s.sat_hi_drive = 2.40; s.sat_mix = 0.28;
        s.exciter_mix = 0.32;
        p.push_back(s);
    }

    return p;
}

static std::vector<double> remaster_sample(
    const WavData& src,
    const LayerPreset& cfg,
    int dst_sr,
    double& out_detected_f0
) {
    // 1. Periodic windowed-sinc upsampling to 44.1 kHz
    std::vector<double> x = dsp::resample_periodic_sinc(src.samples, src.sample_rate, dst_sr, 32);
    dsp::remove_dc(x);

    // Normalize working headroom to RMS = 0.20 (-14 dB)
    double rms0 = dsp::compute_rms(x);
    if (rms0 > 1e-9) {
        double sc = 0.20 / rms0;
        for (double& v : x) v *= sc;
    }

    const size_t n = x.size();
    const double dur = static_cast<double>(n) / static_cast<double>(dst_sr);
    const double df = 1.0 / dur;

    // 2. Detect true loop-locked firing frequency (flat-4 order 2 = 2 * RPM / 60)
    const double expected_f_fire = cfg.ref_rpm * 2.0 / 60.0;
    const double f_fire = dsp::estimate_loop_locked_firing_hz(x, static_cast<double>(dst_sr), expected_f_fire);
    out_detected_f0 = f_fire;

    // 3. Extract organic combustion pulse envelope from original recording
    auto pulse_env = dsp::extract_pulse_envelope(x, static_cast<double>(dst_sr), f_fire);

    // 4. Phase-locked Additive Harmonic Synthesis (100% periodic over the loop!)
    std::vector<double> additive(n, 0.0);
    for (const auto& part : cfg.partials) {
        double target_hz = f_fire * part.mult_of_fire;
        // Quantize to exact integer cycle count in loop -> zero click at wrap!
        int k_cycles = std::max(1, static_cast<int>(std::llround(target_hz / df)));
        double exact_hz = static_cast<double>(k_cycles) * df;
        if (exact_hz >= dst_sr * 0.42 || exact_hz < 28.0) continue;

        // Lock phase to original recording's DFT phase at this harmonic (keeps coherent wavefront)
        auto bin = dsp::dft_at_freq(x, static_cast<double>(dst_sr), exact_hz);
        double phase = (std::abs(bin) > 1e-4) ? std::arg(bin) : 0.0;

        const double w = dsp::kTwoPi * exact_hz / static_cast<double>(dst_sr);
        for (size_t i = 0; i < n; ++i) {
            additive[i] += part.weight * std::cos(w * static_cast<double>(i) + phase);
        }
    }

    // Modulate additive partials by original's combustion pulse envelope so it breathes naturally
    for (size_t i = 0; i < n; ++i) {
        additive[i] *= pulse_env[i];
    }

    // Normalize additive layer to cfg.additive_mix * working_rms
    double add_rms = dsp::compute_rms(additive);
    double x_rms = dsp::compute_rms(x);
    if (add_rms > 1e-9 && cfg.additive_mix > 0.0) {
        double add_gain = (x_rms * cfg.additive_mix) / add_rms;
        for (size_t i = 0; i < n; ++i) {
            x[i] += additive[i] * add_gain;
        }
    }

    // Optional subtle air-cooled cooling-fan / valvetrain mechanical air layer (FE only)
    if (cfg.mech_air_mix > 0.0) {
        std::vector<double> noise(n, 0.0);
        uint64_t rng = 0x356B2000ULL ^ static_cast<uint64_t>(cfg.ref_rpm);
        for (size_t i = 0; i < n; ++i) {
            rng ^= rng >> 12; rng ^= rng << 25; rng ^= rng >> 27;
            double r = static_cast<double>((rng * 0x2545F4914F6CDD1DULL) >> 11) * (2.0 / 9007199254740992.0) - 1.0;
            noise[i] = r;
        }
        auto air = dsp::filter_circular(noise, dsp::Biquad::make_bpf(dst_sr, cfg.mech_air_hz, 1.15));
        for (size_t i = 0; i < n; ++i) {
            air[i] *= (0.5 + 0.5 * pulse_env[i]);
        }
        double air_rms = dsp::compute_rms(air);
        if (air_rms > 1e-9) {
            double air_gain = (x_rms * cfg.mech_air_mix) / air_rms;
            for (size_t i = 0; i < n; ++i) x[i] += air[i] * air_gain;
        }
    }

    // 5. Circular EQ shaping (clean mud, classic boxer body, warm carb/exhaust presence, vintage LPF)
    x = dsp::filter_circular(x, dsp::Biquad::make_hpf(dst_sr, cfg.hpf_hz, 0.707));
    x = dsp::filter_circular(x, dsp::Biquad::make_peak(dst_sr, cfg.mud_cut_hz, cfg.mud_cut_q, cfg.mud_cut_db));
    x = dsp::filter_circular(x, dsp::Biquad::make_peak(dst_sr, cfg.body_hz, cfg.body_q, cfg.body_db));
    x = dsp::filter_circular(x, dsp::Biquad::make_peak(dst_sr, cfg.presence_hz, cfg.presence_q, cfg.presence_db));
    x = dsp::filter_circular(x, dsp::Biquad::make_high_shelf(dst_sr, cfg.air_shelf_hz, 0.85, cfg.air_shelf_db));

    // 6. Multiband warm analog asymmetric saturation (parallel glue) + Classic Harmonic Exciter
    auto low_band = dsp::filter_circular(x, dsp::Biquad::make_lpf(dst_sr, 260.0, 0.707));
    auto hi_band = dsp::filter_circular(x, dsp::Biquad::make_hpf(dst_sr, 1800.0, 0.707));
    std::vector<double> mid_band(n);
    for (size_t i = 0; i < n; ++i) mid_band[i] = x[i] - low_band[i] - hi_band[i];

    std::vector<double> sat_sum(n);
    for (size_t i = 0; i < n; ++i) {
        double sl = dsp::warm_saturate(low_band[i], cfg.sat_low_drive, 0.04);
        double sm = dsp::warm_saturate(mid_band[i], cfg.sat_mid_drive, 0.08);
        double sh = dsp::warm_saturate(hi_band[i], cfg.sat_hi_drive, 0.12);
        sat_sum[i] = sl + sm + sh;
    }
    // Match parallel bus RMS to x before blending
    double sat_rms = dsp::compute_rms(sat_sum);
    double cur_rms = dsp::compute_rms(x);
    double sat_norm = (sat_rms > 1e-9) ? (cur_rms / sat_rms) : 1.0;
    for (size_t i = 0; i < n; ++i) {
        x[i] = (1.0 - cfg.sat_mix) * x[i] + cfg.sat_mix * (sat_sum[i] * sat_norm);
    }

    // Classic Aphex-style organic harmonic exciter: derives 2nd/3rd harmonics from the real 200-1400 Hz
    // recording and injects them cleanly into 850 Hz - 4.2 kHz (restores missing upper throat organically!)
    if (cfg.exciter_mix > 0.0) {
        auto exc_src = dsp::filter_circular(x, dsp::Biquad::make_hpf(dst_sr, 200.0, 0.707));
        exc_src = dsp::filter_circular(exc_src, dsp::Biquad::make_lpf(dst_sr, 1500.0, 0.707));
        double es_rms = dsp::compute_rms(exc_src);
        double es_norm = (es_rms > 1e-9) ? (0.35 / es_rms) : 1.0;
        std::vector<double> exc(n);
        for (size_t i = 0; i < n; ++i) {
            double u = exc_src[i] * es_norm;
            // Asymmetric 2nd + 3rd order harmonic generator (warm tube triode character)
            exc[i] = std::tanh(2.4 * u + 0.35 * u * u) - 0.15 * u;
        }
        exc = dsp::filter_circular(exc, dsp::Biquad::make_hpf(dst_sr, 850.0, 0.85));
        exc = dsp::filter_circular(exc, dsp::Biquad::make_lpf(dst_sr, 4400.0, 0.75));
        double ex_rms = dsp::compute_rms(exc);
        double x_now_rms = dsp::compute_rms(x);
        if (ex_rms > 1e-9) {
            double ex_gain = (x_now_rms * cfg.exciter_mix) / ex_rms;
            for (size_t i = 0; i < n; ++i) x[i] += exc[i] * ex_gain;
        }
    }

    // Classic warm top-end roll-off after saturation (removes any harsh fizz above ~6.5-9 kHz)
    x = dsp::filter_circular(x, dsp::Biquad::make_lpf(dst_sr, cfg.lpf_hz, 0.707));

    // 7. Gentle combustion pulse transient expansion (restores punch to squashed originals)
    x = dsp::apply_pulse_expander(x, static_cast<double>(dst_sr), cfg.pulse_expand);
    dsp::remove_dc(x);

    // 8. Normalize to target RMS with smooth soft-peak ceiling at -0.5 dB (0.944)
    double final_rms = dsp::compute_rms(x);
    if (final_rms > 1e-9) {
        double g = cfg.target_wav_rms / final_rms;
        for (double& v : x) v *= g;
    }
    constexpr double kKnee = 0.82;
    constexpr double kCeil = 0.944;
    for (double& v : x) {
        double a = std::abs(v);
        if (a > kKnee) {
            double excess = a - kKnee;
            double shaped = kKnee + (kCeil - kKnee) * std::tanh(excess / (kCeil - kKnee));
            v = (v >= 0.0) ? shaped : -shaped;
        }
    }

    // 9. Guarantee seamless periodic boundary
    dsp::ensure_seamless_loop(x, dst_sr, 2.5);
    return x;
}

static void write_manifest_json(
    const fs::path& manifest_path,
    const std::vector<LayerPreset>& presets,
    const std::vector<std::string>& sha_list,
    const std::vector<int>& rates,
    const std::vector<double>& durations,
    const std::vector<double>& rms_list,
    const std::vector<double>& gain_list
) {
    std::ofstream ofs(manifest_path, std::ios::binary);
    ofs << std::fixed;
    ofs << "{\n";
    ofs << "  \"schema_version\": 1,\n";
    ofs << "  \"vehicle_id\": \"rt-porsche-356b-2000gs\",\n";
    ofs << "  \"type\": \"engine\",\n";
    ofs << "  \"source\": {\n";
    ofs << "    \"archive\": \"Porsche356bT6CoupeFTC_v30.rtp\",\n";
    ofs << "    \"credits\": \"KittX (remastered via tools/audio/remaster_p356 classic DSP+additive)\",\n";
    ofs << "    \"rpm_references\": \"Sounds.ini\"\n";
    ofs << "  },\n";
    ofs << "  \"engine_position\": [\n    0,\n    0.4,\n    0.8\n  ],\n";
    ofs << "  \"exhaust_position\": [\n    0,\n    0.1,\n    1.0\n  ],\n";
    ofs << "  \"samples\": [\n";
    for (size_t i = 0; i < presets.size(); ++i) {
        ofs << "    {\n";
        ofs << "      \"file\": \"" << presets[i].file << "\",\n";
        ofs << "      \"sha256\": \"" << sha_list[i] << "\",\n";
        ofs << "      \"rate_hz\": " << rates[i] << ",\n";
        ofs << "      \"channels\": 1,\n";
        ofs << "      \"seconds\": " << std::setprecision(16) << durations[i] << ",\n";
        ofs << "      \"rms\": " << std::setprecision(16) << rms_list[i] << ",\n";
        ofs << "      \"gain\": " << std::setprecision(4) << gain_list[i] << "\n";
        ofs << "    }" << (i + 1 < presets.size() ? "," : "") << "\n";
    }
    ofs << "  ],\n";

    auto write_section = [&](const char* key, bool is_exhaust, bool trailing_comma) {
        ofs << "  \"" << key << "\": [\n";
        std::vector<size_t> idxs;
        for (size_t i = 0; i < presets.size(); ++i) {
            if (presets[i].is_exhaust == is_exhaust) idxs.push_back(i);
        }
        for (size_t k = 0; k < idxs.size(); ++k) {
            size_t i = idxs[k];
            ofs << "    {\n";
            ofs << "      \"path\": \"res://sounds/banks/engine/rt-porsche-356b-2000gs/" << presets[i].file << "\",\n";
            ofs << "      \"reference\": " << static_cast<int>(presets[i].ref_rpm) << ",\n";
            ofs << "      \"lower\": " << static_cast<int>(presets[i].lower_rpm) << ",\n";
            ofs << "      \"upper\": " << static_cast<int>(presets[i].upper_rpm) << ",\n";
            ofs << "      \"mode\": \"" << presets[i].mode << "\",\n";
            ofs << "      \"gain\": " << std::setprecision(4) << gain_list[i] << "\n";
            ofs << "    }" << (k + 1 < idxs.size() ? "," : "") << "\n";
        }
        ofs << "  ]" << (trailing_comma ? "," : "") << "\n";
    };

    write_section("engine", false, true);
    write_section("exhaust", true, false);
    ofs << "}\n";
}

int main(int argc, char** argv) {
    try {
        fs::path root = (argc >= 2) ? fs::path(argv[1]) : fs::current_path();
        fs::path orig_dir = root / "tools" / "audio" / "remaster_p356" / "originals";
        fs::path bank_dir = root / "game" / "sounds" / "banks" / "engine" / "rt-porsche-356b-2000gs";
        fs::path out_dir = root / "tools" / "audio" / "remaster_p356" / "out";
        fs::create_directories(out_dir);

        bool apply_to_bank = false;
        for (int i = 2; i < argc; ++i) {
            if (std::string(argv[i]) == "--apply") apply_to_bank = true;
        }

        const int kTargetSR = 44100;
        auto presets = build_classic_presets();

        std::vector<game_sampler::VoiceDef> orig_eng, orig_exh;
        std::vector<game_sampler::VoiceDef> rem_eng, rem_exh;

        std::vector<std::string> sha_list(presets.size());
        std::vector<int> rates(presets.size(), kTargetSR);
        std::vector<double> durations(presets.size(), 0.0);
        std::vector<double> rms_list(presets.size(), 0.0);
        std::vector<double> gain_list(presets.size(), 0.0);

        std::cout << "=== Porsche 356B 2000 GS Classic DSP + Additive Remaster ===\n";
        std::cout << std::left << std::setw(14) << "File"
                  << " | " << std::setw(9) << "f0(Hz)"
                  << " | " << "RMS(dB)  Crest  <80   80-250 250-1k 1k-4k  >4k\n";
        std::cout << std::string(86, '-') << "\n";

        for (size_t i = 0; i < presets.size(); ++i) {
            const auto& cfg = presets[i];
            fs::path src_path = orig_dir / cfg.file;
            WavData src = read_wav_mono(src_path.string());
            auto st_before = dsp::analyze_signal(src.samples, src.sample_rate);

            double f0_det = 0.0;
            std::vector<double> rem = remaster_sample(src, cfg, kTargetSR, f0_det);
            auto st_after = dsp::analyze_signal(rem, kTargetSR);

            double actual_rms = dsp::compute_rms(rem);
            double new_gain = std::clamp(cfg.target_eff_rms / std::max(actual_rms, 1e-6), 0.15, 0.90);

            fs::path rem_out_path = apply_to_bank ? (bank_dir / cfg.file) : (out_dir / ("rem_" + cfg.file));
            write_wav_mono16(rem_out_path.string(), rem, kTargetSR);

            sha_list[i] = sha256::hash_file_hex(rem_out_path.string());
            rates[i] = kTargetSR;
            durations[i] = static_cast<double>(rem.size()) / static_cast<double>(kTargetSR);
            rms_list[i] = actual_rms;
            gain_list[i] = std::round(new_gain * 10000.0) / 10000.0;

            auto print_row = [&](const std::string& label, const dsp::SpectralStats& st, double f0v) {
                std::cout << std::left << std::setw(14) << label << " | "
                          << std::right << std::fixed << std::setprecision(1) << std::setw(7) << f0v << "Hz | "
                          << std::setw(6) << st.rms_db << "  "
                          << std::setw(5) << st.crest_db << "  "
                          << std::setw(5) << st.band_sub << " "
                          << std::setw(6) << st.band_low << " "
                          << std::setw(6) << st.band_mid << " "
                          << std::setw(5) << st.band_himid << " "
                          << std::setw(5) << st.band_high << "\n";
            };
            print_row(cfg.file + " A", st_before, cfg.ref_rpm * 2.0 / 60.0);
            print_row(cfg.file + " B", st_after, f0_det);

            // Populate sampler voices for A (original) and B (remastered)
            game_sampler::VoiceDef va;
            va.file = cfg.file;
            va.reference_rpm = cfg.ref_rpm;
            va.lower_rpm = cfg.lower_rpm;
            va.upper_rpm = cfg.upper_rpm;
            va.is_exhaust = cfg.is_exhaust;
            va.level_gain = cfg.orig_gain;
            va.wav = src;

            game_sampler::VoiceDef vb = va;
            vb.level_gain = gain_list[i];
            vb.wav.sample_rate = kTargetSR;
            vb.wav.channels = 1;
            vb.wav.samples = rem;

            if (cfg.is_exhaust) {
                orig_exh.push_back(va);
                rem_exh.push_back(vb);
            } else {
                orig_eng.push_back(va);
                rem_eng.push_back(vb);
            }
        }

        if (apply_to_bank) {
            write_manifest_json(bank_dir / "manifest.json", presets, sha_list, rates, durations, rms_list, gain_list);
            std::cout << "\nUpdated game bank & manifest: " << (bank_dir / "manifest.json").string() << "\n";
        }

        // Render full Idle -> WOT 6800 RPM -> Coast -> Idle sweeps with the exact game sampler
        std::cout << "\nRendering full-sweep A/B previews using game sampler (Idle 900 -> WOT 6800 -> Coast 900)...\n";
        auto sweep_a = game_sampler::render_full_sweep(orig_eng, orig_exh, kTargetSR);
        auto sweep_b = game_sampler::render_full_sweep(rem_eng, rem_exh, kTargetSR);

        // Loudness-match A and B previews to the same RMS for a 100% fair perceptual A/B test
        double rms_a = dsp::compute_rms(sweep_a);
        double rms_b = dsp::compute_rms(sweep_b);
        double target_preview_rms = 0.22;
        if (rms_a > 1e-9) {
            double ga = target_preview_rms / rms_a;
            for (double& v : sweep_a) v = std::clamp(v * ga, -0.98, 0.98);
        }
        if (rms_b > 1e-9) {
            double gb = target_preview_rms / rms_b;
            for (double& v : sweep_b) v = std::clamp(v * gb, -0.98, 0.98);
        }

        write_wav_mono16((out_dir / "preview_A_original_sweep.wav").string(), sweep_a, kTargetSR);
        write_wav_mono16((out_dir / "preview_B_remastered_sweep.wav").string(), sweep_b, kTargetSR);

        // Concatenate A + subtle marker tone + B into a single A/B WAV
        std::vector<double> ab;
        ab.reserve(sweep_a.size() + sweep_b.size() + kTargetSR * 2);
        ab.insert(ab.end(), sweep_a.begin(), sweep_a.end());
        ab.insert(ab.end(), static_cast<size_t>(kTargetSR * 0.6), 0.0);
        // Short subtle 880 Hz chime (120 ms at -18 dB) marking transition to B
        size_t beep_n = static_cast<size_t>(kTargetSR * 0.12);
        for (size_t i = 0; i < beep_n; ++i) {
            double t = static_cast<double>(i) / static_cast<double>(kTargetSR);
            double env = std::sin(dsp::kPi * static_cast<double>(i) / static_cast<double>(beep_n));
            ab.push_back(0.12 * env * std::sin(dsp::kTwoPi * 880.0 * t));
        }
        ab.insert(ab.end(), static_cast<size_t>(kTargetSR * 0.5), 0.0);
        ab.insert(ab.end(), sweep_b.begin(), sweep_b.end());

        write_wav_mono16((out_dir / "ab_full_sweep_classic.wav").string(), ab, kTargetSR);

        auto st_sa = dsp::analyze_signal(sweep_a, kTargetSR);
        auto st_sb = dsp::analyze_signal(sweep_b, kTargetSR);
        std::cout << std::fixed << std::setprecision(1);
        std::cout << "Sweep A (Original)   : RMS=" << st_sa.rms_db << "dB Crest=" << st_sa.crest_db
                  << "dB | <80:" << st_sa.band_sub << "% 80-250:" << st_sa.band_low
                  << "% 250-1k:" << st_sa.band_mid << "% 1k-4k:" << st_sa.band_himid
                  << "% >4k:" << st_sa.band_high << "%\n";
        std::cout << "Sweep B (Remastered) : RMS=" << st_sb.rms_db << "dB Crest=" << st_sb.crest_db
                  << "dB | <80:" << st_sb.band_sub << "% 80-250:" << st_sb.band_low
                  << "% 250-1k:" << st_sb.band_mid << "% 1k-4k:" << st_sb.band_himid
                  << "% >4k:" << st_sb.band_high << "%\n";
        std::cout << "\nOutputs written to: " << out_dir.string() << "\n";
        return 0;
    } catch (const std::exception& ex) {
        std::cerr << "ERROR: " << ex.what() << "\n";
        return 1;
    }
}
