#pragma once

#include "dsp_core.hpp"
#include "wav_io.hpp"

#include <algorithm>
#include <cmath>
#include <string>
#include <vector>

// Exact C++ replica of RallyVehicleAudio (rally_vehicle_audio.gd) schema_version 1 sampler
// supporting engine, exhaust, coast_engine, coast_exhaust, and per-car idle/redline RPMs.
namespace game_sampler {

struct VoiceDef {
    std::string rel_file;
    double reference_rpm = 1100.0;
    double lower_rpm = 0.0;
    double upper_rpm = 1500.0;
    std::string mode = "continuous"; // "idle", "continuous", "drive", "coast"
    bool is_exhaust = false;
    double level_gain = 1.0;
    WavData wav;

    // Runtime state
    double play_pos = 0.0;
    double blend_weight = 0.0;
    double layer_level = 0.0;
    double volume_linear = 0.0;
    double pitch_scale = 1.0;
};

inline double smoothstep(double edge0, double edge1, double x) {
    double t = std::clamp((x - edge0) / std::max(edge1 - edge0, 1e-6), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

inline double sample_weight(double rev, double ref, double lo, double hi) {
    if (rev <= ref) {
        return std::clamp((rev - lo) / std::max(ref - lo, 1.0), 0.0, 1.0);
    }
    return std::clamp((hi - rev) / std::max(hi - ref, 1.0), 0.0, 1.0);
}

inline std::vector<double> layer_weights(const std::vector<VoiceDef>& voices, double rev) {
    std::vector<double> w(voices.size(), 0.0);
    double total = 0.0;
    size_t nearest = 0;
    double nearest_dist = 1e18;
    for (size_t i = 0; i < voices.size(); ++i) {
        w[i] = sample_weight(rev, voices[i].reference_rpm, voices[i].lower_rpm, voices[i].upper_rpm);
        total += w[i];
        double d = std::abs(rev - voices[i].reference_rpm);
        if (d < nearest_dist) {
            nearest_dist = d;
            nearest = i;
        }
    }
    if (total > 0.0) {
        for (double& v : w) v /= total;
    } else if (!w.empty()) {
        w[nearest] = 1.0;
    }
    return w;
}

inline double sample_cubic_periodic(const std::vector<double>& s, double pos) {
    const int64_t n = static_cast<int64_t>(s.size());
    if (n <= 0) return 0.0;
    double wrapped = std::fmod(pos, static_cast<double>(n));
    if (wrapped < 0.0) wrapped += static_cast<double>(n);
    int64_t i1 = static_cast<int64_t>(std::floor(wrapped));
    double t = wrapped - static_cast<double>(i1);
    auto at = [&](int64_t idx) -> double {
        idx %= n;
        if (idx < 0) idx += n;
        return s[static_cast<size_t>(idx)];
    };
    double y0 = at(i1 - 1);
    double y1 = at(i1);
    double y2 = at(i1 + 1);
    double y3 = at(i1 + 2);
    double c0 = y1;
    double c1 = 0.5 * (y2 - y0);
    double c2 = y0 - 2.5 * y1 + 2.0 * y2 - 0.5 * y3;
    double c3 = 0.5 * (y3 - y0) + 1.5 * (y1 - y2);
    return ((c3 * t + c2) * t + c1) * t + c0;
}

struct SweepState {
    double rpm = 900.0;
    double throttle = 0.0;
    double load = 0.0;
    double signed_torque = 0.0;
};

// Full sweep trajectory: Idle (1.5s) -> WOT ramp idle..max (6.5s) -> Redline hold (0.8s)
// -> Coast max..idle (4.5s) -> Idle settle (1.2s) = 14.5s total
inline SweepState evaluate_sweep(double t_sec, double idle_rpm, double max_rpm) {
    SweepState st;
    if (t_sec < 1.5) {
        st.rpm = idle_rpm;
        st.throttle = 0.0;
        st.load = 0.05;
        st.signed_torque = 0.0;
    } else if (t_sec < 8.0) {
        double u = (t_sec - 1.5) / 6.5;
        double ease = u * u * (3.0 - 2.0 * u);
        double blend = 0.35 * ease + 0.65 * u;
        st.rpm = idle_rpm + (max_rpm - idle_rpm) * blend;
        st.throttle = std::min(1.0, (t_sec - 1.5) / 0.18);
        st.load = 0.85 * st.throttle;
        st.signed_torque = 0.85 * st.throttle;
    } else if (t_sec < 8.8) {
        st.rpm = max_rpm;
        st.throttle = 1.0;
        st.load = 0.90;
        st.signed_torque = 0.90;
    } else if (t_sec < 13.3) {
        double u = (t_sec - 8.8) / 4.5;
        double decay = std::pow(1.0 - u, 1.35);
        st.rpm = idle_rpm + (max_rpm - idle_rpm) * decay;
        st.throttle = 0.0;
        st.load = 0.25 * decay;
        st.signed_torque = -0.65 * decay;
    } else {
        st.rpm = idle_rpm;
        st.throttle = 0.0;
        st.load = 0.05;
        st.signed_torque = 0.0;
    }
    return st;
}

inline std::vector<double> render_full_sweep(
    std::vector<VoiceDef> engine_voices,
    std::vector<VoiceDef> exhaust_voices,
    std::vector<VoiceDef> coast_engine_voices,
    std::vector<VoiceDef> coast_exhaust_voices,
    double idle_rpm,
    double max_rpm,
    int out_sr = 44100
) {
    constexpr double ENGINE_VOLUME_BASE = 0.269;
    constexpr double ENGINE_VOLUME_ACCEL = 0.112;
    constexpr double EXHAUST_VOLUME_BASE = 0.70;
    constexpr double EXHAUST_VOLUME_ACCEL = 0.30;
    constexpr double LOAD_TIMBRE_RPM_OFFSET = 380.0;
    constexpr double ENGINE_GAIN_BOOST = 0.95;
    constexpr double ENGINE_LAYER_TRIM = 1.41253754;
    constexpr double CHASE_LEVEL_RATIO = 0.89125094;
    constexpr double CHASE_ENGINE_BOOST = 4.46683592;
    constexpr double VIEW_ENGINE_GAIN = 0.6 * CHASE_LEVEL_RATIO * CHASE_ENGINE_BOOST;
    constexpr double VIEW_EXHAUST_GAIN = 0.8 * CHASE_LEVEL_RATIO;
    constexpr double EXHAUST_MIXER_BASE = 0.16;
    constexpr double EXHAUST_MIXER_GAS_FLOW = 0.08;
    constexpr double ATTEN_ENGINE = 4.5 / 6.2;
    constexpr double ATTEN_EXHAUST = 6.0 / 6.2;

    const bool has_coast_eng = !coast_engine_voices.empty();
    const bool has_coast_exh = !coast_exhaust_voices.empty();

    const double total_sec = 14.5;
    const size_t total_samples = static_cast<size_t>(std::llround(total_sec * out_sr));
    std::vector<double> out(total_samples, 0.0);

    const int ctrl_step = std::max(1, out_sr / 60);
    const double ctrl_dt = static_cast<double>(ctrl_step) / static_cast<double>(out_sr);
    double smoothed_rpm = idle_rpm;

    auto update_layer = [&](std::vector<VoiceDef>& voices, const SweepState& st, double revs, double smoothing, bool is_exhaust, bool has_coast) {
        if (voices.empty()) return;
        double positive_load = std::max(st.load, 0.0);
        double timbre_load = (st.throttle > 0.01) ? std::max(st.signed_torque, 0.0) : 0.0;
        double rpm_norm = std::clamp(revs / 7500.0, 0.0, 1.0);
        double lookup_rpm = revs + LOAD_TIMBRE_RPM_OFFSET * timbre_load;
        auto weights = layer_weights(voices, lookup_rpm);

        double energy = 0.0;
        for (size_t i = 0; i < voices.size(); ++i) {
            voices[i].blend_weight += (std::sqrt(weights[i]) - voices[i].blend_weight) * smoothing;
            energy += voices[i].blend_weight * voices[i].blend_weight;
        }
        double norm = std::sqrt(std::max(energy, 1e-7));

        for (size_t i = 0; i < voices.size(); ++i) {
            auto& v = voices[i];
            double gain = 0.0;
            if (!is_exhaust) {
                gain = 0.62 * (ENGINE_VOLUME_BASE + ENGINE_VOLUME_ACCEL * st.throttle);
            } else {
                double overrun_ret = rpm_norm * 0.45 * (1.0 - st.throttle);
                double eff_drive = std::max(st.throttle, overrun_ret);
                gain = 0.62 * (EXHAUST_VOLUME_BASE + EXHAUST_VOLUME_ACCEL * eff_drive);
                double gas_flow = std::max(positive_load, rpm_norm * 0.35);
                gain *= (EXHAUST_MIXER_BASE + EXHAUST_MIXER_GAS_FLOW * gas_flow);
            }
            if (v.mode == "coast") {
                gain *= std::sqrt(std::max(0.0, 1.0 - st.throttle)) * smoothstep(idle_rpm, idle_rpm * 1.7, revs);
            } else if (v.mode == "drive" && has_coast) {
                gain *= std::sqrt(std::max(0.0, st.throttle));
            }
            v.layer_level += (gain - v.layer_level) * smoothing;
            double view_g = is_exhaust ? VIEW_EXHAUST_GAIN : VIEW_ENGINE_GAIN;
            double atten = is_exhaust ? ATTEN_EXHAUST : ATTEN_ENGINE;
            v.volume_linear = (v.blend_weight / norm) * v.layer_level * v.level_gain * view_g * ENGINE_GAIN_BOOST * ENGINE_LAYER_TRIM * atten;
            v.pitch_scale = std::clamp(revs / std::max(v.reference_rpm, 100.0), 0.5, 3.5);
        }
    };

    SweepState init_st = evaluate_sweep(0.0, idle_rpm, max_rpm);
    update_layer(engine_voices, init_st, idle_rpm, 1.0, false, has_coast_eng);
    update_layer(exhaust_voices, init_st, idle_rpm, 1.0, true, has_coast_exh);
    update_layer(coast_engine_voices, init_st, idle_rpm, 1.0, false, has_coast_eng);
    update_layer(coast_exhaust_voices, init_st, idle_rpm, 1.0, true, has_coast_exh);

    auto step_voices = [&](std::vector<VoiceDef>& voices, double& mix) {
        for (auto& v : voices) {
            if (v.volume_linear > 1e-6) {
                mix += sample_cubic_periodic(v.wav.samples, v.play_pos) * v.volume_linear;
            }
            v.play_pos += v.pitch_scale * (static_cast<double>(v.wav.sample_rate) / static_cast<double>(out_sr));
        }
    };

    for (size_t n = 0; n < total_samples; ++n) {
        if (n % ctrl_step == 0) {
            double t = static_cast<double>(n) / static_cast<double>(out_sr);
            SweepState st = evaluate_sweep(t, idle_rpm, max_rpm);
            smoothed_rpm += (st.rpm - smoothed_rpm) * (1.0 - std::exp(-18.0 * ctrl_dt));
            double smoothing = 1.0 - std::exp(-24.0 * ctrl_dt);
            update_layer(engine_voices, st, smoothed_rpm, smoothing, false, has_coast_eng);
            update_layer(exhaust_voices, st, smoothed_rpm, smoothing, true, has_coast_exh);
            update_layer(coast_engine_voices, st, smoothed_rpm, smoothing, false, has_coast_eng);
            update_layer(coast_exhaust_voices, st, smoothed_rpm, smoothing, true, has_coast_exh);
        }

        double mix = 0.0;
        step_voices(engine_voices, mix);
        step_voices(exhaust_voices, mix);
        step_voices(coast_engine_voices, mix);
        step_voices(coast_exhaust_voices, mix);

        if (std::abs(mix) > 0.95) {
            mix = (mix > 0 ? 1.0 : -1.0) * (0.95 + 0.049 * std::tanh((std::abs(mix) - 0.95) / 0.049));
        }
        out[n] = mix;
    }

    const size_t fade = static_cast<size_t>(out_sr * 0.015);
    for (size_t i = 0; i < fade && i < out.size(); ++i) {
        double w = static_cast<double>(i) / static_cast<double>(fade);
        out[i] *= w;
        out[out.size() - 1 - i] *= w;
    }
    return out;
}

} // namespace game_sampler
