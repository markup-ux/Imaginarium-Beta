#include "renderer.hpp"
#include "original_audio.hpp"

#include <reshade.hpp>
#include <filesystem>
#include <fstream>
#include <vector>
#include <chrono>
#include <cmath>
#include <cstring>
#include <memory>
#include <cstdio>

namespace {
namespace api = reshade::api;
namespace fs = std::filesystem;

struct Packet {
    std::uint32_t protocol;
    std::uint32_t reversed;
    std::array<float, 16> transform;
    std::array<float, 4> tint;
};
static_assert(sizeof(Packet) == 88);
constexpr std::uint32_t packet_signature = 0x00465843;
constexpr std::size_t max_draws = 256;
constexpr struct AssetNames {
    const wchar_t* mesh;
    const wchar_t* texture;
    const char* label;
    cohfx::Blend blend;
} models[]{
    {L"IceRoot.vertices", L"icearmor.texture", "IceRoot", cohfx::Blend::alpha},
    {L"IceRootFlashFreeze.vertices", L"icearmor.texture", "IceRootFlashFreeze", cohfx::Blend::additive},
    {L"Fx_Glacier.vertices", L"Glacier.texture", "Fx_Glacier", cohfx::Blend::additive},
    {nullptr, L"snow_flake.texture", "snow_flake particle", cohfx::Blend::alpha},
    {nullptr, L"smoke.texture", "smoke particle", cohfx::Blend::alpha},
    {nullptr, L"FrostHead.texture", "FrostHead particle", cohfx::Blend::additive},
    {nullptr, L"electricring1copy.texture", "electricring1copy particle", cohfx::Blend::additive},
    {nullptr, L"snow_flake.texture", "snow_flake additive particle", cohfx::Blend::additive},
    {nullptr, L"smoke.texture", "smoke additive particle", cohfx::Blend::additive},
    {nullptr, L"Glow_03_funkycloud.texture", "Glow_03_funkycloud alpha particle", cohfx::Blend::alpha},
    {nullptr, L"Glow_03_funkycloud.texture", "Glow_03_funkycloud additive particle", cohfx::Blend::additive},
    {nullptr, L"IceCrystal03.texture", "IceCrystal03 additive particle", cohfx::Blend::additive},
    {nullptr, L"glow.texture", "glow additive particle", cohfx::Blend::additive},
    {nullptr, L"Generic_glow1.texture", "Generic_glow1 additive particle", cohfx::Blend::additive},
    {nullptr, L"mist2.texture", "mist2 additive particle", cohfx::Blend::additive},
    {nullptr, L"IceCrystal02.texture", "IceCrystal02 alpha particle", cohfx::Blend::alpha},
    {nullptr, L"IceSlick.texture", "Ice Slick original decal", cohfx::Blend::alpha},
    {nullptr, L"Splat_ElectricRing.texture", "Ice Slick original ring decal", cohfx::Blend::additive},
    {L"FX_IceWall_01.vertices", L"icearmor.texture", "FX_IceWall_01", cohfx::Blend::additive},
    {L"FX_IceWall_02.vertices", L"icearmor.texture", "FX_IceWall_02", cohfx::Blend::additive},
    {L"FX_IceWall_03.vertices", L"icearmor.texture", "FX_IceWall_03", cohfx::Blend::additive},
    {L"FX_IceWall_04.vertices", L"icearmor.texture", "FX_IceWall_04", cohfx::Blend::additive},
    {L"FX_IceWall_05.vertices", L"icearmor.texture", "FX_IceWall_05", cohfx::Blend::additive},
    {L"FX_IceWall_06.vertices", L"icearmor.texture", "FX_IceWall_06", cohfx::Blend::additive},
    {L"FX_IceWall_07.vertices", L"icearmor.texture", "FX_IceWall_07", cohfx::Blend::additive},
    {L"FX_IceWall_08.vertices", L"icearmor.texture", "FX_IceWall_08", cohfx::Blend::additive},
    {L"FX_IceWall_09.vertices", L"icearmor.texture", "FX_IceWall_09", cohfx::Blend::additive},
    {L"FX_IceWall_10.vertices", L"icearmor.texture", "FX_IceWall_10", cohfx::Blend::additive},
    {L"FX_IceWall_11.vertices", L"icearmor.texture", "FX_IceWall_11", cohfx::Blend::additive},
    {L"FX_IceWall_12.vertices", L"icearmor.texture", "FX_IceWall_12", cohfx::Blend::additive},
    {L"IceChunk_01.vertices", L"icearmor.texture", "IceChunk_01", cohfx::Blend::additive},
    {L"IceChunk_02.vertices", L"icearmor.texture", "IceChunk_02", cohfx::Blend::additive},
    {L"IceChunk_03.vertices", L"icearmor.texture", "IceChunk_03", cohfx::Blend::additive},
    {L"IceChunk_04.vertices", L"icearmor.texture", "IceChunk_04", cohfx::Blend::additive},
    {L"IceChunk_05.vertices", L"icearmor.texture", "IceChunk_05", cohfx::Blend::additive},
    {L"IceChunk_06.vertices", L"icearmor.texture", "IceChunk_06", cohfx::Blend::additive},
    {L"IceChunk_07.vertices", L"icearmor.texture", "IceChunk_07", cohfx::Blend::additive},
    {L"IceChunk_08.vertices", L"icearmor.texture", "IceChunk_08", cohfx::Blend::additive},
    {L"IceChunk_09.vertices", L"icearmor.texture", "IceChunk_09", cohfx::Blend::additive},
    {L"IceChunk_10.vertices", L"icearmor.texture", "IceChunk_10", cohfx::Blend::additive},
    {L"IceChunk_11.vertices", L"icearmor.texture", "IceChunk_11", cohfx::Blend::additive},
    {L"IceChunk_12.vertices", L"icearmor.texture", "IceChunk_12", cohfx::Blend::additive},
    {L"IceChunk_13.vertices", L"icearmor.texture", "IceChunk_13", cohfx::Blend::additive},
    {L"FX_IceArmor_HIPS.vertices", L"icearmor.texture", "Jack Frost HIPS armor", cohfx::Blend::additive},
    {L"FX_IceArmor_ULEGR.vertices", L"icearmor.texture", "Jack Frost ULEGR armor", cohfx::Blend::additive},
    {L"FX_IceArmor_ULEGL.vertices", L"icearmor.texture", "Jack Frost ULEGL armor", cohfx::Blend::additive},
    {L"FX_IceArmor_LLEGL.vertices", L"icearmor.texture", "Jack Frost LLEGL armor", cohfx::Blend::additive},
    {L"FX_IceArmor_LLEGR.vertices", L"icearmor.texture", "Jack Frost LLEGR armor", cohfx::Blend::additive},
    {L"FX_IceArmor_CHEST.vertices", L"icearmor.texture", "Jack Frost CHEST armor", cohfx::Blend::additive},
    {L"FX_IceArmor_UARML.vertices", L"icearmor.texture", "Jack Frost UARML armor", cohfx::Blend::additive},
    {L"FX_IceArmor_UARMR.vertices", L"icearmor.texture", "Jack Frost UARMR armor", cohfx::Blend::additive},
    {L"FX_IceArmor_HEAD.vertices", L"icearmor.texture", "Jack Frost HEAD armor", cohfx::Blend::additive},
    {L"FX_IceArmor_LARMR.vertices", L"icearmor.texture", "Jack Frost LARMR armor", cohfx::Blend::additive},
    {L"FX_IceArmor_LARML.vertices", L"icearmor.texture", "Jack Frost LARML armor", cohfx::Blend::additive},
    {L"FX_TmpCtrlWisp01.vertices", L"IceArmorWind1.texture", "Jack Frost armor wind", cohfx::Blend::additive},
    {nullptr, L"IceCrystal02.texture", "IceCrystal02 additive particle", cohfx::Blend::additive},
    {L"FX_IceBlast.vertices", L"icearmor.texture", "Homecoming Ice Blast projectile", cohfx::Blend::additive},
    {L"FX_IceBolt.vertices", L"icearmor.texture", "Homecoming Ice Bolt projectile", cohfx::Blend::additive},
    {nullptr, L"Ember01.texture", "Ember01 additive particle", cohfx::Blend::additive},
    {nullptr, L"Ember02.texture", "Ember02 additive particle", cohfx::Blend::additive},
    {nullptr, L"Generic_HitFlash.texture", "Generic hit flash particle", cohfx::Blend::additive},
};
constexpr cohfx::Vertex billboard[]{
    {{-1, -1, 0}, {0, 1}}, {{-1, 1, 0}, {0, 0}}, {{1, -1, 0}, {1, 1}},
    {{1, -1, 0}, {1, 1}}, {{-1, 1, 0}, {0, 0}}, {{1, 1, 0}, {1, 0}},
};

std::size_t model_id(const Packet& draw) {
    return (draw.protocol >> 24) - 0x31u;
}

fs::path assets;
constexpr const char* depth_effect = "CoHDirectDepth.fx";

struct DepthDescriptors {
    api::resource_view view{};
    cohfx::ComPtr<ID3D12Resource> resource;
    cohfx::ComPtr<ID3D12DescriptorHeap> heap;
};
struct Model {
    cohfx::Texture texture;
    cohfx::Geometry mesh;
    std::vector<DepthDescriptors> depth_descriptors;
    cohfx::Blend blend = cohfx::Blend::alpha;
    bool logged = false;
};
struct Scene {
    DXGI_FORMAT format{};
    std::unique_ptr<cohfx::Renderer> renderer;
    std::array<std::unique_ptr<Model>, cohfx::import_end> loaded;
};
api::effect_runtime* active_runtime = nullptr;
std::vector<std::unique_ptr<Scene>> scenes;
bool logged_callback = false;
bool logged_depth = false;
bool logged_error = false;
bool logged_audio_error = false;
cohfx::Audio audio;

void log(reshade::log::level level, const char* message) {
    reshade::log::message(level, message);
}
std::vector<std::byte> read(const fs::path& path, std::streamsize limit) {
    std::ifstream file(path, std::ios::binary | std::ios::ate);
    const auto size = file.tellg();
    if (!file || size <= 0 || size > limit) {
        throw std::runtime_error("Invalid CoH renderer input: " + path.filename().string());
    }
    std::vector<std::byte> data(static_cast<std::size_t>(size));
    file.seekg(0);
    file.read(reinterpret_cast<char*>(data.data()), size);
    if (!file) throw std::runtime_error("CoH renderer input changed");
    return data;
}
void read_packets(std::vector<Packet>& packets, const std::array<const wchar_t*, 2>& slots, bool imports) {
    const auto now = fs::file_time_type::clock::now();
    auto newest = fs::file_time_type::min();
    std::vector<Packet> latest;
    for (const auto slot : slots) {
        const auto path = assets / slot;
        std::error_code error;
        const auto time = fs::last_write_time(path, error);
        if (error || time <= newest || now - time > std::chrono::milliseconds(220)) continue;
        std::ifstream file(path, std::ios::binary | std::ios::ate);
        const auto size = file.tellg();
        if (!file || size < 0 || (!imports && size == 0) ||
            size > static_cast<std::streamoff>(max_draws * sizeof(Packet))
            || size % sizeof(Packet)) continue;
        std::vector<Packet> candidate(static_cast<std::size_t>(size) / sizeof(Packet));
        file.seekg(0);
        if (!file.read(reinterpret_cast<char*>(candidate.data()), size) || file.peek() != EOF) continue;
        bool valid = true;
        for (const auto& draw : candidate) {
            const auto index = model_id(draw);
            const bool sound = draw.reversed == 3 && cohfx::Audio::valid_id(index);
            const bool geometry = draw.reversed <= 2 && (index < std::size(models) || cohfx::imported(index));
            valid &= (draw.protocol & 0x00FFFFFF) == packet_signature &&
                     imports == cohfx::imported(index) && (sound || geometry);
            if (sound) {
                const auto& t = draw.transform;
                valid &= t[0] >= 1 && t[0] <= 16000000 && t[1] >= 0 && t[1] <= 1 &&
                         (t[2] == 0 || t[2] == 1);
            }
            for (float value : draw.transform) valid &= std::isfinite(value);
            for (float value : draw.tint) valid &= std::isfinite(value) && value >= 0 && value <= 1;
        }
        if (!valid) continue;
        newest = time;
        latest = std::move(candidate);
    }
    packets.insert(packets.end(), latest.begin(), latest.end());
}

Scene& get_scene(DXGI_FORMAT format, ID3D12Device& device) {
    for (auto& scene : scenes) if (scene->format == format) return *scene;
    auto scene = std::make_unique<Scene>();
    scene->format = format;
    scene->renderer = std::make_unique<cohfx::Renderer>(device, format, DXGI_FORMAT_UNKNOWN, false);
    scenes.push_back(std::move(scene));
    return *scenes.back();
}

Model& get_model(Scene& scene, std::size_t index, ID3D12GraphicsCommandList& list) {
    auto& entry = scene.loaded[index];
    if (entry) return *entry;
    auto model = std::make_unique<Model>();
    fs::path mesh, texture;
    if (cohfx::imported(index)) {
        const auto stem = assets / L"imports" / std::to_wstring(index);
        const auto flags = std::to_integer<unsigned>(read(stem.wstring() + L".flags", 1).front());
        if (flags & 1) mesh = stem.wstring() + L".vertices";
        texture = stem.wstring() + L".texture";
        if (flags & 2) model->blend = cohfx::Blend::additive;
    } else {
        if (models[index].mesh) mesh = assets / models[index].mesh;
        texture = assets / models[index].texture;
        model->blend = models[index].blend;
    }
    if (!mesh.empty()) {
        const auto wire = read(mesh, 4 * 1024 * 1024);
        if (wire.size() % sizeof(cohfx::Vertex)) throw std::runtime_error("Invalid CoH mesh vertex stream");
        std::vector<cohfx::Vertex> vertices(wire.size() / sizeof(cohfx::Vertex));
        std::memcpy(vertices.data(), wire.data(), wire.size());
        model->mesh = scene.renderer->load_geometry(vertices);
    } else {
        model->mesh = scene.renderer->load_geometry(billboard);
    }
    model->texture = scene.renderer->load_texture(list, read(texture, 4 * 1024 * 1024));
    entry = std::move(model);
    return *entry;
}

void draw_frame(api::effect_runtime* runtime, api::command_list* cmd, api::resource_view color,
                api::resource_view) {
    try {
        auto* device = runtime->get_device();
        if (device->get_api() != api::device_api::d3d12 || color == 0 ||
            (active_runtime && runtime != active_runtime)) return;
        if (!logged_callback) {
            logged_callback = true;
            log(reshade::log::level::info, "CoH Direct FX is receiving D3D12 frame callbacks.");
        }
        std::vector<Packet> packets;
        read_packets(packets, {L"frame-a.bin", L"frame-b.bin"}, false);
        read_packets(packets, {L"import-a.bin", L"import-b.bin"}, true);
        audio.begin_frame();
        for (const auto& packet : packets) {
            if (packet.reversed != 3 || logged_audio_error) continue;
            const auto& t = packet.transform;
            try {
                const auto id = model_id(packet);
                const auto key = static_cast<uint32_t>(t[0]) | (cohfx::imported(id) ? 0x1000000u : 0u);
                audio.play(assets, id, key, t[1], t[2] == 1);
            } catch (const std::exception& exception) {
                logged_audio_error = true;
                log(reshade::log::level::error, exception.what());
            }
        }
        audio.end_frame();
        if (packets.empty()) return;
        const auto variable = runtime->find_texture_variable(depth_effect, "CoHSceneDepth");
        if (variable == 0) return;
        api::resource_view depth{};
        runtime->get_texture_binding(variable, &depth, nullptr);
        if (depth == 0) return;
        if (!logged_depth) {
            logged_depth = true;
            log(reshade::log::level::info, "CoH Direct FX found ReShade scene depth.");
        }
        const auto color_resource = device->get_resource_from_view(color);
        const auto color_desc = device->get_resource_desc(color_resource);
        if (color_desc.texture.samples != 1) return;
        const auto format = static_cast<DXGI_FORMAT>(device->get_resource_view_desc(color).format);
        if (format != DXGI_FORMAT_R8G8B8A8_UNORM && format != DXGI_FORMAT_R8G8B8A8_UNORM_SRGB &&
            format != DXGI_FORMAT_B8G8R8A8_UNORM && format != DXGI_FORMAT_B8G8R8A8_UNORM_SRGB &&
            format != DXGI_FORMAT_R10G10B10A2_UNORM && format != DXGI_FORMAT_R16G16B16A16_FLOAT) return;

        active_runtime = runtime;
        auto* native_device = reinterpret_cast<ID3D12Device*>(device->get_native());
        auto* list = reinterpret_cast<ID3D12GraphicsCommandList*>(cmd->get_native());
        if (!native_device || !list) return;
        auto& frame = get_scene(format, *native_device);
        const auto handle = device->get_resource_from_view(depth);
        auto* depth_resource = reinterpret_cast<ID3D12Resource*>(handle.handle);
        if (!depth_resource) return;

        const D3D12_VIEWPORT viewport{0, 0, static_cast<float>(color_desc.texture.width),
            static_cast<float>(color_desc.texture.height), 0, 1};
        const D3D12_RECT scissor{0, 0, static_cast<LONG>(color_desc.texture.width),
            static_cast<LONG>(color_desc.texture.height)};
        cmd->bind_render_targets_and_depth_stencil(1, &color);
        list->RSSetViewports(1, &viewport);
        list->RSSetScissorRects(1, &scissor);
        for (const auto& packet : packets) {
            if (packet.reversed == 3) continue;
            auto& model = get_model(frame, model_id(packet), *list);
            // The REFramework camera can report forward clip depth. DD2's
            // render depth supplied by Generic Depth is reverse-Z.
            const bool clip_reversed = packet.reversed == 1;
            const cohfx::SceneDepth source{{static_cast<SIZE_T>(depth.handle)},
                color_desc.texture.width, color_desc.texture.height, clip_reversed,
                packet.reversed != 2, !clip_reversed};
            // Copies of descriptors stay alive until the runtime resets.
            ID3D12DescriptorHeap* heap = nullptr;
            for (auto& entry : model.depth_descriptors) {
                if (entry.view == depth && entry.resource.Get() == depth_resource) heap = entry.heap.Get();
            }
            if (!heap) {
                if (model.depth_descriptors.size() >= 32) continue;
                model.depth_descriptors.push_back({depth, depth_resource,
                    frame.renderer->sample_depth(model.texture, source)});
                heap = model.depth_descriptors.back().heap.Get();
            }
            frame.renderer->draw(*list, model.mesh, model.texture, packet.transform, packet.tint,
                                 model.blend, heap, &source);
            if (!model.logged) {
                model.logged = true;
                char message[180]{};
                const auto desc = depth_resource->GetDesc();
                std::snprintf(message, sizeof(message), "%s submitted at %ux%u, depth %llux%u, mode %u (%zu draw requests).",
                    cohfx::imported(model_id(packet)) ? "Imported FX" : models[model_id(packet)].label,
                    source.width, source.height, static_cast<unsigned long long>(desc.Width),
                    desc.Height, packet.reversed, packets.size());
                log(reshade::log::level::info, message);
            }
        }
    } catch (const std::exception& exception) {
        if (!logged_error) {
            logged_error = true;
            log(reshade::log::level::error, exception.what());
        }
    }
}

void reset(api::effect_runtime* runtime) {
    if (runtime != active_runtime) return;
    runtime->get_command_queue()->wait_idle();
    scenes.clear();
    audio.reset();
    logged_audio_error = false;
    active_runtime = nullptr;
    logged_callback = logged_depth = logged_error = false;
}
}

extern "C" __declspec(dllexport) const char* NAME = "DDON Reborn CoH Direct FX";
extern "C" __declspec(dllexport) const char* DESCRIPTION =
    "Draws locally imported effect assets using DD2 scene depth.";

BOOL APIENTRY DllMain(HMODULE module, DWORD reason, LPVOID reserved) {
    if (reason == DLL_PROCESS_ATTACH) {
        if (!reshade::register_addon(module)) return FALSE;
        std::wstring path(32768, L'\0');
        const auto length = GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
        if (!length || length >= path.size()) {
            reshade::unregister_addon(module);
            return FALSE;
        }
        path.resize(length);
        assets = fs::path(path).parent_path() / L"reframework/data/coh-direct-fx";
        reshade::register_event<reshade::addon_event::reshade_begin_effects>(draw_frame);
        reshade::register_event<reshade::addon_event::destroy_effect_runtime>(reset);
    } else if (reason == DLL_PROCESS_DETACH && !reserved) {
        reshade::unregister_event<reshade::addon_event::reshade_begin_effects>(draw_frame);
        reshade::unregister_event<reshade::addon_event::destroy_effect_runtime>(reset);
        reshade::unregister_addon(module);
    }
    return TRUE;
}
