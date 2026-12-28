#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <stdexcept>
#include <string>
#include <vector>

struct WavData {
    int sample_rate = 44100;
    int channels = 1;
    std::vector<double> samples; // mono normalized [-1.0, 1.0]
};

inline uint16_t read_u16_le(const uint8_t* p) {
    return static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8);
}

inline uint32_t read_u32_le(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

inline void write_u16_le(std::ostream& os, uint16_t v) {
    uint8_t b[2] = {
        static_cast<uint8_t>(v & 0xFF),
        static_cast<uint8_t>((v >> 8) & 0xFF)
    };
    os.write(reinterpret_cast<const char*>(b), 2);
}

inline void write_u32_le(std::ostream& os, uint32_t v) {
    uint8_t b[4] = {
        static_cast<uint8_t>(v & 0xFF),
        static_cast<uint8_t>((v >> 8) & 0xFF),
        static_cast<uint8_t>((v >> 16) & 0xFF),
        static_cast<uint8_t>((v >> 24) & 0xFF)
    };
    os.write(reinterpret_cast<const char*>(b), 4);
}

inline WavData read_wav_mono(const std::string& path) {
    std::ifstream ifs(path, std::ios::binary);
    if (!ifs) {
        throw std::runtime_error("Cannot open WAV file: " + path);
    }
    std::vector<uint8_t> bytes((std::istreambuf_iterator<char>(ifs)), std::istreambuf_iterator<char>());
    if (bytes.size() < 44 || std::memcmp(bytes.data(), "RIFF", 4) != 0 || std::memcmp(bytes.data() + 8, "WAVE", 4) != 0) {
        throw std::runtime_error("Invalid RIFF/WAVE header: " + path);
    }

    uint16_t audio_fmt = 0;
    uint16_t num_channels = 0;
    uint32_t sample_rate = 0;
    uint16_t bits_per_sample = 0;
    const uint8_t* data_ptr = nullptr;
    uint32_t data_size = 0;

    size_t pos = 12;
    while (pos + 8 <= bytes.size()) {
        const char* id = reinterpret_cast<const char*>(bytes.data() + pos);
        uint32_t chunk_size = read_u32_le(bytes.data() + pos + 4);
        pos += 8;
        if (pos + chunk_size > bytes.size()) {
            chunk_size = static_cast<uint32_t>(bytes.size() - pos);
        }
        if (std::memcmp(id, "fmt ", 4) == 0 && chunk_size >= 16) {
            audio_fmt = read_u16_le(bytes.data() + pos + 0);
            num_channels = read_u16_le(bytes.data() + pos + 2);
            sample_rate = read_u32_le(bytes.data() + pos + 4);
            bits_per_sample = read_u16_le(bytes.data() + pos + 14);
        } else if (std::memcmp(id, "data", 4) == 0) {
            data_ptr = bytes.data() + pos;
            data_size = chunk_size;
        }
        pos += chunk_size + (chunk_size & 1u);
    }

    if (!data_ptr || audio_fmt != 1 || (bits_per_sample != 16 && bits_per_sample != 8) || num_channels == 0) {
        throw std::runtime_error("Unsupported WAV format (expected PCM 8/16-bit): " + path);
    }

    WavData out;
    out.sample_rate = static_cast<int>(sample_rate);
    out.channels = 1;
    const size_t bytes_per_sample = bits_per_sample / 8;
    const size_t frame_bytes = bytes_per_sample * num_channels;
    const size_t num_frames = data_size / frame_bytes;
    out.samples.resize(num_frames, 0.0);

    for (size_t i = 0; i < num_frames; ++i) {
        double sum = 0.0;
        for (uint16_t c = 0; c < num_channels; ++c) {
            const uint8_t* sp = data_ptr + i * frame_bytes + c * bytes_per_sample;
            if (bits_per_sample == 16) {
                int16_t s = static_cast<int16_t>(read_u16_le(sp));
                sum += static_cast<double>(s) / 32768.0;
            } else {
                sum += (static_cast<double>(sp[0]) - 128.0) / 128.0;
            }
        }
        out.samples[i] = sum / static_cast<double>(num_channels);
    }
    return out;
}

inline void write_wav_mono16(const std::string& path, const std::vector<double>& samples, int sample_rate) {
    std::ofstream ofs(path, std::ios::binary);
    if (!ofs) {
        throw std::runtime_error("Cannot write WAV file: " + path);
    }
    const uint32_t num_frames = static_cast<uint32_t>(samples.size());
    const uint32_t data_bytes = num_frames * 2;
    const uint32_t riff_size = 36 + data_bytes;

    ofs.write("RIFF", 4);
    write_u32_le(ofs, riff_size);
    ofs.write("WAVE", 4);
    ofs.write("fmt ", 4);
    write_u32_le(ofs, 16);
    write_u16_le(ofs, 1); // PCM
    write_u16_le(ofs, 1); // Mono
    write_u32_le(ofs, static_cast<uint32_t>(sample_rate));
    write_u32_le(ofs, static_cast<uint32_t>(sample_rate * 2));
    write_u16_le(ofs, 2);
    write_u16_le(ofs, 16);
    ofs.write("data", 4);
    write_u32_le(ofs, data_bytes);

    // TPDF dither for clean 16-bit quantization
    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    auto next_rand = [&]() -> double {
        rng ^= rng >> 12;
        rng ^= rng << 25;
        rng ^= rng >> 27;
        return static_cast<double>((rng * 0x2545F4914F6CDD1DULL) >> 11) * (1.0 / 9007199254740992.0);
    };

    std::vector<int16_t> pcm(num_frames);
    for (uint32_t i = 0; i < num_frames; ++i) {
        double v = std::clamp(samples[i], -1.0, 1.0);
        double dither = (next_rand() - next_rand()) * (1.0 / 32768.0);
        double scaled = std::clamp(v + dither, -1.0, 0.999969482421875) * 32767.0;
        pcm[i] = static_cast<int16_t>(std::llround(scaled));
    }
    ofs.write(reinterpret_cast<const char*>(pcm.data()), static_cast<std::streamsize>(data_bytes));
}
