#pragma once

#include <d3d12.h>
#include <wrl/client.h>
#include <array>
#include <cstddef>
#include <cstdint>
#include <span>

namespace cohfx {

using Microsoft::WRL::ComPtr;

struct Vertex {
    float position[3];
    float uv[2];
};

struct Texture {
    ComPtr<ID3D12Resource> image;
    ComPtr<ID3D12Resource> upload;
    ComPtr<ID3D12DescriptorHeap> descriptors;
};

struct SceneDepth {
    D3D12_CPU_DESCRIPTOR_HANDLE source;
    UINT width, height;
    bool reversed;
    bool test = true;
    bool invert_sample = false;
};

struct Geometry {
    ComPtr<ID3D12Resource> vertices;
    D3D12_VERTEX_BUFFER_VIEW view{};
    UINT count{};
};

enum class Blend { alpha, additive };

// The host binds a color RTV and a read-only scene DSV, with matching sample counts,
// and sets the viewport and scissor. Draw changes the graphics pipeline and descriptor heap.
// It must retain the resources until the command list finishes on the GPU.
class Renderer {
public:
    Renderer(ID3D12Device& device, DXGI_FORMAT color, DXGI_FORMAT depth, bool reversed_z,
             DXGI_SAMPLE_DESC samples = {1, 0});

    Texture load_texture(ID3D12GraphicsCommandList& list, std::span<const std::byte> source) const;
    Geometry load_geometry(std::span<const Vertex> triangles) const;
    ComPtr<ID3D12DescriptorHeap> sample_depth(const Texture& texture, const SceneDepth& depth) const;
    void draw(ID3D12GraphicsCommandList& list, const Geometry& geometry, const Texture& texture,
              const std::array<float, 16>& local_to_clip, const std::array<float, 4>& tint,
              Blend blend = Blend::alpha,
              ID3D12DescriptorHeap* sampled_descriptors = nullptr,
              const SceneDepth* scene = nullptr) const;

private:
    bool sampled_depth_;
    ComPtr<ID3D12Device> device_;
    ComPtr<ID3D12RootSignature> root_;
    ComPtr<ID3D12PipelineState> alpha_;
    ComPtr<ID3D12PipelineState> additive_;
};

}
