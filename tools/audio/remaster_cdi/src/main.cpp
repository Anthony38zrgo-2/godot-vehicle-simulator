#include "cdi_profiles.hpp"
#include "dsp_core.hpp"
#include "game_sampler.hpp"
#include "mini_json.hpp"
#include "sha256.hpp"
#include "wav_io.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <future>
#include <iomanip>
#include <iostream>
#include <map>
#include <mutex>
#include <sstream>
#include <string>
#include <vector>

namespace fs = std::filesystem;

static std::string extract_rel_from_res(const std::string& res_path, const std::string& bank_rel) {
    const std::string prefix = "res://sounds/banks/" + bank_rel + "/";
    if (res_path.rfind(prefix, 0) == 0) {
        return res_path.substr(prefix.size());
    }
    size_t pos = res_path.find_last_of('/');
    return (pos != std::string::npos) ? res_path.substr(pos + 1) : res_path;
}

static std::vector<double> remaster_voice_sample(
    const WavData& src,
    const BankAcousticProfile& prof,
    double ref_rpm,
    bool is_exhaust,
    bool is_coast,
    int dst_sr
) {
    // 1. Periodic windowed-sinc upsampling to 44.1 kHz
    std::vector<double> x = dsp::resample_periodic_sinc(src.samples, src.sample_rate, dst_sr, 32);
    dsp::remove_dc(x);

    double rms0 = dsp::compute_rms(x);
    if (rms0 > 1e-9) {
        double sc = 0.20 / rms0;
        for (double& v : x) v *= sc;
    }

    const size_t n = x.size();
    const double dur = static_cast<double>(n) / static_cast<double>(dst_sr);
    const double df = 1.0 / std::max(dur, 1e-6);

    const double rpm_t = std::clamp((ref_rpm - 900.0) / 5500.0, 0.0, 1.0);
    const double coast_scale = is_coast ? 0.55 : 1.0;

    // 2. Detect true loop-locked firing frequency
    const double expected_f_fire = std::max(24.0, ref_rpm * prof.firing_order / 60.0);
    const double f_fire = dsp::estimate_loop_locked_firing_hz(x, static_cast<double>(dst_sr), expected_f_fire);

    // 3. Extract organic combustion pulse envelope
    auto pulse_env = dsp::extract_pulse_envelope(x, static_cast<double>(dst_sr), f_fire);

    // 4. Phase-locked additive harmonic synthesis (100% periodic over the loop)
    const auto& partials = is_exhaust ? prof.exh_partials : prof.eng_partials;
    std::vector<double> additive(n, 0.0);
    for (const auto& part : partials) {
        double target_hz = f_fire * part.mult_of_fire;
        int k_cycles = std::max(1, static_cast<int>(std::llround(target_hz / df)));
        double exact_hz = static_cast<double>(k_cycles) * df;
        if (exact_hz >= dst_sr * 0.40 || exact_hz < 28.0) continue;

        auto bin = dsp::dft_at_freq(x, static_cast<double>(dst_sr), exact_hz);
        double phase = (std::abs(bin) > 1e-4) ? std::arg(bin) : 0.0;

        // Gentle natural upper-harmonic roll-off on idle/low RPM so idle stays warm
        double hi_taper = (exact_hz > 2800.0) ? std::exp(-(exact_hz - 2800.0) / 3500.0) : 1.0;
        const double w = dsp::kTwoPi * exact_hz / static_cast<double>(dst_sr);
        const double amp = part.weight * hi_taper;
        for (size_t i = 0; i < n; ++i) {
            additive[i] += amp * std::cos(w * static_cast<double>(i) + phase);
        }
    }

    for (size_t i = 0; i < n; ++i) additive[i] *= pulse_env[i];

    double add_rms = dsp::compute_rms(additive);
    double x_rms = dsp::compute_rms(x);
    double add_mix = (is_exhaust ? prof.additive_mix_exh : prof.additive_mix_eng) * (0.85 + 0.25 * rpm_t) * coast_scale;
    if (add_rms > 1e-9 && add_mix > 0.0) {
        double add_gain = (x_rms * add_mix) / add_rms;
        for (size_t i = 0; i < n; ++i) x[i] += additive[i] * add_gain;
    }

    // Subtle air-cooled / mechanical induction air layer (engine layers only)
    if (!is_exhaust && prof.mech_air_mix > 0.0) {
        std::vector<double> noise(n, 0.0);
        uint64_t rng = 0xCD1A0D10ULL ^ static_cast<uint64_t>(ref_rpm * 13.0) ^ static_cast<uint64_t>(n);
        for (size_t i = 0; i < n; ++i) {
            rng ^= rng >> 12; rng ^= rng << 25; rng ^= rng >> 27;
            noise[i] = static_cast<double>((rng * 0x2545F4914F6CDD1DULL) >> 11) * (2.0 / 9007199254740992.0) - 1.0;
        }
        double air_hz = prof.mech_air_hz * (0.85 + 0.30 * rpm_t);
        auto air = dsp::filter_circular(noise, dsp::Biquad::make_bpf(dst_sr, air_hz, 1.15));
        for (size_t i = 0; i < n; ++i) air[i] *= (0.5 + 0.5 * pulse_env[i]);
        double air_rms = dsp::compute_rms(air);
        double air_mix = prof.mech_air_mix * (0.70 + 0.50 * rpm_t) * coast_scale;
        if (air_rms > 1e-9) {
            double air_gain = (x_rms * air_mix) / air_rms;
            for (size_t i = 0; i < n; ++i) x[i] += air[i] * air_gain;
        }
    }

    // 5. Circular EQ shaping
    double mud_db = is_exhaust ? prof.mud_cut_db_exh : prof.mud_cut_db_eng;
    double body_db = is_exhaust ? prof.body_db_exh : prof.body_db_eng;
    double pres_hz = prof.presence_hz_lo + (prof.presence_hz_hi - prof.presence_hz_lo) * rpm_t;
    double pres_db = (is_exhaust ? prof.presence_db_exh : prof.presence_db_eng) * (0.80 + 0.28 * rpm_t) * (is_coast ? 0.65 : 1.0);
    double lpf_hz = (is_exhaust ? prof.lpf_hz_exh : prof.lpf_hz_eng) * (is_coast ? 0.80 : (0.90 + 0.14 * rpm_t));

    x = dsp::filter_circular(x, dsp::Biquad::make_hpf(dst_sr, prof.hpf_hz, 0.707));
    x = dsp::filter_circular(x, dsp::Biquad::make_peak(dst_sr, prof.mud_cut_hz, 0.82, mud_db));
    x = dsp::filter_circular(x, dsp::Biquad::make_peak(dst_sr, prof.body_hz, 0.88, body_db));
    if (std::abs(prof.mid_fill_db) > 0.05) {
        x = dsp::filter_circular(x, dsp::Biquad::make_peak(dst_sr, prof.mid_fill_hz, 0.75, prof.mid_fill_db));
    }
    x = dsp::filter_circular(x, dsp::Biquad::make_peak(dst_sr, pres_hz, 0.72, pres_db));
    x = dsp::filter_circular(x, dsp::Biquad::make_high_shelf(dst_sr, prof.air_shelf_hz, 0.85, prof.air_shelf_db * (is_coast ? 0.5 : 1.0)));

    // 6. Multiband warm analog asymmetric saturation (parallel glue)
    auto low_band = dsp::filter_circular(x, dsp::Biquad::make_lpf(dst_sr, 260.0, 0.707));
    auto hi_band = dsp::filter_circular(x, dsp::Biquad::make_hpf(dst_sr, 1800.0, 0.707));
    std::vector<double> mid_band(n);
    for (size_t i = 0; i < n; ++i) mid_band[i] = x[i] - low_band[i] - hi_band[i];

    std::vector<double> sat_sum(n);
    for (size_t i = 0; i < n; ++i) {
        double sl = dsp::warm_saturate(low_band[i], prof.sat_low_drive, 0.04);
        double sm = dsp::warm_saturate(mid_band[i], prof.sat_mid_drive, 0.08);
        double sh = dsp::warm_saturate(hi_band[i], prof.sat_hi_drive, 0.12);
        sat_sum[i] = sl + sm + sh;
    }
    double sat_rms = dsp::compute_rms(sat_sum);
    double cur_rms = dsp::compute_rms(x);
    double sat_norm = (sat_rms > 1e-9) ? (cur_rms / sat_rms) : 1.0;
    double smix = prof.sat_mix * (is_coast ? 0.65 : 1.0);
    for (size_t i = 0; i < n; ++i) {
        x[i] = (1.0 - smix) * x[i] + smix * (sat_sum[i] * sat_norm);
    }

    // 7. Classic organic tube-triode harmonic exciter (restores missing upper throat from real mid energy)
    double emix = (is_exhaust ? prof.exciter_mix_exh : prof.exciter_mix_eng) * (0.85 + 0.25 * rpm_t) * coast_scale;
    if (emix > 0.0) {
        auto exc_src = dsp::filter_circular(x, dsp::Biquad::make_hpf(dst_sr, 200.0, 0.707));
        exc_src = dsp::filter_circular(exc_src, dsp::Biquad::make_lpf(dst_sr, 1500.0, 0.707));
        double es_rms = dsp::compute_rms(exc_src);
        double es_norm = (es_rms > 1e-9) ? (0.35 / es_rms) : 1.0;
        std::vector<double> exc(n);
        for (size_t i = 0; i < n; ++i) {
            double u = exc_src[i] * es_norm;
            exc[i] = std::tanh(2.4 * u + 0.35 * u * u) - 0.15 * u;
        }
        exc = dsp::filter_circular(exc, dsp::Biquad::make_hpf(dst_sr, prof.exciter_hpf_hz, 0.85));
        exc = dsp::filter_circular(exc, dsp::Biquad::make_lpf(dst_sr, prof.exciter_lpf_hz, 0.75));
        double ex_rms = dsp::compute_rms(exc);
        double x_now_rms = dsp::compute_rms(x);
        if (ex_rms > 1e-9) {
            double ex_gain = (x_now_rms * emix) / ex_rms;
            for (size_t i = 0; i < n; ++i) x[i] += exc[i] * ex_gain;
        }
    }

    // Classic warm top-end roll-off
    x = dsp::filter_circular(x, dsp::Biquad::make_lpf(dst_sr, std::min(lpf_hz, 12000.0), 0.707));

    // 8. Gentle combustion pulse transient expansion
    x = dsp::apply_pulse_expander(x, static_cast<double>(dst_sr), prof.pulse_expand * (is_coast ? 0.6 : 1.0));
    dsp::remove_dc(x);

    // 9. Normalize to healthy dynamic RMS (~0.27) with smooth soft-peak ceiling (-0.5 dB)
    constexpr double kTargetWavRms = 0.27;
    double final_rms = dsp::compute_rms(x);
    if (final_rms > 1e-9) {
        double g = kTargetWavRms / final_rms;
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
    dsp::ensure_seamless_loop(x, dst_sr, 2.5);
    return x;
}

struct LoadedBank {
    BankAcousticProfile profile;
    std::vector<game_sampler::VoiceDef> orig_eng, orig_exh, orig_ceng, orig_cexh;
    std::vector<game_sampler::VoiceDef> rem_eng, rem_exh, rem_ceng, rem_cexh;
    double avg_rms_a = 0, avg_crest_a = 0, avg_hi_a = 0;
    double avg_rms_b = 0, avg_crest_b = 0, avg_hi_b = 0;
    int active_wavs = 0;
};

static LoadedBank process_bank(
    const BankAcousticProfile& prof,
    const fs::path& orig_bank_dir,
    const fs::path& out_bank_dir,
    int dst_sr
) {
    LoadedBank lb;
    lb.profile = prof;

    auto manifest = mini_json::parse_file((orig_bank_dir / "manifest.json").string());

    auto parse_section = [&](const char* sec_key, bool is_exhaust, bool is_coast,
                             std::vector<game_sampler::VoiceDef>& dst_orig,
                             std::vector<game_sampler::VoiceDef>& dst_rem) {
        if (!manifest.has(sec_key)) return;
        const auto& arr = manifest.get(sec_key).as_array();
        dst_orig.resize(arr.size());
        dst_rem.resize(arr.size());

        // Process voices in parallel per section
        std::vector<std::future<void>> futs;
        for (size_t i = 0; i < arr.size(); ++i) {
            futs.push_back(std::async(std::launch::async, [&, i]() {
                const auto& entry = arr[i];
                std::string res_path = entry.get("path").as_string();
                std::string rel = extract_rel_from_res(res_path, prof.bank_rel);
                double ref_rpm = entry.get("reference").as_number(2000.0);
                double lo_rpm = entry.get("lower").as_number(0.0);
                double hi_rpm = entry.get("upper").as_number(10000.0);
                std::string mode = entry.get("mode").as_string(is_coast ? "coast" : "continuous");
                double orig_gain = entry.get("gain").as_number(1.0);

                fs::path src_wav_path = orig_bank_dir / fs::path(rel);
                WavData src = read_wav_mono(src_wav_path.string());
                double orig_rms = dsp::compute_rms(src.samples);

                std::vector<double> rem = remaster_voice_sample(src, prof, ref_rpm, is_exhaust, is_coast, dst_sr);
                double rem_rms = dsp::compute_rms(rem);

                // Preserve effective loudness (orig_rms * orig_gain) so game mix stays calibrated
                double eff_rms = orig_rms * orig_gain;
                double new_gain = std::clamp(eff_rms / std::max(rem_rms, 1e-6), 0.10, 1.25);

                fs::path out_wav_path = out_bank_dir / fs::path(rel);
                fs::create_directories(out_wav_path.parent_path());
                write_wav_mono16(out_wav_path.string(), rem, dst_sr);

                game_sampler::VoiceDef va;
                va.rel_file = rel;
                va.reference_rpm = ref_rpm;
                va.lower_rpm = lo_rpm;
                va.upper_rpm = hi_rpm;
                va.mode = mode;
                va.is_exhaust = is_exhaust;
                va.level_gain = orig_gain;
                va.wav = std::move(src);

                game_sampler::VoiceDef vb = va;
                vb.level_gain = new_gain;
                vb.wav.sample_rate = dst_sr;
                vb.wav.channels = 1;
                vb.wav.samples = std::move(rem);

                dst_orig[i] = std::move(va);
                dst_rem[i] = std::move(vb);
            }));
        }
        for (auto& f : futs) f.get();
    };

    parse_section("engine", false, false, lb.orig_eng, lb.rem_eng);
    parse_section("exhaust", true, false, lb.orig_exh, lb.rem_exh);
    parse_section("coast_engine", false, true, lb.orig_ceng, lb.rem_ceng);
    parse_section("coast_exhaust", true, true, lb.orig_cexh, lb.rem_cexh);

    // Aggregate average bank diagnostics
    auto accum = [&](const std::vector<game_sampler::VoiceDef>& va, const std::vector<game_sampler::VoiceDef>& vb) {
        for (size_t i = 0; i < va.size(); ++i) {
            auto sa = dsp::analyze_signal(va[i].wav.samples, va[i].wav.sample_rate);
            auto sb = dsp::analyze_signal(vb[i].wav.samples, vb[i].wav.sample_rate);
            lb.avg_rms_a += sa.rms_db; lb.avg_crest_a += sa.crest_db; lb.avg_hi_a += (sa.band_himid + sa.band_high);
            lb.avg_rms_b += sb.rms_db; lb.avg_crest_b += sb.crest_db; lb.avg_hi_b += (sb.band_himid + sb.band_high);
            lb.active_wavs++;
        }
    };
    accum(lb.orig_eng, lb.rem_eng);
    accum(lb.orig_exh, lb.rem_exh);
    accum(lb.orig_ceng, lb.rem_ceng);
    accum(lb.orig_cexh, lb.rem_cexh);
    if (lb.active_wavs > 0) {
        double inv = 1.0 / static_cast<double>(lb.active_wavs);
        lb.avg_rms_a *= inv; lb.avg_crest_a *= inv; lb.avg_hi_a *= inv;
        lb.avg_rms_b *= inv; lb.avg_crest_b *= inv; lb.avg_hi_b *= inv;
    }

    // Write sidecar metadata JSON for Python/apply script (new gain, rms, sha256, rate_hz per active file)
    std::ofstream meta(out_bank_dir / "remaster_meta.json", std::ios::binary);
    meta << std::fixed << "{\n  \"bank\": \"" << prof.bank_rel << "\",\n  \"rate_hz\": " << dst_sr << ",\n  \"files\": {\n";
    bool first = true;
    auto dump_meta = [&](const std::vector<game_sampler::VoiceDef>& vb) {
        for (const auto& v : vb) {
            if (!first) meta << ",\n";
            first = false;
            fs::path p = out_bank_dir / fs::path(v.rel_file);
            std::string h = sha256::hash_file_hex(p.string());
            double rms = dsp::compute_rms(v.wav.samples);
            double dur = static_cast<double>(v.wav.samples.size()) / static_cast<double>(dst_sr);
            meta << "    \"" << v.rel_file << "\": {\"sha256\": \"" << h << "\", \"rate_hz\": " << dst_sr
                 << ", \"seconds\": " << std::setprecision(16) << dur
                 << ", \"rms\": " << std::setprecision(16) << rms
                 << ", \"gain\": " << std::setprecision(6) << v.level_gain << "}";
        }
    };
    dump_meta(lb.rem_eng);
    dump_meta(lb.rem_exh);
    dump_meta(lb.rem_ceng);
    dump_meta(lb.rem_cexh);
    meta << "\n  }\n}\n";

    return lb;
}

int main(int argc, char** argv) {
    try {
        fs::path root = (argc >= 2) ? fs::path(argv[1]) : fs::current_path();
        std::string bank_filter;
        for (int i = 2; i < argc; ++i) {
            std::string a = argv[i];
            if (a == "--bank" && i + 1 < argc) bank_filter = argv[++i];
        }

        const int kTargetSR = 44100;
        fs::path orig_root = root / "tools" / "audio" / "remaster_cdi" / "originals";
        fs::path out_root = root / "tools" / "audio" / "remaster_cdi" / "out";
        fs::path out_banks = out_root / "banks";
        fs::path out_sweeps = out_root / "ab_sweeps";
        fs::create_directories(out_banks);
        fs::create_directories(out_sweeps);

        auto profiles = build_cdi_bank_profiles();
        auto cars = build_cdi_cars();

        std::map<std::string, LoadedBank> banks_map;

        std::cout << "=== CDI Classic DSP + Additive Remaster (11 Banks / 12 Cars) ===\n";
        for (const auto& prof : profiles) {
            if (!bank_filter.empty() && prof.slug.find(bank_filter) == std::string::npos && prof.bank_rel.find(bank_filter) == std::string::npos) {
                continue;
            }
            fs::path orig_dir = orig_root / prof.slug;
            fs::path out_dir = out_banks / prof.slug;
            fs::create_directories(out_dir);

            std::cout << "Processing [" << prof.bank_rel << "] (" << prof.label << ")..." << std::flush;
            LoadedBank lb = process_bank(prof, orig_dir, out_dir, kTargetSR);
            std::cout << " " << lb.active_wavs << " WAVs | Crest: " << std::fixed << std::setprecision(1)
                      << lb.avg_crest_a << " -> " << lb.avg_crest_b << " dB | >1kHz: "
                      << lb.avg_hi_a << "% -> " << lb.avg_hi_b << "%\n";
            banks_map[prof.bank_rel] = std::move(lb);
        }

        std::ofstream rep(out_root / "remaster_report.md", std::ios::binary);
        rep << "# CDI Classic DSP + Additive Remaster Report\n\n";
        rep << "Todos los A/B full sweeps usan el sampler exacto de `rally_vehicle_audio.gd` (Idle -> WOT Redline -> Coast -> Idle), igualados a `-13.2 dB RMS`.\n\n";
        rep << "| Coche CDI | Motor | RPM | Banco | Crest A->B (dB) | <80 Hz A->B | 80-250 Hz A->B | 250-1k Hz A->B | 1k-4k Hz A->B |\n";
        rep << "|---|---|---|---|---:|---:|---:|---:|---:|\n";

        std::cout << "\n=== Rendering 12 CDI Full-Sweep A/B Previews ===\n";
        for (const auto& car : cars) {
            auto it = banks_map.find(car.bank_rel);
            if (it == banks_map.end()) continue;
            const auto& lb = it->second;

            auto sweep_a = game_sampler::render_full_sweep(
                lb.orig_eng, lb.orig_exh, lb.orig_ceng, lb.orig_cexh, car.idle_rpm, car.max_rpm, kTargetSR);
            auto sweep_b = game_sampler::render_full_sweep(
                lb.rem_eng, lb.rem_exh, lb.rem_ceng, lb.rem_cexh, car.idle_rpm, car.max_rpm, kTargetSR);

            double rms_a = dsp::compute_rms(sweep_a);
            double rms_b = dsp::compute_rms(sweep_b);
            constexpr double kTargetPreviewRms = 0.22;
            if (rms_a > 1e-9) {
                double ga = kTargetPreviewRms / rms_a;
                for (double& v : sweep_a) v = std::clamp(v * ga, -0.98, 0.98);
            }
            if (rms_b > 1e-9) {
                double gb = kTargetPreviewRms / rms_b;
                for (double& v : sweep_b) v = std::clamp(v * gb, -0.98, 0.98);
            }

            // Concatenate A + subtle 880 Hz chime + B
            std::vector<double> ab;
            ab.reserve(sweep_a.size() + sweep_b.size() + kTargetSR * 2);
            ab.insert(ab.end(), sweep_a.begin(), sweep_a.end());
            ab.insert(ab.end(), static_cast<size_t>(kTargetSR * 0.6), 0.0);
            size_t beep_n = static_cast<size_t>(kTargetSR * 0.12);
            for (size_t i = 0; i < beep_n; ++i) {
                double t = static_cast<double>(i) / static_cast<double>(kTargetSR);
                double env = std::sin(dsp::kPi * static_cast<double>(i) / static_cast<double>(beep_n));
                ab.push_back(0.12 * env * std::sin(dsp::kTwoPi * 880.0 * t));
            }
            ab.insert(ab.end(), static_cast<size_t>(kTargetSR * 0.5), 0.0);
            ab.insert(ab.end(), sweep_b.begin(), sweep_b.end());

            fs::path ab_path = out_sweeps / (car.car_key + "_AB_full_sweep.wav");
            write_wav_mono16(ab_path.string(), ab, kTargetSR);

            auto sa = dsp::analyze_signal(sweep_a, kTargetSR);
            auto sb = dsp::analyze_signal(sweep_b, kTargetSR);

            std::cout << std::left << std::setw(23) << car.car_key << " (" << car.engine_type << ") | "
                      << std::fixed << std::setprecision(1)
                      << "Crest " << sa.crest_db << "->" << sb.crest_db << "dB | "
                      << "250-1k: " << sa.band_mid << "%->" << sb.band_mid << "% | "
                      << "1k-4k: " << sa.band_himid << "%->" << sb.band_himid << "%\n";

            rep << std::fixed << std::setprecision(1)
                << "| **" << car.display_name << "** (`" << car.car_key << "`) | " << car.engine_type
                << " | " << static_cast<int>(car.idle_rpm) << "–" << static_cast<int>(car.max_rpm)
                << " | `" << car.bank_rel << "` | " << sa.crest_db << " → " << sb.crest_db
                << " | " << sa.band_sub << "% → " << sb.band_sub << "%"
                << " | " << sa.band_low << "% → " << sb.band_low << "%"
                << " | " << sa.band_mid << "% → " << sb.band_mid << "%"
                << " | " << sa.band_himid << "% → " << sb.band_himid << "% |\n";
        }

        std::cout << "\nDone! A/B sweeps & report written to: " << out_root.string() << "\n";
        return 0;
    } catch (const std::exception& ex) {
        std::cerr << "ERROR: " << ex.what() << "\n";
        return 1;
    }
}
