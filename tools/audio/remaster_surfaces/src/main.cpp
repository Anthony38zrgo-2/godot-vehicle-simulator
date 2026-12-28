#include "dsp_core.hpp"
#include "sha256.hpp"
#include "surface_dsp.hpp"
#include "wav_io.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <map>
#include <string>
#include <vector>

namespace fs = std::filesystem;

static std::vector<double> load_upsampled(const fs::path& p, int dst_sr) {
    WavData w = read_wav_mono(p.string());
    auto x = dsp::resample_periodic_sinc(w.samples, w.sample_rate, dst_sr, 32);
    dsp::remove_dc(x);
    return x;
}

static std::vector<double> render_loop_clip(const std::vector<double>& loop, int sr, double sec) {
    const size_t n_out = static_cast<size_t>(std::llround(sec * sr));
    std::vector<double> out(n_out, 0.0);
    if (loop.empty()) return out;
    for (size_t i = 0; i < n_out; ++i) out[i] = loop[i % loop.size()];
    const size_t fade = static_cast<size_t>(sr * 0.025);
    for (size_t i = 0; i < fade && i < n_out; ++i) {
        double w = static_cast<double>(i) / static_cast<double>(fade);
        out[i] *= w;
        out[n_out - 1 - i] *= w;
    }
    return out;
}

static void write_ab_preview(
    const fs::path& out_path,
    const std::vector<double>& orig_44k,
    const std::vector<double>& rem_44k,
    int sr,
    double target_rms_db
) {
    auto a = render_loop_clip(orig_44k, sr, 3.6);
    auto b = render_loop_clip(rem_44k, sr, 3.6);

    // Match A and B loudness fairly to target_rms_db with soft-knee ceiling (-1.0 dBFS)
    surface_dsp::finalize_surface_loop(a, sr, target_rms_db);
    surface_dsp::finalize_surface_loop(b, sr, target_rms_db);

    std::vector<double> ab;
    ab.reserve(a.size() + b.size() + sr);
    ab.insert(ab.end(), a.begin(), a.end());
    ab.insert(ab.end(), static_cast<size_t>(sr * 0.45), 0.0);
    size_t beep_n = static_cast<size_t>(sr * 0.10);
    for (size_t i = 0; i < beep_n; ++i) {
        double t = static_cast<double>(i) / static_cast<double>(sr);
        double env = std::sin(dsp::kPi * static_cast<double>(i) / static_cast<double>(beep_n));
        ab.push_back(0.10 * env * std::sin(dsp::kTwoPi * 880.0 * t));
    }
    ab.insert(ab.end(), static_cast<size_t>(sr * 0.40), 0.0);
    ab.insert(ab.end(), b.begin(), b.end());
    write_wav_mono16(out_path.string(), ab, sr);
}

struct RemasteredEntry {
    std::string rel_path;
    std::string role_label;
    double target_rms_db = -16.74;
    dsp::SpectralStats before;
    dsp::SpectralStats after;
    double seam_after = 0.0;
    std::string sha256_hex;
    size_t frames = 0;
    double rms_db = 0.0;
    double peak_db = 0.0;
};

int main(int argc, char** argv) {
    try {
        fs::path root = (argc >= 2) ? fs::path(argv[1]) : fs::current_path();
        fs::path orig_dir = root / "tools" / "audio" / "remaster_surfaces" / "originals";
        fs::path out_root = root / "tools" / "audio" / "remaster_surfaces" / "out";
        fs::path out_bank = out_root / "bank";
        fs::path out_ab = out_root / "ab_previews";
        fs::create_directories(out_bank);
        fs::create_directories(out_ab);

        constexpr int kSR = 44100;
        constexpr double kRollRms = -16.74;
        constexpr double kSlipRms = -13.30;

        // Preload key original sources upsampled to 44.1 kHz
        auto orig_gravel = load_upsampled(orig_dir / "artofrally" / "gravel.wav", kSR);
        auto orig_grass = load_upsampled(orig_dir / "artofrally" / "grass.wav", kSR);
        auto orig_cmr4_grv_s = load_upsampled(orig_dir / "cmr4" / "gravel" / "grv_es1.wav", kSR);
        auto orig_cmr4_drt_r = load_upsampled(orig_dir / "cmr4" / "dirt" / "drt_er11.wav", kSR);
        auto orig_cmr4_drt_s = load_upsampled(orig_dir / "cmr4" / "dirt" / "drt_es1.wav", kSR);
        auto orig_cmr4_grs_s = load_upsampled(orig_dir / "cmr4" / "grass" / "grs_es1.wav", kSR);
        auto orig_sand_legacy = load_upsampled(orig_dir / "legacy" / "surf_sand.wav", kSR);
        auto orig_rumble = load_upsampled(orig_dir / "legacy" / "surf_rumble.wav", kSR);

        std::vector<RemasteredEntry> report;

        auto save_and_record = [&](const std::string& rel_path,
                                   const std::string& role_label,
                                   const std::vector<double>& orig_ref,
                                   std::vector<double> rem,
                                   double target_rms_db,
                                   const std::string& ab_name) {
            surface_dsp::finalize_surface_loop(rem, kSR, target_rms_db);
            fs::path dst = out_bank / fs::path(rel_path);
            fs::create_directories(dst.parent_path());
            write_wav_mono16(dst.string(), rem, kSR);

            RemasteredEntry e;
            e.rel_path = rel_path;
            e.role_label = role_label;
            e.target_rms_db = target_rms_db;
            e.before = dsp::analyze_signal(orig_ref, kSR);
            e.after = dsp::analyze_signal(rem, kSR);
            e.seam_after = std::abs(rem.front() - rem.back());
            e.sha256_hex = sha256::hash_file_hex(dst.string());
            e.frames = rem.size();
            e.rms_db = e.after.rms_db;
            e.peak_db = e.after.peak_db;
            report.push_back(e);

            if (!ab_name.empty()) {
                write_ab_preview(out_ab / ab_name, orig_ref, rem, kSR, target_rms_db);
            }
        };

        // ---------------------------------------------------------------------
        // 1. GRAVEL ROLL (artofrally/gravel.wav)
        // Clean <70 Hz mud so engine breathes, add crisp fine pebble impacts (2.5-8.5 kHz)
        // ---------------------------------------------------------------------
        {
            auto x = surface_dsp::bake_seamless_loop(orig_gravel, kSR, 80.0);
            auto env = surface_dsp::extract_slow_envelope(x, kSR, 10.0);
            x = dsp::filter_circular(x, dsp::Biquad::make_hpf(kSR, 72.0, 0.707));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 150.0, 0.9, -2.2));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 420.0, 0.85, 1.6));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 2600.0, 0.8, 3.0));
            auto pebbles = surface_dsp::generate_granular_layer(x.size(), kSR, 115.0, 2400.0, 8200.0, 0.35, 1.5, 5.5, 0x1001ULL);
            for (size_t i = 0; i < x.size(); ++i) pebbles[i] *= env[i];
            surface_dsp::add_scaled_layer(x, pebbles, 0.28);
            auto grit = surface_dsp::generate_band_noise(x.size(), kSR, 3500.0, 9500.0, 0x1002ULL);
            for (size_t i = 0; i < x.size(); ++i) grit[i] *= env[i];
            surface_dsp::add_scaled_layer(x, grit, 0.14);
            x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, 10500.0, 0.707));
            save_and_record("artofrally/gravel.wav", "gravel roll", orig_gravel, x, kRollRms, "01_gravel_roll_AB.wav");
        }

        // ---------------------------------------------------------------------
        // 2. GRAVEL SKID (remastered/gravel_skid.wav) — distinct aggressive stone spray!
        // ---------------------------------------------------------------------
        {
            auto x = surface_dsp::bake_seamless_loop(orig_gravel, kSR, 80.0);
            auto cmr_s = surface_dsp::tile_to_length(surface_dsp::bake_seamless_loop(orig_cmr4_grv_s, kSR, 60.0), x.size());
            surface_dsp::add_scaled_layer(x, cmr_s, 0.65);
            auto env = surface_dsp::extract_slow_envelope(x, kSR, 14.0);
            x = dsp::filter_circular(x, dsp::Biquad::make_hpf(kSR, 95.0, 0.707));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 1600.0, 0.75, 3.2));
            x = dsp::filter_circular(x, dsp::Biquad::make_high_shelf(kSR, 3500.0, 0.85, 2.5));
            auto spray = surface_dsp::generate_granular_layer(x.size(), kSR, 270.0, 1500.0, 7800.0, 0.30, 1.8, 6.5, 0x1003ULL);
            for (size_t i = 0; i < x.size(); ++i) spray[i] *= env[i];
            surface_dsp::add_scaled_layer(x, spray, 0.42);
            auto scrape = surface_dsp::generate_band_noise(x.size(), kSR, 1800.0, 8800.0, 0x1004ULL);
            surface_dsp::add_scaled_layer(x, scrape, 0.22);
            // Gentle analog glue for dense gravel digging feel
            double r0 = dsp::compute_rms(x);
            for (double& v : x) v = 0.80 * v + 0.20 * dsp::warm_saturate(v / std::max(r0, 1e-6), 1.6, 0.05) * r0;
            x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, 10200.0, 0.707));
            save_and_record("remastered/gravel_skid.wav", "gravel skid", orig_gravel, x, kSlipRms, "02_gravel_skid_AB.wav");
        }

        // ---------------------------------------------------------------------
        // 3. DIRT ROLL & SKID (remastered/dirt_roll.wav, remastered/dirt_skid.wav)
        // Earthier, drier, warmer midrange, fewer hard rock pings than gravel
        // ---------------------------------------------------------------------
        std::vector<double> dirt_roll_ref;
        {
            auto x = surface_dsp::bake_seamless_loop(orig_gravel, kSR, 80.0);
            auto drt = surface_dsp::tile_to_length(surface_dsp::bake_seamless_loop(orig_cmr4_drt_r, kSR, 60.0), x.size());
            surface_dsp::add_scaled_layer(x, drt, 0.55);
            auto env = surface_dsp::extract_slow_envelope(x, kSR, 10.0);
            x = dsp::filter_circular(x, dsp::Biquad::make_hpf(kSR, 68.0, 0.707));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 480.0, 0.80, 2.8));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 1900.0, 0.85, 1.5));
            auto dust_grains = surface_dsp::generate_granular_layer(x.size(), kSR, 90.0, 1200.0, 4800.0, 0.85, 2.5, 7.5, 0x2001ULL);
            for (size_t i = 0; i < x.size(); ++i) dust_grains[i] *= env[i];
            surface_dsp::add_scaled_layer(x, dust_grains, 0.22);
            auto dry_air = surface_dsp::generate_band_noise(x.size(), kSR, 2400.0, 7200.0, 0x2002ULL);
            surface_dsp::add_scaled_layer(x, dry_air, 0.14);
            x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, 7600.0, 0.707));
            dirt_roll_ref = x;
            save_and_record("remastered/dirt_roll.wav", "dirt roll", orig_gravel, x, kRollRms, "03_dirt_roll_AB.wav");
        }
        std::vector<double> dirt_skid_ref;
        {
            auto x = surface_dsp::bake_seamless_loop(orig_gravel, kSR, 80.0);
            auto drt_s = surface_dsp::tile_to_length(surface_dsp::bake_seamless_loop(orig_cmr4_drt_s, kSR, 60.0), x.size());
            surface_dsp::add_scaled_layer(x, drt_s, 0.75);
            auto env = surface_dsp::extract_slow_envelope(x, kSR, 12.0);
            x = dsp::filter_circular(x, dsp::Biquad::make_hpf(kSR, 85.0, 0.707));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 620.0, 0.75, 2.6));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 2100.0, 0.80, 2.4));
            auto clods = surface_dsp::generate_granular_layer(x.size(), kSR, 175.0, 900.0, 5200.0, 0.80, 3.0, 8.5, 0x2003ULL);
            for (size_t i = 0; i < x.size(); ++i) clods[i] *= env[i];
            surface_dsp::add_scaled_layer(x, clods, 0.30);
            auto dust = surface_dsp::generate_band_noise(x.size(), kSR, 1600.0, 7000.0, 0x2004ULL);
            surface_dsp::add_scaled_layer(x, dust, 0.22);
            x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, 7800.0, 0.707));
            dirt_skid_ref = x;
            save_and_record("remastered/dirt_skid.wav", "dirt skid", orig_gravel, x, kSlipRms, "04_dirt_skid_AB.wav");
        }

        // ---------------------------------------------------------------------
        // 4. SNOW ROLL & SKID DERIVED FROM DIRT (remastered/snow_roll.wav, remastered/snow_skid.wav)
        // Acoustic character of tires on packed/deep snow:
        // - Soft cushioned low-mid body (160-320 Hz), deep scoop in 600-1300 Hz (no rock clatter!)
        // - Soft-attack crystalline snow crunch (2.2-6.8 kHz, 2.2ms attack, 7-18ms decay)
        // - Powdery cold snow friction hiss (3.8-9.5 kHz)
        // ---------------------------------------------------------------------
        {
            auto x = dirt_roll_ref;
            auto env = surface_dsp::extract_slow_envelope(x, kSR, 8.0);
            // Transform dirt body into muffled, cushioned snowpack base
            x = dsp::filter_circular(x, dsp::Biquad::make_hpf(kSR, 75.0, 0.707));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 210.0, 0.85, 2.5));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 820.0, 0.70, -7.5)); // remove earthy/stony mids!
            x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, 3200.0, 0.707));       // soften dirt transients

            // Layer 1: Crystalline snowpack crunch (soft-attack micro-crushing)
            auto crunch = surface_dsp::generate_granular_layer(x.size(), kSR, 145.0, 2100.0, 6600.0, 2.2, 7.0, 18.0, 0x3001ULL);
            crunch = dsp::filter_circular(crunch, dsp::Biquad::make_hpf(kSR, 1800.0, 0.8));
            for (size_t i = 0; i < x.size(); ++i) crunch[i] *= env[i];
            surface_dsp::add_scaled_layer(x, crunch, 0.62);

            // Layer 2: Fine cold powdery hiss (dry snow compressing under tread)
            auto powder = surface_dsp::generate_band_noise(x.size(), kSR, 3600.0, 9600.0, 0x3002ULL);
            for (size_t i = 0; i < x.size(); ++i) powder[i] *= (0.7 + 0.3 * env[i]);
            surface_dsp::add_scaled_layer(x, powder, 0.34);

            x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, 10200.0, 0.707));
            save_and_record("remastered/snow_roll.wav", "snow roll (from dirt)", dirt_roll_ref, x, kRollRms, "05_snow_from_dirt_roll_AB.wav");
        }
        {
            auto x = dirt_skid_ref;
            auto env = surface_dsp::extract_slow_envelope(x, kSR, 11.0);
            x = dsp::filter_circular(x, dsp::Biquad::make_hpf(kSR, 110.0, 0.707));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 780.0, 0.70, -6.5)); // remove hard dirt/gravel mid grit
            x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, 3600.0, 0.707));

            // Dense snow-shave crunch + powdery sliding spray
            auto snow_shave = surface_dsp::generate_granular_layer(x.size(), kSR, 230.0, 1800.0, 6800.0, 1.8, 6.0, 15.0, 0x3003ULL);
            snow_shave = dsp::filter_circular(snow_shave, dsp::Biquad::make_hpf(kSR, 1500.0, 0.8));
            for (size_t i = 0; i < x.size(); ++i) snow_shave[i] *= env[i];
            surface_dsp::add_scaled_layer(x, snow_shave, 0.72);

            auto spray_powder = surface_dsp::generate_band_noise(x.size(), kSR, 2400.0, 9200.0, 0x3004ULL);
            for (size_t i = 0; i < x.size(); ++i) spray_powder[i] *= (0.65 + 0.35 * env[i]);
            surface_dsp::add_scaled_layer(x, spray_powder, 0.58);

            x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, 10200.0, 0.707));
            save_and_record("remastered/snow_skid.wav", "snow skid (from dirt)", dirt_skid_ref, x, kSlipRms, "06_snow_from_dirt_skid_AB.wav");
        }

        // ---------------------------------------------------------------------
        // 5. SAND ROLL (remastered/sand_roll.wav)
        // Silky continuous granular sand drag, damped lows, zero sharp rocks
        // ---------------------------------------------------------------------
        {
            auto x = surface_dsp::bake_seamless_loop(orig_gravel, kSR, 80.0);
            auto sl = surface_dsp::tile_to_length(surface_dsp::bake_seamless_loop(orig_sand_legacy, kSR, 80.0), x.size());
            surface_dsp::add_scaled_layer(x, sl, 0.50);
            auto env = surface_dsp::extract_slow_envelope(x, kSR, 9.0);
            x = dsp::filter_circular(x, dsp::Biquad::make_hpf(kSR, 92.0, 0.707));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 300.0, 0.85, -1.5));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 1800.0, 0.75, 2.5));
            auto sizzle = surface_dsp::generate_band_noise(x.size(), kSR, 1600.0, 6800.0, 0x4001ULL);
            for (size_t i = 0; i < x.size(); ++i) sizzle[i] *= env[i];
            surface_dsp::add_scaled_layer(x, sizzle, 0.32);
            x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, 7800.0, 0.707));
            save_and_record("remastered/sand_roll.wav", "sand roll", orig_gravel, x, kRollRms, "07_sand_roll_AB.wav");
        }

        // ---------------------------------------------------------------------
        // 6. GRASS ROLL & SKID (artofrally/grass.wav, remastered/grass_skid.wav)
        // Clean 26.3% <80 Hz sub-boom, enhance crisp organic turf/foliage brush
        // ---------------------------------------------------------------------
        {
            auto x = surface_dsp::bake_seamless_loop(orig_grass, kSR, 80.0);
            auto env = surface_dsp::extract_slow_envelope(x, kSR, 10.0);
            x = dsp::filter_circular(x, dsp::Biquad::make_hpf(kSR, 88.0, 0.707));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 240.0, 0.9, -1.5));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 2600.0, 0.8, 2.6));
            auto brush = surface_dsp::generate_band_noise(x.size(), kSR, 2800.0, 8200.0, 0x5001ULL);
            for (size_t i = 0; i < x.size(); ++i) brush[i] *= env[i];
            surface_dsp::add_scaled_layer(x, brush, 0.18);
            x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, 9200.0, 0.707));
            save_and_record("artofrally/grass.wav", "grass roll", orig_grass, x, kRollRms, "08_grass_roll_AB.wav");
        }
        {
            auto x = surface_dsp::bake_seamless_loop(orig_grass, kSR, 80.0);
            auto grs_s = surface_dsp::tile_to_length(surface_dsp::bake_seamless_loop(orig_cmr4_grs_s, kSR, 60.0), x.size());
            surface_dsp::add_scaled_layer(x, grs_s, 0.70);
            auto env = surface_dsp::extract_slow_envelope(x, kSR, 12.0);
            x = dsp::filter_circular(x, dsp::Biquad::make_hpf(kSR, 115.0, 0.707));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 2200.0, 0.75, 2.5));
            auto turf = surface_dsp::generate_granular_layer(x.size(), kSR, 150.0, 1400.0, 6200.0, 1.0, 3.0, 8.0, 0x5002ULL);
            for (size_t i = 0; i < x.size(); ++i) turf[i] *= env[i];
            surface_dsp::add_scaled_layer(x, turf, 0.28);
            x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, 9000.0, 0.707));
            save_and_record("remastered/grass_skid.wav", "grass skid", orig_grass, x, kSlipRms, "09_grass_skid_AB.wav");
        }

        // ---------------------------------------------------------------------
        // 7. TARMAC (tar_er21 roll, tar_s2 skid, tar_p2 peel, tar_l2 lock)
        // Upsample 44.1kHz, restore asphalt fine grain on roll, warm classic rubber scrub on slip
        // ---------------------------------------------------------------------
        {
            auto orig = load_upsampled(orig_dir / "cmr4" / "tarmac" / "tar_er21.wav", kSR);
            auto x = surface_dsp::bake_seamless_loop(orig, kSR, 70.0);
            auto env = surface_dsp::extract_slow_envelope(x, kSR, 10.0);
            x = dsp::filter_circular(x, dsp::Biquad::make_hpf(kSR, 55.0, 0.707));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 220.0, 0.85, 1.8));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 2400.0, 0.8, 2.5));
            auto grain = surface_dsp::generate_band_noise(x.size(), kSR, 2800.0, 8500.0, 0x6001ULL);
            for (size_t i = 0; i < x.size(); ++i) grain[i] *= env[i];
            surface_dsp::add_scaled_layer(x, grain, 0.24);
            x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, 9200.0, 0.707));
            save_and_record("cmr4/tarmac/tar_er21.wav", "tarmac roll", orig, x, kRollRms, "10_tarmac_roll_AB.wav");
        }
        auto remaster_tarmac_slip = [&](const std::string& fname, const std::string& label, const std::string& ab, uint64_t seed) {
            auto orig = load_upsampled(orig_dir / "cmr4" / "tarmac" / fname, kSR);
            auto x = surface_dsp::bake_seamless_loop(orig, kSR, 65.0);
            auto env = surface_dsp::extract_slow_envelope(x, kSR, 14.0);
            x = dsp::filter_circular(x, dsp::Biquad::make_hpf(kSR, 120.0, 0.707));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 580.0, 0.80, 3.2));   // warm rubber scrub body
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 2600.0, 1.4, -3.2));  // tame harsh nasal lo-fi whistle
            x = dsp::filter_circular(x, dsp::Biquad::make_high_shelf(kSR, 4200.0, 0.85, 2.0));
            // Subtle warm rubber friction grain
            auto scrub = surface_dsp::generate_band_noise(x.size(), kSR, 1400.0, 7200.0, seed);
            for (size_t i = 0; i < x.size(); ++i) scrub[i] *= env[i];
            surface_dsp::add_scaled_layer(x, scrub, 0.16);
            double r0 = dsp::compute_rms(x);
            for (double& v : x) v = 0.82 * v + 0.18 * dsp::warm_saturate(v / std::max(r0, 1e-6), 1.5, 0.06) * r0;
            x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, 8600.0, 0.707));
            save_and_record("cmr4/tarmac/" + fname, label, orig, x, kSlipRms, ab);
        };
        remaster_tarmac_slip("tar_s2.wav", "tarmac skid", "11_tarmac_skid_AB.wav", 0x6002ULL);
        remaster_tarmac_slip("tar_p2.wav", "tarmac peel", "12_tarmac_peel_AB.wav", 0x6003ULL);
        remaster_tarmac_slip("tar_l2.wav", "tarmac lock", "13_tarmac_lock_AB.wav", 0x6004ULL);

        // ---------------------------------------------------------------------
        // 8. WOOD BRIDGE (29_o00 ext roll, 29_i00 int roll, 29_sko00-03, 29_ski00-03)
        // Expand 0.15s metronomic roll to rich 1.35s 9-plank deck loop + true int/ext split!
        // ---------------------------------------------------------------------
        auto build_wood_roll = [&](const std::string& fname, bool is_interior, const std::string& ab, uint64_t seed) {
            auto orig = load_upsampled(orig_dir / "cmr2" / "29" / fname, kSR);
            surface_dsp::Rng rng(seed);
            // Tile 9 planks (~1.35s) with organic per-plank amplitude & subtle timber resonance variation
            const int num_planks = 9;
            std::vector<double> deck;
            deck.reserve(orig.size() * num_planks);
            for (int p = 0; p < num_planks; ++p) {
                double amp = rng.range(0.82, 1.18);
                for (double v : orig) deck.push_back(v * amp);
            }
            auto x = surface_dsp::bake_seamless_loop(deck, kSR, 50.0);
            auto env = surface_dsp::extract_slow_envelope(x, kSR, 18.0);
            x = dsp::filter_circular(x, dsp::Biquad::make_hpf(kSR, 55.0, 0.707));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 155.0, 1.0, -2.5));  // reduce narrow 80-250 Hz boxiness
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 440.0, 0.85, 4.5));  // hollow wooden deck body
            // Add organic wooden plank clatter/creak grains synchronized to plank hits
            auto clatter = surface_dsp::generate_granular_layer(
                x.size(), kSR, 38.0,
                is_interior ? 320.0 : 520.0,
                is_interior ? 1900.0 : 3400.0,
                0.6, 5.0, 16.0, seed ^ 0xAAULL
            );
            for (size_t i = 0; i < x.size(); ++i) clatter[i] *= env[i];
            surface_dsp::add_scaled_layer(x, clatter, is_interior ? 0.34 : 0.46);
            x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, is_interior ? 2500.0 : 6600.0, 0.707));
            save_and_record("cmr2/29/" + fname, is_interior ? "wood bridge int roll" : "wood bridge ext roll", orig, x, kRollRms, ab);
        };
        build_wood_roll("29_o00.wav", false, "14_wood_bridge_ext_roll_AB.wav", 0x7001ULL);
        build_wood_roll("29_i00.wav", true,  "15_wood_bridge_int_roll_AB.wav", 0x7002ULL);

        for (int idx = 0; idx < 4; ++idx) {
            std::string s_ext = "29_sko0" + std::to_string(idx) + ".wav";
            std::string s_int = "29_ski0" + std::to_string(idx) + ".wav";
            auto orig_e = load_upsampled(orig_dir / "cmr2" / "29" / s_ext, kSR);
            auto proc_wood_skid = [&](const std::vector<double>& src, bool is_int, uint64_t seed) {
                auto x = surface_dsp::bake_seamless_loop(src, kSR, 65.0);
                auto env = surface_dsp::extract_slow_envelope(x, kSR, 14.0);
                x = dsp::filter_circular(x, dsp::Biquad::make_hpf(kSR, 110.0, 0.707));
                x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 520.0, 0.80, 4.0));   // wooden deck scrape body
                x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 2200.0, 1.3, -4.0));  // tame narrow screech on 02/03
                auto scrape = surface_dsp::generate_band_noise(x.size(), kSR, 450.0, is_int ? 2600.0 : 5800.0, seed);
                for (size_t i = 0; i < x.size(); ++i) scrape[i] *= env[i];
                surface_dsp::add_scaled_layer(x, scrape, 0.24);
                x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, is_int ? 3100.0 : 7200.0, 0.707));
                return x;
            };
            auto rem_e = proc_wood_skid(orig_e, false, 0x7100ULL + idx);
            auto rem_i = proc_wood_skid(orig_e, true,  0x7200ULL + idx);
            save_and_record("cmr2/29/" + s_ext, "wood bridge ext skid", orig_e, rem_e, kSlipRms, idx == 2 ? "16_wood_bridge_skid_AB.wav" : "");
            save_and_record("cmr2/29/" + s_int, "wood bridge int skid", orig_e, rem_i, kSlipRms, "");
        }

        // ---------------------------------------------------------------------
        // 9. RUMBLE STRIP (legacy/surf_rumble.wav)
        // Fix 0.1733 seam click, tame 55.2% >4 kHz hiss, add real curb percussion in 90-380 Hz!
        // ---------------------------------------------------------------------
        {
            auto x = surface_dsp::bake_seamless_loop(orig_rumble, kSR, 90.0);
            x = dsp::filter_circular(x, dsp::Biquad::make_hpf(kSR, 45.0, 0.707));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 170.0, 0.75, 7.5));
            x = dsp::filter_circular(x, dsp::Biquad::make_peak(kSR, 420.0, 0.85, 3.5));
            x = dsp::filter_circular(x, dsp::Biquad::make_high_shelf(kSR, 3000.0, 0.85, -6.0));
            x = dsp::filter_circular(x, dsp::Biquad::make_lpf(kSR, 4800.0, 0.707));
            save_and_record("legacy/surf_rumble.wav", "rumble strip", orig_rumble, x, kRollRms, "17_rumble_AB.wav");
        }

        // Write Markdown report + metadata JSON for apply_to_game.py
        std::ofstream rep(out_root / "surface_remaster_report.md", std::ios::binary);
        rep << "# Surface Audio Remaster Report (44.1 kHz, 0 Clipping, Zero-Seam)\n\n";
        rep << "| File | Role | Peak (dBFS) | RMS (dB) | Seam | <80 Hz A→B | 80–250 A→B | 250–1k A→B | 1k–4k A→B | >4k A→B |\n";
        rep << "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|\n";

        std::ofstream meta(out_root / "remaster_meta.json", std::ios::binary);
        meta << "{\n  \"rate_hz\": " << kSR << ",\n  \"files\": {\n";

        std::cout << "=== Surface Audio Remaster Summary (44.1 kHz) ===\n";
        for (size_t i = 0; i < report.size(); ++i) {
            const auto& e = report[i];
            std::cout << std::left << std::setw(30) << e.rel_path << " | "
                      << std::setw(21) << e.role_label << " | "
                      << std::right << std::fixed << std::setprecision(2)
                      << "pk=" << std::setw(6) << e.peak_db << " rms=" << std::setw(6) << e.rms_db
                      << " seam=" << std::setprecision(4) << e.seam_after
                      << std::setprecision(1)
                      << " | >4k: " << e.before.band_high << "%->" << e.after.band_high << "%\n";

            rep << std::fixed << std::setprecision(2)
                << "| `" << e.rel_path << "` | " << e.role_label
                << " | " << e.peak_db << " | " << e.rms_db
                << " | " << std::setprecision(4) << e.seam_after
                << std::setprecision(1)
                << " | " << e.before.band_sub << "% → " << e.after.band_sub << "%"
                << " | " << e.before.band_low << "% → " << e.after.band_low << "%"
                << " | " << e.before.band_mid << "% → " << e.after.band_mid << "%"
                << " | " << e.before.band_himid << "% → " << e.after.band_himid << "%"
                << " | " << e.before.band_high << "% → " << e.after.band_high << "% |\n";

            meta << "    \"" << e.rel_path << "\": {\"sha256\": \"" << e.sha256_hex
                 << "\", \"frames\": " << e.frames
                 << ", \"rms_dbfs\": " << std::fixed << std::setprecision(3) << e.rms_db
                 << ", \"peak_dbfs\": " << e.peak_db << "}"
                 << (i + 1 < report.size() ? "," : "") << "\n";
        }
        meta << "  }\n}\n";
        std::cout << "\nDone! Outputs written to: " << out_root.string() << "\n";
        return 0;
    } catch (const std::exception& ex) {
        std::cerr << "ERROR: " << ex.what() << "\n";
        return 1;
    }
}
