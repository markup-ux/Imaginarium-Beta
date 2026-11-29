#include "renderer.hpp"

#include <dxgi1_4.h>
#include <windows.h>
#include <algorithm>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <vector>
#include <filesystem>
#include <iterator>
#include <cstring>
#include <cmath>

using namespace cohfx;
namespace fs = std::filesystem;

void checked(HRESULT code) {
    if (FAILED(code)) throw std::runtime_error("D3D12 error " + std::to_string(static_cast<unsigned>(code)));
}

std::vector<std::byte> read(const fs::path& path) {
    std::ifstream file(path, std::ios::binary | std::ios::ate);
    if (!file) throw std::runtime_error("Missing renderer fixture: " + path.string());
    std::vector<std::byte> bytes(static_cast<std::size_t>(file.tellg()));
    file.seekg(0);
    file.read(reinterpret_cast<char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
    if (!file) throw std::runtime_error("Could not read " + path.string());
    return bytes;
}

ComPtr<ID3D12Resource> allocate(ID3D12Device& device, D3D12_RESOURCE_DESC description,
                                D3D12_HEAP_TYPE type, D3D12_RESOURCE_STATES state) {
    D3D12_HEAP_PROPERTIES heap{};
    heap.Type = type;
    heap.VisibleNodeMask = heap.CreationNodeMask = 1;
    ComPtr<ID3D12Resource> result;
    checked(device.CreateCommittedResource(&heap, D3D12_HEAP_FLAG_NONE, &description, state,
                                           nullptr, IID_PPV_ARGS(&result)));
    return result;
}

ComPtr<ID3D12DescriptorHeap> descriptors(ID3D12Device& device, D3D12_DESCRIPTOR_HEAP_TYPE type) {
    D3D12_DESCRIPTOR_HEAP_DESC desc{type, 1};
    ComPtr<ID3D12DescriptorHeap> result;
    checked(device.CreateDescriptorHeap(&desc, IID_PPV_ARGS(&result)));
    return result;
}

constexpr UINT side = 128;
constexpr UINT pitch = side * 4;
constexpr auto color_format = DXGI_FORMAT_R8G8B8A8_UNORM;
constexpr auto depth_format = DXGI_FORMAT_D32_FLOAT;
constexpr std::array<float, 16> identity{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1};

D3D12_RESOURCE_DESC surface(DXGI_FORMAT format, D3D12_RESOURCE_FLAGS flags) {
    D3D12_RESOURCE_DESC desc{};
    desc.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D;
    desc.Width = desc.Height = side;
    desc.DepthOrArraySize = desc.MipLevels = 1;
    desc.Format = format;
    desc.SampleDesc.Count = 1;
    desc.Flags = flags;
    return desc;
}

std::array<Vertex, 6> quad(float left, float right, float depth) {
    const Vertex a{{left, -0.85f, depth}, {0, 1}}, b{{right, -0.85f, depth}, {1, 1}};
    const Vertex c{{left, 0.85f, depth}, {0, 0}}, d{{right, 0.85f, depth}, {1, 0}};
    return {a, b, c, b, d, c};
}

void draw_test(ID3D12Device& device, const fs::path& assets,
               const std::vector<Vertex>& mesh, const std::string& material, bool reversed, bool sampled, bool test_depth = true, bool invert_sample = false) {
    ComPtr<ID3D12CommandQueue> queue;
    const D3D12_COMMAND_QUEUE_DESC queue_desc{};
    checked(device.CreateCommandQueue(&queue_desc, IID_PPV_ARGS(&queue)));
    ComPtr<ID3D12CommandAllocator> allocator;
    checked(device.CreateCommandAllocator(D3D12_COMMAND_LIST_TYPE_DIRECT, IID_PPV_ARGS(&allocator)));
    ComPtr<ID3D12GraphicsCommandList> list;
    checked(device.CreateCommandList(0, D3D12_COMMAND_LIST_TYPE_DIRECT, allocator.Get(), nullptr,
                                     IID_PPV_ARGS(&list)));

    auto color = allocate(device, surface(color_format, D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET),
                          D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_RENDER_TARGET);
    auto depth = allocate(device, surface(DXGI_FORMAT_R32_TYPELESS, D3D12_RESOURCE_FLAG_ALLOW_DEPTH_STENCIL),
                          D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_DEPTH_WRITE);
    auto rtv = descriptors(device, D3D12_DESCRIPTOR_HEAP_TYPE_RTV);
    auto dsv = descriptors(device, D3D12_DESCRIPTOR_HEAP_TYPE_DSV);
    const auto rh = rtv->GetCPUDescriptorHandleForHeapStart();
    const auto dh = dsv->GetCPUDescriptorHandleForHeapStart();
    device.CreateRenderTargetView(color.Get(), nullptr, rh);
    D3D12_DEPTH_STENCIL_VIEW_DESC writable_depth{};
    writable_depth.Format = depth_format;
    writable_depth.ViewDimension = D3D12_DSV_DIMENSION_TEXTURE2D;
    device.CreateDepthStencilView(depth.Get(), &writable_depth, dh);

    Renderer renderer(device, color_format, sampled ? DXGI_FORMAT_UNKNOWN : depth_format, reversed);
    const auto ice_texture = read(assets / (material + ".texture"));
    bool rejected_truncation = false;
    try {
        renderer.load_texture(*list.Get(), std::span(ice_texture).first(ice_texture.size() - 1));
    } catch (const std::runtime_error&) {
        rejected_truncation = true;
    }
    if (!rejected_truncation) throw std::runtime_error("Truncated original texture was accepted");

    std::vector<Texture> original;
    for (const std::string& name : {material, std::string("electricring1copy"), std::string("glow"), std::string("Glow_03_funkycloud"),
                             std::string("IceCrystal03"), std::string("smoke"), std::string("snow_flake")}) {
        const auto bytes = read(assets / (std::string(name) + ".texture"));
        original.push_back(renderer.load_texture(*list.Get(), bytes));
    }
    // The depth surface is cleared to a plane between the two quads.
    auto near_quad = renderer.load_geometry(quad(-0.95f, -0.38f, reversed ? 0.8f : 0.2f));
    auto far_quad = renderer.load_geometry(quad(0.38f, 0.95f, 0.5f));
    auto ice = renderer.load_geometry(mesh);
    const D3D12_VIEWPORT viewport{0, 0, side, side, 0, 1};
    const D3D12_RECT scissor{0, 0, side, side};
    list->RSSetViewports(1, &viewport);
    list->RSSetScissorRects(1, &scissor);
    constexpr float black[]{0, 0, 0, 1};
    list->ClearRenderTargetView(rh, black, 0, nullptr);
    constexpr float forward_depth = 0.35f;
    const float raw_depth = reversed != invert_sample ? 1.0f - forward_depth : forward_depth;
    list->ClearDepthStencilView(dh, D3D12_CLEAR_FLAG_DEPTH, raw_depth, 0, 0, nullptr);
    D3D12_RESOURCE_BARRIER depth_ready{};
    depth_ready.Type = D3D12_RESOURCE_BARRIER_TYPE_TRANSITION;
    depth_ready.Transition = {depth.Get(), D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES,
                              D3D12_RESOURCE_STATE_DEPTH_WRITE, sampled ? D3D12_RESOURCE_STATE_PIXEL_SHADER_RESOURCE :
                                                                          D3D12_RESOURCE_STATE_DEPTH_READ};
    list->ResourceBarrier(1, &depth_ready);
    D3D12_DEPTH_STENCIL_VIEW_DESC read_only_depth{};
    read_only_depth.Format = depth_format;
    read_only_depth.ViewDimension = D3D12_DSV_DIMENSION_TEXTURE2D;
    read_only_depth.Flags = D3D12_DSV_FLAG_READ_ONLY_DEPTH;
    auto depth_view = descriptors(device, D3D12_DESCRIPTOR_HEAP_TYPE_DSV);
    const auto depth_handle = depth_view->GetCPUDescriptorHandleForHeapStart();
    device.CreateDepthStencilView(depth.Get(), &read_only_depth, depth_handle);
    list->OMSetRenderTargets(1, &rh, FALSE, sampled ? nullptr : &depth_handle);
    const auto shader_depth = descriptors(device, D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV);
    const auto shader_handle = shader_depth->GetCPUDescriptorHandleForHeapStart();
    D3D12_SHADER_RESOURCE_VIEW_DESC depth_srv{};
    depth_srv.Format = DXGI_FORMAT_R32_FLOAT;
    depth_srv.ViewDimension = D3D12_SRV_DIMENSION_TEXTURE2D;
    depth_srv.Shader4ComponentMapping = D3D12_DEFAULT_SHADER_4_COMPONENT_MAPPING;
    depth_srv.Texture2D.MipLevels = 1;
    device.CreateShaderResourceView(depth.Get(), &depth_srv, shader_handle);
    const SceneDepth scene{shader_handle, side, side, reversed, test_depth, invert_sample};
    ComPtr<ID3D12DescriptorHeap> particle_heap, mesh_heap;
    if (sampled) {
        particle_heap = renderer.sample_depth(original[5], scene);
        mesh_heap = renderer.sample_depth(original[0], scene);
    }
    constexpr std::array<float, 4> white{1, 1, 1, 1};
    renderer.draw(*list.Get(), near_quad, original[5], identity, white, Blend::additive, particle_heap.Get(), &scene);
    renderer.draw(*list.Get(), far_quad, original[5], identity, white, Blend::additive, particle_heap.Get(), &scene);
    auto mesh_to_clip = identity;
    mesh_to_clip[0] = mesh_to_clip[5] = 0.09f;
    mesh_to_clip[13] = -0.21f;
    mesh_to_clip[10] = reversed ? -0.02f : 0.02f;
    mesh_to_clip[14] = reversed ? 0.75f : 0.25f;
    renderer.draw(*list.Get(), ice, original[0], mesh_to_clip, white, mesh.size() == 68 * 3 ? Blend::alpha : Blend::additive, mesh_heap.Get(), &scene);

    D3D12_RESOURCE_BARRIER copy{};
    copy.Type = D3D12_RESOURCE_BARRIER_TYPE_TRANSITION;
    copy.Transition = {color.Get(), D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES,
                       D3D12_RESOURCE_STATE_RENDER_TARGET, D3D12_RESOURCE_STATE_COPY_SOURCE};
    list->ResourceBarrier(1, &copy);
    D3D12_RESOURCE_DESC rb{};
    rb.Dimension = D3D12_RESOURCE_DIMENSION_BUFFER;
    rb.Width = pitch * side;
    rb.Height = rb.DepthOrArraySize = rb.MipLevels = 1;
    rb.SampleDesc.Count = 1;
    rb.Layout = D3D12_TEXTURE_LAYOUT_ROW_MAJOR;
    const auto buffer = allocate(device, rb, D3D12_HEAP_TYPE_READBACK, D3D12_RESOURCE_STATE_COPY_DEST);
    D3D12_TEXTURE_COPY_LOCATION dest{}, src{};
    dest.pResource = buffer.Get();
    dest.Type = D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT;
    dest.PlacedFootprint.Footprint = {color_format, side, side, 1, pitch};
    src.pResource = color.Get();
    src.Type = D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX;
    list->CopyTextureRegion(&dest, 0, 0, 0, &src, nullptr);
    checked(list->Close());
    ID3D12CommandList* command = list.Get();
    queue->ExecuteCommandLists(1, &command);
    ComPtr<ID3D12Fence> fence;
    checked(device.CreateFence(0, D3D12_FENCE_FLAG_NONE, IID_PPV_ARGS(&fence)));
    checked(queue->Signal(fence.Get(), 1));
    if (fence->GetCompletedValue() < 1) {
        HANDLE event = CreateEventW(nullptr, FALSE, FALSE, nullptr);
        if (!event) throw std::runtime_error("Could not create fence event");
        const HRESULT registered = fence->SetEventOnCompletion(1, event);
        const DWORD waited = SUCCEEDED(registered) ? WaitForSingleObject(event, 10000) : WAIT_FAILED;
        CloseHandle(event);
        checked(registered);
        if (waited != WAIT_OBJECT_0) throw std::runtime_error("Renderer GPU check timed out");
    }
    const D3D12_RANGE bytes{0, pitch * side};
    void* mapped = nullptr;
    checked(buffer->Map(0, &bytes, &mapped));
    const auto* rgba = static_cast<const std::uint8_t*>(mapped);
    const auto lit = [&](unsigned first, unsigned end) {
        unsigned count = 0;
        for (unsigned y = 0; y < side; ++y) {
            for (unsigned x = first; x < end; ++x) {
                const auto* pixel = rgba + y * pitch + x * 4;
                count += pixel[0] || pixel[1] || pixel[2];
            }
        }
        return count;
    };
    const unsigned near_count = lit(0, 39), mesh_count = lit(45, 83), far_count = lit(90, side);
    const D3D12_RANGE nothing{0, 0};
    buffer->Unmap(0, &nothing);
    std::cout << (!test_depth ? "Bypassed " : sampled ? "Sampled " : "Attached ") << (reversed ? "Reverse-Z" : "Forward-Z") << (invert_sample ? " with inverted sample" : "") << ": particle=" << near_count
              << ", original mesh=" << mesh_count << ", occluded=" << far_count << '\n';
    if (near_count < 100 || mesh_count < 100 || (test_depth ? far_count != 0 : far_count < 100)) {
        throw std::runtime_error("Unexpected textured draw or depth result");
    }
}

int wmain(int argc, wchar_t** argv) {
    try {
        if (argc != 3 && argc != 4) throw std::runtime_error("Expected the staged asset directory and mesh fixture path");
        const auto wire = read(argv[2]);
        if (wire.empty() || wire.size() % (3 * sizeof(Vertex))) throw std::runtime_error("Unexpected CoH mesh size");
        const auto material = argc == 4 ? fs::path(argv[3]).string() : "icearmor";
        std::vector<Vertex> mesh(wire.size() / sizeof(Vertex));
        std::memcpy(mesh.data(), wire.data(), wire.size());
        // Frame the original test geometry in the center third of the viewport.
        for (auto& vertex : mesh) {
            if (!std::isfinite(vertex.position[0]) || !std::isfinite(vertex.position[1]) ||
                !std::isfinite(vertex.position[2])) throw std::runtime_error("Invalid mesh vertex");
        }
        if (material == "Glacier") {
            for (auto& vertex : mesh) {
                vertex.position[0] *= 0.19f;
                vertex.position[1] *= 1.7f;
                vertex.position[2] *= 0.19f;
            }
        }
        ComPtr<IDXGIFactory4> factory;
        checked(CreateDXGIFactory1(IID_PPV_ARGS(&factory)));
        ComPtr<IDXGIAdapter> adapter;
        checked(factory->EnumWarpAdapter(IID_PPV_ARGS(&adapter)));
        ComPtr<ID3D12Device> device;
        checked(D3D12CreateDevice(adapter.Get(), D3D_FEATURE_LEVEL_11_0, IID_PPV_ARGS(&device)));
        draw_test(*device.Get(), argv[1], mesh, material, false, false);
        draw_test(*device.Get(), argv[1], mesh, material, false, true);
        draw_test(*device.Get(), argv[1], mesh, material, true, false);
        draw_test(*device.Get(), argv[1], mesh, material, true, true);
        draw_test(*device.Get(), argv[1], mesh, material, false, true, false);
        draw_test(*device.Get(), argv[1], mesh, material, false, true, true, true);
        draw_test(*device.Get(), argv[1], mesh, material, true, true, true, true);
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
