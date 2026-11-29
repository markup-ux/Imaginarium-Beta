#pragma once

#include <cstdint>
#include <filesystem>
#include <memory>

namespace cohfx {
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
