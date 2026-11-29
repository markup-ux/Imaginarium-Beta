#include "original_audio.hpp"

#include <xaudio2.h>
#include <wrl/client.h>
#include <array>
#include <cstring>
#include <fstream>
#include <iomanip>
#include <sstream>
#include <stdexcept>
#include <unordered_map>
#include <vector>

namespace cohfx {
namespace {
constexpr std::array names{L"ice7", L"ice1_loop", L"chillingtouch3", L"coldblast2", L"cold_loop", L"frost", L"chillhands", L"blizzard", L"ice9", L"freezeray2", L"ice8", L"bittericethrow3"};

struct Clip {
    WAVEFORMATEX format{};
    std::vector<BYTE> data;
};

void check(HRESULT result) {
    if (FAILED(result)) {
        std::ostringstream message;
        message << "Homecoming audio: XAudio2 error 0x" << std::hex << static_cast<uint32_t>(result);
        throw std::runtime_error(message.str());
    }
}

Clip load_clip(const std::filesystem::path& path) {
    std::ifstream file(path, std::ios::binary | std::ios::ate);
    const auto length = file.tellg();
    if (!file || length < 44 || length > 12 * 1024 * 1024)
        throw std::runtime_error("Invalid Homecoming audio cache length");
    std::vector<BYTE> bytes(static_cast<size_t>(length));
    file.seekg(0);
    if (!file.read(reinterpret_cast<char*>(bytes.data()), length) ||
        std::memcmp(bytes.data(), "RIFF", 4) || std::memcmp(bytes.data() + 8, "WAVE", 4))
        throw std::runtime_error("Invalid Homecoming audio cache header");

    Clip clip;
    for (size_t at = 12; at + 8 <= bytes.size();) {
        const auto* header = bytes.data() + at;
        uint32_t size{};
        std::memcpy(&size, header + 4, sizeof(size));
        at += 8;
        if (size > bytes.size() - at) throw std::runtime_error("Truncated Homecoming audio cache");
        if (!std::memcmp(header, "fmt ", 4) && size >= 16)
            std::memcpy(&clip.format, bytes.data() + at, 16);
        if (!std::memcmp(header, "data", 4))
            clip.data.assign(bytes.begin() + at, bytes.begin() + at + size);
        at += static_cast<size_t>(size) + (size & 1);
    }
    const auto& fmt = clip.format;
    if (fmt.wFormatTag != WAVE_FORMAT_PCM || fmt.wBitsPerSample != 16 ||
        (fmt.nChannels != 1 && fmt.nChannels != 2) || fmt.nBlockAlign != fmt.nChannels * 2 ||
        fmt.nSamplesPerSec < 8000 || fmt.nSamplesPerSec > 96000 ||
        clip.data.empty() || clip.data.size() % fmt.nBlockAlign)
        throw std::runtime_error("Unexpected Homecoming audio cache format");
    return clip;
}
}

bool Audio::valid_id(std::size_t id) { return id < names.size() || imported(id); }

struct Audio::Impl {
    struct Voice {
        IXAudio2SourceVoice* source{};
        bool loop{};
        uint64_t last_frame{};
        ~Voice() { if (source) source->DestroyVoice(); }
    };

    Microsoft::WRL::ComPtr<IXAudio2> engine;
    IXAudio2MasteringVoice* output{};
    std::unordered_map<std::size_t, Clip> clips;
    std::unordered_map<uint32_t, Voice> voices;
    uint64_t frame{};

    ~Impl() {
        voices.clear();
        if (output) output->DestroyVoice();
    }
};

Audio::Audio() = default;
Audio::~Audio() = default;

void Audio::begin_frame() {
    if (impl_) ++impl_->frame;
}

void Audio::play(const std::filesystem::path& root, std::size_t id, uint32_t key, float gain, bool loop) {
    if (!valid_id(id)) return;
    if (!impl_) {
        struct Apartment {
            HRESULT result{CoInitializeEx(nullptr, COINIT_MULTITHREADED)};
            ~Apartment() { if (SUCCEEDED(result)) CoUninitialize(); }
        } apartment;
        if (apartment.result != RPC_E_CHANGED_MODE) check(apartment.result);
        auto state = std::make_unique<Impl>();
        check(XAudio2Create(state->engine.GetAddressOf(), 0));
        check(state->engine->CreateMasteringVoice(&state->output));
        impl_ = std::move(state);
    }
    auto& state = *impl_;
    auto found = state.voices.find(key);
    if (found != state.voices.end()) {
        found->second.last_frame = state.frame;
        check(found->second.source->SetVolume(gain));
        return;
    }
    if (state.voices.size() >= 32) return;
    auto& clip = state.clips[id];
    if (clip.data.empty()) {
        const auto path = imported(id) ? root / L"imports" / (std::to_wstring(id) + L".wav")
                                       : root / L"audio" / (std::wstring(names[id]) + L".wav");
        clip = load_clip(path);
    }
    auto& voice = state.voices.try_emplace(key).first->second;
    voice.last_frame = state.frame;
    voice.loop = loop;
    try {
        check(state.engine->CreateSourceVoice(&voice.source, &clip.format));
        check(voice.source->SetVolume(gain));
        XAUDIO2_BUFFER buffer{};
        buffer.Flags = XAUDIO2_END_OF_STREAM;
        buffer.AudioBytes = static_cast<UINT32>(clip.data.size());
        buffer.pAudioData = clip.data.data();
        buffer.LoopCount = loop ? XAUDIO2_LOOP_INFINITE : 0;
        check(voice.source->SubmitSourceBuffer(&buffer));
        check(voice.source->Start());
    } catch (...) {
        state.voices.erase(key);
        throw;
    }
}

void Audio::end_frame() {
    if (!impl_) return;
    auto& state = *impl_;
    std::erase_if(state.voices, [&](const auto& pair) {
        const auto& voice = pair.second;
        if (state.frame <= voice.last_frame + 2) return false;
        if (voice.loop) return true;
        XAUDIO2_VOICE_STATE progress{};
        voice.source->GetState(&progress, XAUDIO2_VOICE_NOSAMPLESPLAYED);
        return progress.BuffersQueued == 0;
    });
}

void Audio::reset() { impl_.reset(); }

}
