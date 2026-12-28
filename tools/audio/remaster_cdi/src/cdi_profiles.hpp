#pragma once

#include <algorithm>
#include <cmath>
#include <string>
#include <vector>

struct PartialSpec {
    double mult_of_fire; // 1.0 = primary firing order (2.0 for 4-cyl, 3.0 for 6-cyl, 4.0 for V8)
    double weight;
};

struct BankAcousticProfile {
    std::string bank_rel;     // e.g. "gt3-bank/porsche-911-24s"
    std::string slug;         // e.g. "gt3-bank__porsche-911-24s"
    std::string label;        // human-readable description
    double firing_order = 2.0; // ignitions per crankshaft rev (4-cyl=2, 6-cyl=3, V8=4)

    // Base EQ (interpolated smoothly with rpm_norm and layer role engine/exhaust/coast)
    double hpf_hz = 42.0;
    double mud_cut_hz = 200.0;
    double mud_cut_db_eng = -4.2;
    double mud_cut_db_exh = -2.8;

    double body_hz = 95.0;
    double body_db_eng = 1.4;
    double body_db_exh = 2.4;

    double mid_fill_hz = 520.0;   // warm midrange throat fill (important for hollow banks like A110)
    double mid_fill_db = 0.0;

    double presence_hz_lo = 1250.0;
    double presence_hz_hi = 1850.0;
    double presence_db_eng = 5.5;
    double presence_db_exh = 4.8;

    double air_shelf_hz = 3000.0;
    double air_shelf_db = 3.0;
    double lpf_hz_eng = 8200.0;
    double lpf_hz_exh = 7200.0;

    // Phase-locked additive synthesis
    double additive_mix_eng = 0.18;
    double additive_mix_exh = 0.20;
    double mech_air_mix = 0.035; // subtle cooling-fan / valvetrain mechanical air (engine layers)
    double mech_air_hz = 3200.0;
    std::vector<PartialSpec> eng_partials;
    std::vector<PartialSpec> exh_partials;

    // Dynamics & warm classic saturation
    double pulse_expand = 0.22;
    double sat_low_drive = 1.20;
    double sat_mid_drive = 1.70;
    double sat_hi_drive = 2.25;
    double sat_mix = 0.24;
    double exciter_mix_eng = 0.28;
    double exciter_mix_exh = 0.25;
    double exciter_hpf_hz = 850.0;
    double exciter_lpf_hz = 4200.0;
};

struct CarSweepDef {
    std::string car_key;
    std::string display_name;
    std::string engine_type;
    std::string bank_rel;
    double idle_rpm = 900.0;
    double max_rpm = 6800.0;
};

inline std::vector<BankAcousticProfile> build_cdi_bank_profiles() {
    std::vector<BankAcousticProfile> v;

    // 1. Porsche 356 A/B GS — Air-cooled Flat-4 Boxer (4-cam)
    {
        BankAcousticProfile b;
        b.bank_rel = "engine/rt-porsche-356b-2000gs";
        b.slug = "engine__rt-porsche-356b-2000gs";
        b.label = "Porsche 356B 2000 GS (F4 Boxer Air-Cooled)";
        b.firing_order = 2.0;
        b.hpf_hz = 44.0;
        b.mud_cut_hz = 200.0; b.mud_cut_db_eng = -4.6; b.mud_cut_db_exh = -2.8;
        b.body_hz = 95.0; b.body_db_eng = 1.4; b.body_db_exh = 2.4;
        b.mid_fill_hz = 520.0; b.mid_fill_db = 1.0;
        b.presence_hz_lo = 1250.0; b.presence_hz_hi = 1850.0;
        b.presence_db_eng = 6.0; b.presence_db_exh = 5.0;
        b.air_shelf_hz = 3000.0; b.air_shelf_db = 3.5;
        b.lpf_hz_eng = 8200.0; b.lpf_hz_exh = 7400.0;
        b.additive_mix_eng = 0.19; b.additive_mix_exh = 0.21;
        b.mech_air_mix = 0.048; b.mech_air_hz = 3300.0;
        b.eng_partials = {{1.0,0.40},{2.0,0.52},{3.0,0.50},{4.0,0.46},{5.0,0.35},{6.0,0.32},{8.0,0.26},{10.0,0.20},{12.0,0.16},{16.0,0.12}};
        b.exh_partials = {{0.5,0.34},{1.0,0.65},{1.5,0.36},{2.0,0.58},{3.0,0.48},{4.0,0.38},{5.0,0.28},{6.0,0.22},{8.0,0.16}};
        b.pulse_expand = 0.23;
        b.sat_low_drive = 1.20; b.sat_mid_drive = 1.75; b.sat_hi_drive = 2.30; b.sat_mix = 0.24;
        b.exciter_mix_eng = 0.30; b.exciter_mix_exh = 0.27;
        v.push_back(b);
    }

    // 2. Porsche 911 2.4 S — Dedicated Air-Cooled Flat-6 Boxer (MFI, 1972-73)!
    // Original bank has 99.2% energy below 250 Hz (71.6% <80 Hz): clean excess sub-mud aggressively
    // and restore the iconic singing Flat-6 midrange + air-cooled cooling-fan harmonic sheen!
    {
        BankAcousticProfile b;
        b.bank_rel = "gt3-bank/porsche-911-24s";
        b.slug = "gt3-bank__porsche-911-24s";
        b.label = "Porsche 911 2.4 S (F6 Air-Cooled Dedicated)";
        b.firing_order = 3.0;
        b.hpf_hz = 56.0;
        b.mud_cut_hz = 195.0; b.mud_cut_db_eng = -6.2; b.mud_cut_db_exh = -4.5;
        b.body_hz = 115.0; b.body_db_eng = 0.5; b.body_db_exh = 1.6;
        b.mid_fill_hz = 620.0; b.mid_fill_db = 4.5;
        b.presence_hz_lo = 1450.0; b.presence_hz_hi = 2350.0;
        b.presence_db_eng = 7.5; b.presence_db_exh = 6.8;
        b.air_shelf_hz = 3200.0; b.air_shelf_db = 4.2;
        b.lpf_hz_eng = 9200.0; b.lpf_hz_exh = 8400.0;
        b.additive_mix_eng = 0.28; b.additive_mix_exh = 0.30;
        b.mech_air_mix = 0.070; b.mech_air_hz = 3800.0; // unmistakable 911 air-cooled cooling fan & MFI whine
        b.eng_partials = {{1.0,0.48},{1.5,0.46},{2.0,0.68},{3.0,0.62},{4.0,0.52},{5.0,0.38},{6.0,0.32},{8.0,0.22},{10.0,0.16}};
        b.exh_partials = {{0.5,0.28},{1.0,0.62},{1.5,0.48},{2.0,0.68},{3.0,0.58},{4.0,0.46},{5.0,0.32},{6.0,0.24},{8.0,0.16}};
        b.pulse_expand = 0.24;
        b.sat_low_drive = 1.20; b.sat_mid_drive = 1.85; b.sat_hi_drive = 2.50; b.sat_mix = 0.28;
        b.exciter_mix_eng = 0.38; b.exciter_mix_exh = 0.36;
        b.exciter_hpf_hz = 880.0; b.exciter_lpf_hz = 4800.0;
        v.push_back(b);
    }

    // 3. Lancia Fulvia HF & Vodka V4 — Narrow-Angle V4 Twin-Carb
    {
        BankAcousticProfile b;
        b.bank_rel = "gt3-bank/trueno-gt-apex";
        b.slug = "gt3-bank__trueno-gt-apex";
        b.label = "Lancia Fulvia HF / Vodka V4 (V4 Twin-Carb)";
        b.firing_order = 2.0;
        b.hpf_hz = 45.0;
        b.mud_cut_hz = 195.0; b.mud_cut_db_eng = -4.8; b.mud_cut_db_exh = -3.4;
        b.body_hz = 100.0; b.body_db_eng = 1.2; b.body_db_exh = 2.0;
        b.mid_fill_hz = 540.0; b.mid_fill_db = 2.2;
        b.presence_hz_lo = 1350.0; b.presence_hz_hi = 2050.0;
        b.presence_db_eng = 5.4; b.presence_db_exh = 4.8;
        b.air_shelf_hz = 3200.0; b.air_shelf_db = 2.8;
        b.lpf_hz_eng = 8200.0; b.lpf_hz_exh = 7400.0;
        b.additive_mix_eng = 0.19; b.additive_mix_exh = 0.20;
        b.mech_air_mix = 0.035; b.mech_air_hz = 3100.0;
        b.eng_partials = {{0.5,0.22},{1.0,0.46},{1.5,0.34},{2.0,0.54},{3.0,0.48},{4.0,0.40},{6.0,0.30},{8.0,0.22},{10.0,0.16}};
        b.exh_partials = {{0.5,0.32},{1.0,0.62},{1.5,0.40},{2.0,0.56},{3.0,0.46},{4.0,0.34},{6.0,0.24},{8.0,0.16}};
        b.pulse_expand = 0.22;
        b.sat_low_drive = 1.18; b.sat_mid_drive = 1.72; b.sat_hi_drive = 2.25; b.sat_mix = 0.23;
        b.exciter_mix_eng = 0.28; b.exciter_mix_exh = 0.25;
        v.push_back(b);
    }

    // 4. GAZ-24 Volga ZMZ-402 — Heavy Classic 2.4L Pushrod I4 (18-20 kHz source, squashed)
    {
        BankAcousticProfile b;
        b.bank_rel = "gt3-bank/zmz-402";
        b.slug = "gt3-bank__zmz-402";
        b.label = "GAZ-24 Volga ZMZ-402 (I4 Pushrod Classic)";
        b.firing_order = 2.0;
        b.hpf_hz = 40.0;
        b.mud_cut_hz = 190.0; b.mud_cut_db_eng = -3.6; b.mud_cut_db_exh = -2.6;
        b.body_hz = 92.0; b.body_db_eng = 2.2; b.body_db_exh = 2.8;
        b.mid_fill_hz = 480.0; b.mid_fill_db = 1.8;
        b.presence_hz_lo = 1150.0; b.presence_hz_hi = 1650.0;
        b.presence_db_eng = 4.0; b.presence_db_exh = 3.6;
        b.air_shelf_hz = 2800.0; b.air_shelf_db = 1.8;
        b.lpf_hz_eng = 6800.0; b.lpf_hz_exh = 6200.0; // warm classic iron-block roll-off
        b.additive_mix_eng = 0.18; b.additive_mix_exh = 0.20;
        b.mech_air_mix = 0.028; b.mech_air_hz = 2500.0;
        b.eng_partials = {{0.5,0.24},{1.0,0.58},{2.0,0.56},{3.0,0.44},{4.0,0.34},{6.0,0.22},{8.0,0.14}};
        b.exh_partials = {{0.5,0.34},{1.0,0.68},{1.5,0.26},{2.0,0.56},{3.0,0.40},{4.0,0.28},{6.0,0.18}};
        b.pulse_expand = 0.26; // recover dynamics from 6.4 dB crest
        b.sat_low_drive = 1.25; b.sat_mid_drive = 1.65; b.sat_hi_drive = 2.00; b.sat_mix = 0.22;
        b.exciter_mix_eng = 0.20; b.exciter_mix_exh = 0.18;
        v.push_back(b);
    }

    // 5. Volvo Amazon 123GT — Classic B18/B20 Pushrod Twin-SU I4
    {
        BankAcousticProfile b;
        b.bank_rel = "gt3-bank/new-beetle-20";
        b.slug = "gt3-bank__new-beetle-20";
        b.label = "Volvo Amazon 123GT (I4 Classic Twin-SU)";
        b.firing_order = 2.0;
        b.hpf_hz = 40.0;
        b.mud_cut_hz = 195.0; b.mud_cut_db_eng = -3.0; b.mud_cut_db_exh = -2.2;
        b.body_hz = 95.0; b.body_db_eng = 1.8; b.body_db_exh = 2.4;
        b.mid_fill_hz = 500.0; b.mid_fill_db = 0.8;
        b.presence_hz_lo = 1250.0; b.presence_hz_hi = 1800.0;
        b.presence_db_eng = 4.6; b.presence_db_exh = 4.0;
        b.air_shelf_hz = 3000.0; b.air_shelf_db = 2.4;
        b.lpf_hz_eng = 7500.0; b.lpf_hz_exh = 6800.0;
        b.additive_mix_eng = 0.17; b.additive_mix_exh = 0.18;
        b.mech_air_mix = 0.030; b.mech_air_hz = 2800.0;
        b.eng_partials = {{0.5,0.20},{1.0,0.52},{2.0,0.56},{3.0,0.46},{4.0,0.36},{6.0,0.26},{8.0,0.18}};
        b.exh_partials = {{0.5,0.28},{1.0,0.64},{1.5,0.26},{2.0,0.58},{3.0,0.44},{4.0,0.32},{6.0,0.22}};
        b.pulse_expand = 0.22;
        b.sat_low_drive = 1.22; b.sat_mid_drive = 1.68; b.sat_hi_drive = 2.10; b.sat_mix = 0.22;
        b.exciter_mix_eng = 0.24; b.exciter_mix_exh = 0.22;
        v.push_back(b);
    }

    // 6. Saab 96 V4 — Ford Taunus 1.5/1.7L V4 Rally
    {
        BankAcousticProfile b;
        b.bank_rel = "gt3-bank/peugeot-206-s16";
        b.slug = "gt3-bank__peugeot-206-s16";
        b.label = "Saab 96 V4 (V4 Classic Rally)";
        b.firing_order = 2.0;
        b.hpf_hz = 42.0;
        b.mud_cut_hz = 200.0; b.mud_cut_db_eng = -4.2; b.mud_cut_db_exh = -3.0;
        b.body_hz = 95.0; b.body_db_eng = 1.5; b.body_db_exh = 2.2;
        b.mid_fill_hz = 520.0; b.mid_fill_db = 1.6;
        b.presence_hz_lo = 1250.0; b.presence_hz_hi = 1850.0;
        b.presence_db_eng = 4.8; b.presence_db_exh = 4.4;
        b.air_shelf_hz = 3000.0; b.air_shelf_db = 2.4;
        b.lpf_hz_eng = 7600.0; b.lpf_hz_exh = 7000.0;
        b.additive_mix_eng = 0.19; b.additive_mix_exh = 0.21;
        b.mech_air_mix = 0.032; b.mech_air_hz = 2900.0;
        b.eng_partials = {{0.5,0.28},{1.0,0.52},{1.5,0.38},{2.0,0.54},{3.0,0.44},{4.0,0.34},{6.0,0.24},{8.0,0.16}};
        b.exh_partials = {{0.5,0.38},{1.0,0.64},{1.5,0.44},{2.0,0.54},{3.0,0.42},{4.0,0.30},{6.0,0.20}};
        b.pulse_expand = 0.26; // recover dynamics from 6.3 dB crest
        b.sat_low_drive = 1.22; b.sat_mid_drive = 1.72; b.sat_hi_drive = 2.20; b.sat_mix = 0.24;
        b.exciter_mix_eng = 0.25; b.exciter_mix_exh = 0.24;
        v.push_back(b);
    }

    // 7. Ford Mustang 1967 289 — Classic Small-Block V8 Cross-Plane
    {
        BankAcousticProfile b;
        b.bank_rel = "gt3-bank/v8-1967";
        b.slug = "gt3-bank__v8-1967";
        b.label = "Ford Mustang 1967 289 (V8 Cross-Plane Classic)";
        b.firing_order = 4.0;
        b.hpf_hz = 34.0;
        b.mud_cut_hz = 210.0; b.mud_cut_db_eng = -3.4; b.mud_cut_db_exh = -2.4;
        b.body_hz = 82.0; b.body_db_eng = 2.2; b.body_db_exh = 3.2;
        b.mid_fill_hz = 460.0; b.mid_fill_db = 2.0;
        b.presence_hz_lo = 1100.0; b.presence_hz_hi = 1750.0;
        b.presence_db_eng = 4.2; b.presence_db_exh = 4.4;
        b.air_shelf_hz = 2800.0; b.air_shelf_db = 2.0;
        b.lpf_hz_eng = 7400.0; b.lpf_hz_exh = 6800.0;
        b.additive_mix_eng = 0.19; b.additive_mix_exh = 0.22;
        b.mech_air_mix = 0.025; b.mech_air_hz = 2600.0;
        // Cross-plane V8 signature: 0.5x (ord 2), 0.75x (ord 3), 1.0x (ord 4), 1.25x (ord 5), 1.5x (ord 6), 2.0x (ord 8)
        b.eng_partials = {{0.5,0.40},{0.75,0.34},{1.0,0.65},{1.25,0.32},{1.5,0.46},{2.0,0.44},{3.0,0.28},{4.0,0.18}};
        b.exh_partials = {{0.5,0.52},{0.75,0.42},{1.0,0.72},{1.25,0.36},{1.5,0.48},{2.0,0.42},{3.0,0.26},{4.0,0.16}};
        b.pulse_expand = 0.16; // already has 9.8 dB crest, keep natural V8 lope
        b.sat_low_drive = 1.28; b.sat_mid_drive = 1.72; b.sat_hi_drive = 2.15; b.sat_mix = 0.24;
        b.exciter_mix_eng = 0.22; b.exciter_mix_exh = 0.22;
        v.push_back(b);
    }

    // 8. Ford F-250 / F-100 1970 351W — Heavy Classic V8 Truck Block
    {
        BankAcousticProfile b;
        b.bank_rel = "gt3-bank/v8-f100-1970";
        b.slug = "gt3-bank__v8-f100-1970";
        b.label = "Ford F-250 1970 351W (V8 Heavy Truck Classic)";
        b.firing_order = 4.0;
        b.hpf_hz = 32.0;
        b.mud_cut_hz = 200.0; b.mud_cut_db_eng = -3.2; b.mud_cut_db_exh = -2.2;
        b.body_hz = 74.0; b.body_db_eng = 2.8; b.body_db_exh = 3.8; // deeper chest than Mustang
        b.mid_fill_hz = 420.0; b.mid_fill_db = 2.0;
        b.presence_hz_lo = 980.0; b.presence_hz_hi = 1550.0;
        b.presence_db_eng = 3.8; b.presence_db_exh = 4.0;
        b.air_shelf_hz = 2500.0; b.air_shelf_db = 1.5;
        b.lpf_hz_eng = 6600.0; b.lpf_hz_exh = 6000.0; // darker, heavier classic truck voice
        b.additive_mix_eng = 0.20; b.additive_mix_exh = 0.24;
        b.mech_air_mix = 0.022; b.mech_air_hz = 2300.0;
        b.eng_partials = {{0.5,0.48},{0.75,0.38},{1.0,0.68},{1.25,0.34},{1.5,0.46},{2.0,0.40},{3.0,0.24}};
        b.exh_partials = {{0.5,0.60},{0.75,0.46},{1.0,0.75},{1.25,0.38},{1.5,0.46},{2.0,0.38},{3.0,0.22}};
        b.pulse_expand = 0.18;
        b.sat_low_drive = 1.32; b.sat_mid_drive = 1.75; b.sat_hi_drive = 2.10; b.sat_mix = 0.25;
        b.exciter_mix_eng = 0.22; b.exciter_mix_exh = 0.22;
        v.push_back(b);
    }

    // 9. Ford Escort RS1800 — Classic BDA 16V Twin-Carb I4 Rally
    {
        BankAcousticProfile b;
        b.bank_rel = "gt3-bank/mx-5";
        b.slug = "gt3-bank__mx-5";
        b.label = "Ford Escort RS1800 (I4 BDA Classic Rally)";
        b.firing_order = 2.0;
        b.hpf_hz = 44.0;
        b.mud_cut_hz = 205.0; b.mud_cut_db_eng = -4.2; b.mud_cut_db_exh = -3.0;
        b.body_hz = 100.0; b.body_db_eng = 1.4; b.body_db_exh = 2.2;
        b.mid_fill_hz = 560.0; b.mid_fill_db = 2.0;
        b.presence_hz_lo = 1350.0; b.presence_hz_hi = 2100.0;
        b.presence_db_eng = 5.4; b.presence_db_exh = 4.8;
        b.air_shelf_hz = 3200.0; b.air_shelf_db = 3.0;
        b.lpf_hz_eng = 8400.0; b.lpf_hz_exh = 7600.0;
        b.additive_mix_eng = 0.19; b.additive_mix_exh = 0.20;
        b.mech_air_mix = 0.038; b.mech_air_hz = 3200.0;
        b.eng_partials = {{1.0,0.46},{2.0,0.58},{3.0,0.52},{4.0,0.44},{5.0,0.32},{6.0,0.30},{8.0,0.22},{10.0,0.16}};
        b.exh_partials = {{0.5,0.24},{1.0,0.62},{1.5,0.28},{2.0,0.60},{3.0,0.48},{4.0,0.38},{6.0,0.26},{8.0,0.18}};
        b.pulse_expand = 0.25; // recover from 6.7 dB crest
        b.sat_low_drive = 1.20; b.sat_mid_drive = 1.75; b.sat_hi_drive = 2.30; b.sat_mix = 0.24;
        b.exciter_mix_eng = 0.28; b.exciter_mix_exh = 0.26;
        v.push_back(b);
    }

    // 10. Alpine Renault A110 1600 — Classic Gordini Twin-Weber I4 (hollow 250-1k Hz in original)
    {
        BankAcousticProfile b;
        b.bank_rel = "gt3-bank/vitz-rs";
        b.slug = "gt3-bank__vitz-rs";
        b.label = "Alpine Renault A110 1600 (I4 Gordini Classic)";
        b.firing_order = 2.0;
        b.hpf_hz = 46.0;
        b.mud_cut_hz = 190.0; b.mud_cut_db_eng = -5.2; b.mud_cut_db_exh = -3.8;
        b.body_hz = 98.0; b.body_db_eng = 1.2; b.body_db_exh = 2.0;
        b.mid_fill_hz = 540.0; b.mid_fill_db = 3.4; // fill the 12.3% midrange hollow!
        b.presence_hz_lo = 1350.0; b.presence_hz_hi = 2050.0;
        b.presence_db_eng = 4.6; b.presence_db_exh = 4.2;
        b.air_shelf_hz = 3200.0; b.air_shelf_db = 2.4;
        b.lpf_hz_eng = 8200.0; b.lpf_hz_exh = 7400.0;
        b.additive_mix_eng = 0.19; b.additive_mix_exh = 0.20;
        b.mech_air_mix = 0.036; b.mech_air_hz = 3300.0;
        b.eng_partials = {{1.0,0.44},{2.0,0.56},{3.0,0.52},{4.0,0.44},{5.0,0.34},{6.0,0.30},{8.0,0.22},{10.0,0.16}};
        b.exh_partials = {{0.5,0.26},{1.0,0.60},{1.5,0.30},{2.0,0.58},{3.0,0.48},{4.0,0.38},{6.0,0.26},{8.0,0.18}};
        b.pulse_expand = 0.23;
        b.sat_low_drive = 1.18; b.sat_mid_drive = 1.72; b.sat_hi_drive = 2.25; b.sat_mix = 0.23;
        b.exciter_mix_eng = 0.25; b.exciter_mix_exh = 0.23;
        v.push_back(b);
    }

    // 11. Lancia Stratos HF — Ferrari Dino 2.4L V6 (Classic Singing Italian V6!)
    {
        BankAcousticProfile b;
        b.bank_rel = "gt3-bank/stratos-rally-car";
        b.slug = "gt3-bank__stratos-rally-car";
        b.label = "Lancia Stratos HF (V6 Dino 2.4L Classic)";
        b.firing_order = 3.0;
        b.hpf_hz = 42.0;
        b.mud_cut_hz = 210.0; b.mud_cut_db_eng = -3.4; b.mud_cut_db_exh = -2.4;
        b.body_hz = 105.0; b.body_db_eng = 1.4; b.body_db_exh = 2.2;
        b.mid_fill_hz = 600.0; b.mid_fill_db = 1.4;
        b.presence_hz_lo = 1450.0; b.presence_hz_hi = 2350.0;
        b.presence_db_eng = 5.6; b.presence_db_exh = 5.2;
        b.air_shelf_hz = 3500.0; b.air_shelf_db = 3.4;
        b.lpf_hz_eng = 9000.0; b.lpf_hz_exh = 8400.0;
        b.additive_mix_eng = 0.21; b.additive_mix_exh = 0.22;
        b.mech_air_mix = 0.042; b.mech_air_hz = 3800.0;
        // Dino V6 signature: strong 1.0x (ord 3), 1.5x (ord 4.5), 2.0x (ord 6), 3.0x (ord 9), 4.0x (ord 12)
        b.eng_partials = {{0.5,0.22},{1.0,0.56},{1.5,0.38},{2.0,0.64},{3.0,0.54},{4.0,0.42},{5.0,0.26},{6.0,0.20}};
        b.exh_partials = {{0.5,0.28},{1.0,0.66},{1.5,0.42},{2.0,0.64},{3.0,0.52},{4.0,0.38},{5.0,0.24},{6.0,0.18}};
        b.pulse_expand = 0.21;
        b.sat_low_drive = 1.18; b.sat_mid_drive = 1.75; b.sat_hi_drive = 2.35; b.sat_mix = 0.24;
        b.exciter_mix_eng = 0.29; b.exciter_mix_exh = 0.27;
        b.exciter_hpf_hz = 950.0; b.exciter_lpf_hz = 4800.0;
        v.push_back(b);
    }

    return v;
}

inline std::vector<CarSweepDef> build_cdi_cars() {
    return {
        {"fulvia",                  "Lancia Fulvia HF",          "V4", "gt3-bank/trueno-gt-apex",        900.0,  7500.0},
        {"gaz24",                   "GAZ-24 Volga ZMZ-402",      "I4", "gt3-bank/zmz-402",               800.0,  5800.0},
        {"rt-volvo-amazon",         "Volvo Amazon 123GT",        "I4", "gt3-bank/new-beetle-20",         800.0,  6500.0},
        {"rt-porsche-356b-2000gs",  "Porsche 356 A/B GS",        "F4", "engine/rt-porsche-356b-2000gs",  900.0,  6800.0},
        {"rt-saab-96-v4",           "Saab 96 V4",                "V4", "gt3-bank/peugeot-206-s16",      1000.0,  6400.0},
        {"mustang67",               "Ford Mustang 1967 289",     "V8", "gt3-bank/v8-1967",               850.0,  6000.0},
        {"f10070",                  "Ford F-250 1970 351W",      "V8", "gt3-bank/v8-f100-1970",          750.0,  5800.0},
        {"escort",                  "Ford Escort RS1800",        "I4", "gt3-bank/mx-5",                  900.0,  7300.0},
        {"porsche911",              "Porsche 911 2.4 S (Flat-6)","F6", "gt3-bank/porsche-911-24s",       900.0,  7200.0},
        {"rt-alpine-a110",          "Alpine Renault A110 1600",  "I4", "gt3-bank/vitz-rs",              1000.0,  7200.0},
        {"rt-lancia-stratos",       "Lancia Stratos HF",         "V6", "gt3-bank/stratos-rally-car",    1000.0,  8500.0},
        {"vodka-v4",                "Vodka V4",                  "V4", "gt3-bank/trueno-gt-apex",        900.0,  7500.0},
    };
}
