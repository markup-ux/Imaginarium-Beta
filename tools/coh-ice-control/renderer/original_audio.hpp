#pragma once

#include <cstdint>
#include <filesystem>
#include <memory>

namespace cohfx {
inline constexpr std::size_t import_first = 128;
inline constexpr std::size_t import_end = 192;

inline bool imported(std::size_t id) { return id >= import_first && id < import_end; }

class Audio {
public:
    Audio();
    ~Audio();
    static bool valid_id(std::size_t id);
    void begin_frame();
    void play(const std::filesystem::path& root, std::size_t id, uint32_t key, float gain, bool loop);
    void end_frame();
    void reset();

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};
}
