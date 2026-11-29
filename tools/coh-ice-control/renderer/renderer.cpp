#include "renderer.hpp"

#include <d3dcompiler.h>
#include <algorithm>
#include <bit>
#include <cstring>
#include <limits>
#include <stdexcept>
#include <string>
#include <vector>

namespace cohfx {
namespace {

void check(HRESULT value, const char* operation) {
    if (FAILED(value)) {
        throw std::runtime_error(std::string(operation) + " failed (HRESULT " +
                                 std::to_string(static_cast<std::uint32_t>(value)) + ")");
    }
}

ComPtr<ID3D12Resource> resource(ID3D12Device& device, const D3D12_RESOURCE_DESC& desc,
                                D3D12_HEAP_TYPE heap_type, D3D12_RESOURCE_STATES state) {
    D3D12_HEAP_PROPERTIES heap{};
    heap.Type = heap_type;
    heap.CreationNodeMask = heap.VisibleNodeMask = 1;
    ComPtr<ID3D12Resource> result;
    check(device.CreateCommittedResource(&heap, D3D12_HEAP_FLAG_NONE, &desc, state, nullptr,
                                         IID_PPV_ARGS(&result)), "CreateCommittedResource");
    return result;
}

ComPtr<ID3D12Resource> upload_buffer(ID3D12Device& device, UINT64 size) {
    D3D12_RESOURCE_DESC desc{};
    desc.Dimension = D3D12_RESOURCE_DIMENSION_BUFFER;
    desc.Width = size;
    desc.Height = desc.DepthOrArraySize = desc.MipLevels = 1;
    desc.SampleDesc.Count = 1;
    desc.Layout = D3D12_TEXTURE_LAYOUT_ROW_MAJOR;
    return resource(device, desc, D3D12_HEAP_TYPE_UPLOAD, D3D12_RESOURCE_STATE_GENERIC_READ);
}

constexpr char shader[] = R"(
cbuffer Constants : register(b0) {
    row_major float4x4 local_to_clip;
    float4 tint;
    float4 depth_info;
};
struct Interpolants {
    float4 clip : SV_Position;
    float2 uv : TEXCOORD0;
};
Interpolants vertex_main(float3 position : POSITION, float2 uv : TEXCOORD0) {
    Interpolants result;
    result.clip = mul(float4(position, 1), local_to_clip);
    result.uv = uv;
    return result;
}
Texture2D original_texture : register(t0);
SamplerState linear_sampler : register(s0);
#ifdef SAMPLE_DEPTH
Texture2D<float> scene_depth : register(t1);
#endif
float4 pixel_main(Interpolants input) : SV_Target0 {
    float coverage = 1.0;
#ifdef SAMPLE_DEPTH
    if (depth_info.z >= 0.0) {
        uint width, height;
        scene_depth.GetDimensions(width, height);
        float2 uv = input.clip.xy * depth_info.xy;
        float2 pixel = uv * float2(width, height) - 0.5;
        float2 weight = frac(pixel);
        int2 edge = int2(width, height) - 1;
        int2 p = int2(floor(pixel));
        int2 p00 = clamp(p, int2(0, 0), edge);
        int2 p11 = clamp(p + 1, int2(0, 0), edge);
        float4 depths = float4(scene_depth.Load(int3(p00, 0)),
                                scene_depth.Load(int3(p11.x, p00.y, 0)),
                                scene_depth.Load(int3(p00.x, p11.y, 0)),
                                scene_depth.Load(int3(p11, 0)));
        if (depth_info.w != 0.0) depths = 1.0 - depths;
        float4 visible = depth_info.z > 0.0 ? step(depths, input.clip.z + 0.0001)
                                            : step(input.clip.z - 0.0001, depths);
        float top = lerp(visible.x, visible.y, weight.x);
        float bottom = lerp(visible.z, visible.w, weight.x);
        coverage = lerp(top, bottom, weight.y);
        if (coverage == 0) discard;
    }
#endif
    float4 color = original_texture.Sample(linear_sampler, input.uv) * tint;
    color.a *= coverage;
    return color;
}
)";

ComPtr<ID3DBlob> compile(const char* entry, const char* target, bool sampled_depth) {
    ComPtr<ID3DBlob> bytes, errors;
    constexpr D3D_SHADER_MACRO defines[]{{"SAMPLE_DEPTH", "1"}, {nullptr, nullptr}};
    const HRESULT result = D3DCompile(shader, sizeof(shader) - 1, nullptr,
                                     sampled_depth ? defines : nullptr, nullptr, entry,
                                     target, D3DCOMPILE_ENABLE_STRICTNESS, 0, &bytes, &errors);
    if (FAILED(result) && errors) {
        throw std::runtime_error(static_cast<const char*>(errors->GetBufferPointer()));
    }
    check(result, "D3DCompile");
    return bytes;
}

std::uint32_t u32(std::span<const std::byte> source, std::size_t offset) {
    if (offset > source.size() || source.size() - offset < 4) {
        throw std::runtime_error("Truncated Homecoming texture header");
    }
    std::uint32_t value;
    std::memcpy(&value, source.data() + offset, sizeof(value));
    return value;
}

struct DdsView {
    UINT width, height, levels;
    std::span<const std::byte> pixels;
};

DdsView parse_texture(std::span<const std::byte> source) {
    const auto offset = u32(source, 0);
    const auto length = u32(source, 4);
    if (offset < 32 || offset > source.size() || length != source.size() - offset || length < 128) {
        throw std::runtime_error("Invalid Homecoming texture bounds");
    }
    const auto dds = source.subspan(offset);
    const UINT height = u32(dds, 12);
    const UINT width = u32(dds, 16);
    const UINT levels = u32(dds, 28);
    if (u32(dds, 0) != 0x20534444 || u32(dds, 4) != 124 || u32(dds, 76) != 32 ||
        u32(dds, 84) != 0x35545844 || width != u32(source, 8) || height != u32(source, 12) ||
        std::min(width, height) == 0 || std::max(width, height) > D3D12_REQ_TEXTURE2D_U_OR_V_DIMENSION ||
        levels == 0 || levels > static_cast<UINT>(std::bit_width(std::max(width, height))) || u32(dds, 112) != 0) {
        throw std::runtime_error("Unsupported Homecoming DDS texture");
    }
    UINT64 size = 0;
    for (UINT level = 0; level < levels; ++level) {
        const auto columns = (std::max(1u, width >> level) + 3) / 4;
        const auto rows = (std::max(1u, height >> level) + 3) / 4;
        size += UINT64{columns} * rows * 16;
    }
    if (length - 128 != size) {
        throw std::runtime_error("Invalid Homecoming DDS mip payload size");
    }
    return {width, height, levels, dds.subspan(128)};
}

}

Renderer::Renderer(ID3D12Device& device, DXGI_FORMAT color, DXGI_FORMAT depth, bool reversed_z,
                   DXGI_SAMPLE_DESC samples) : sampled_depth_(depth == DXGI_FORMAT_UNKNOWN), device_(&device) {
    D3D12_DESCRIPTOR_RANGE srv{};
    srv.RangeType = D3D12_DESCRIPTOR_RANGE_TYPE_SRV;
    srv.NumDescriptors = sampled_depth_ ? 2 : 1;

    D3D12_ROOT_PARAMETER parameters[2]{};
    parameters[0].ParameterType = D3D12_ROOT_PARAMETER_TYPE_32BIT_CONSTANTS;
    parameters[0].Constants.Num32BitValues = 24;
    parameters[1].ParameterType = D3D12_ROOT_PARAMETER_TYPE_DESCRIPTOR_TABLE;
    parameters[1].DescriptorTable = {1, &srv};
    parameters[1].ShaderVisibility = D3D12_SHADER_VISIBILITY_PIXEL;

    D3D12_STATIC_SAMPLER_DESC sampler{};
    sampler.Filter = D3D12_FILTER_MIN_MAG_MIP_LINEAR;
    sampler.AddressU = sampler.AddressV = sampler.AddressW = D3D12_TEXTURE_ADDRESS_MODE_CLAMP;
    sampler.MaxAnisotropy = 1;
    sampler.ComparisonFunc = D3D12_COMPARISON_FUNC_ALWAYS;
    sampler.MaxLOD = D3D12_FLOAT32_MAX;
    sampler.ShaderVisibility = D3D12_SHADER_VISIBILITY_PIXEL;

    const D3D12_ROOT_SIGNATURE_DESC signature{
        2, parameters, 1, &sampler, D3D12_ROOT_SIGNATURE_FLAG_ALLOW_INPUT_ASSEMBLER_INPUT_LAYOUT
    };
    ComPtr<ID3DBlob> serialized, errors;
    check(D3D12SerializeRootSignature(&signature, D3D_ROOT_SIGNATURE_VERSION_1, &serialized, &errors),
          "D3D12SerializeRootSignature");
    check(device.CreateRootSignature(0, serialized->GetBufferPointer(), serialized->GetBufferSize(),
                                     IID_PPV_ARGS(&root_)), "CreateRootSignature");

    const auto vertex = compile("vertex_main", "vs_5_0", sampled_depth_);
    const auto pixel = compile("pixel_main", "ps_5_0", sampled_depth_);
    constexpr D3D12_INPUT_ELEMENT_DESC layout[]{
        {"POSITION", 0, DXGI_FORMAT_R32G32B32_FLOAT, 0, 0, D3D12_INPUT_CLASSIFICATION_PER_VERTEX_DATA, 0},
        {"TEXCOORD", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 12, D3D12_INPUT_CLASSIFICATION_PER_VERTEX_DATA, 0},
    };
    D3D12_GRAPHICS_PIPELINE_STATE_DESC pipeline{};
    pipeline.pRootSignature = root_.Get();
    pipeline.InputLayout = {layout, 2};
    pipeline.VS = {vertex->GetBufferPointer(), vertex->GetBufferSize()};
    pipeline.PS = {pixel->GetBufferPointer(), pixel->GetBufferSize()};
    pipeline.PrimitiveTopologyType = D3D12_PRIMITIVE_TOPOLOGY_TYPE_TRIANGLE;
    pipeline.SampleMask = UINT_MAX;
    pipeline.SampleDesc = samples;
    pipeline.NumRenderTargets = 1;
    pipeline.RTVFormats[0] = color;
    pipeline.DSVFormat = depth;
    pipeline.RasterizerState.FillMode = D3D12_FILL_MODE_SOLID;
    pipeline.RasterizerState.CullMode = D3D12_CULL_MODE_NONE;
    pipeline.RasterizerState.DepthClipEnable = TRUE;
    pipeline.DepthStencilState.DepthEnable = !sampled_depth_;
    pipeline.DepthStencilState.DepthWriteMask = D3D12_DEPTH_WRITE_MASK_ZERO;
    pipeline.DepthStencilState.DepthFunc = reversed_z ? D3D12_COMPARISON_FUNC_GREATER_EQUAL :
                                                       D3D12_COMPARISON_FUNC_LESS_EQUAL;
    auto& target = pipeline.BlendState.RenderTarget[0];
    target.BlendEnable = TRUE;
    target.SrcBlend = D3D12_BLEND_SRC_ALPHA;
    target.DestBlend = D3D12_BLEND_INV_SRC_ALPHA;
    target.BlendOp = D3D12_BLEND_OP_ADD;
    target.SrcBlendAlpha = D3D12_BLEND_ONE;
    target.DestBlendAlpha = D3D12_BLEND_INV_SRC_ALPHA;
    target.BlendOpAlpha = D3D12_BLEND_OP_ADD;
    target.LogicOp = D3D12_LOGIC_OP_NOOP;
    target.RenderTargetWriteMask = D3D12_COLOR_WRITE_ENABLE_RED | D3D12_COLOR_WRITE_ENABLE_GREEN |
                                   D3D12_COLOR_WRITE_ENABLE_BLUE;
    check(device.CreateGraphicsPipelineState(&pipeline, IID_PPV_ARGS(&alpha_)),
          "CreateGraphicsPipelineState (alpha)");
    target.DestBlend = D3D12_BLEND_ONE;
    check(device.CreateGraphicsPipelineState(&pipeline, IID_PPV_ARGS(&additive_)),
          "CreateGraphicsPipelineState (additive)");
}

Texture Renderer::load_texture(ID3D12GraphicsCommandList& list,
                               std::span<const std::byte> source) const {
    const auto dds = parse_texture(source);
    D3D12_RESOURCE_DESC desc{};
    desc.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D;
    desc.Width = dds.width;
    desc.Height = dds.height;
    desc.DepthOrArraySize = 1;
    desc.MipLevels = static_cast<UINT16>(dds.levels);
    desc.Format = DXGI_FORMAT_BC3_UNORM;
    desc.SampleDesc.Count = 1;
    Texture texture;
    texture.image = resource(*device_.Get(), desc, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_COPY_DEST);
    std::vector<D3D12_PLACED_SUBRESOURCE_FOOTPRINT> footprints(dds.levels);
    std::vector<UINT> rows(dds.levels);
    std::vector<UINT64> pitches(dds.levels);
    UINT64 allocation;
    device_->GetCopyableFootprints(&desc, 0, dds.levels, 0, footprints.data(), rows.data(),
                                  pitches.data(), &allocation);
    texture.upload = upload_buffer(*device_.Get(), allocation);
    const D3D12_DESCRIPTOR_HEAP_DESC heap{
        D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV, 1, D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE, 0
    };
    check(device_->CreateDescriptorHeap(&heap, IID_PPV_ARGS(&texture.descriptors)), "CreateDescriptorHeap");
    D3D12_SHADER_RESOURCE_VIEW_DESC view{};
    view.Format = DXGI_FORMAT_BC3_UNORM;
    view.ViewDimension = D3D12_SRV_DIMENSION_TEXTURE2D;
    view.Shader4ComponentMapping = D3D12_DEFAULT_SHADER_4_COMPONENT_MAPPING;
    view.Texture2D.MipLevels = dds.levels;
    device_->CreateShaderResourceView(texture.image.Get(), &view,
                                     texture.descriptors->GetCPUDescriptorHandleForHeapStart());

    void* mapped = nullptr;
    const D3D12_RANGE no_read{0, 0};
    check(texture.upload->Map(0, &no_read, &mapped), "Map texture upload buffer");
    const std::byte* original = dds.pixels.data();
    for (UINT level = 0; level < dds.levels; ++level) {
        const auto& footprint = footprints[level];
        auto* destination = static_cast<std::byte*>(mapped) + footprint.Offset;
        for (UINT row = 0; row < rows[level]; ++row) {
            std::memcpy(destination, original, static_cast<std::size_t>(pitches[level]));
            destination += footprint.Footprint.RowPitch;
            original += pitches[level];
        }
        D3D12_TEXTURE_COPY_LOCATION from{};
        from.pResource = texture.upload.Get();
        from.Type = D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT;
        from.PlacedFootprint = footprint;
        D3D12_TEXTURE_COPY_LOCATION to{};
        to.pResource = texture.image.Get();
        to.Type = D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX;
        to.SubresourceIndex = level;
        list.CopyTextureRegion(&to, 0, 0, 0, &from, nullptr);
    }
    texture.upload->Unmap(0, nullptr);
    D3D12_RESOURCE_BARRIER barrier{};
    barrier.Type = D3D12_RESOURCE_BARRIER_TYPE_TRANSITION;
    barrier.Transition = {texture.image.Get(), D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES,
                          D3D12_RESOURCE_STATE_COPY_DEST, D3D12_RESOURCE_STATE_PIXEL_SHADER_RESOURCE};
    list.ResourceBarrier(1, &barrier);
    return texture;
}

Geometry Renderer::load_geometry(std::span<const Vertex> triangles) const {
    if (triangles.empty() || triangles.size() % 3 || triangles.size_bytes() > UINT_MAX) {
        throw std::runtime_error("Expected a triangle list that fits a D3D12 vertex buffer");
    }
    Geometry geometry;
    geometry.vertices = upload_buffer(*device_.Get(), triangles.size_bytes());
    void* mapped = nullptr;
    const D3D12_RANGE no_read{0, 0};
    check(geometry.vertices->Map(0, &no_read, &mapped), "Map vertex upload buffer");
    std::memcpy(mapped, triangles.data(), triangles.size_bytes());
    geometry.vertices->Unmap(0, nullptr);
    geometry.view = {geometry.vertices->GetGPUVirtualAddress(), static_cast<UINT>(triangles.size_bytes()),
                     sizeof(Vertex)};
    geometry.count = static_cast<UINT>(triangles.size());
    return geometry;
}

ComPtr<ID3D12DescriptorHeap> Renderer::sample_depth(const Texture& texture, const SceneDepth& depth) const {
    const D3D12_DESCRIPTOR_HEAP_DESC desc{
        D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV, 2, D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE, 0
    };
    ComPtr<ID3D12DescriptorHeap> heap;
    check(device_->CreateDescriptorHeap(&desc, IID_PPV_ARGS(&heap)), "Create scene descriptor heap");
    auto slot = heap->GetCPUDescriptorHandleForHeapStart();
    D3D12_SHADER_RESOURCE_VIEW_DESC view{};
    view.Format = DXGI_FORMAT_BC3_UNORM;
    view.ViewDimension = D3D12_SRV_DIMENSION_TEXTURE2D;
    view.Shader4ComponentMapping = D3D12_DEFAULT_SHADER_4_COMPONENT_MAPPING;
    view.Texture2D.MipLevels = texture.image->GetDesc().MipLevels;
    device_->CreateShaderResourceView(texture.image.Get(), &view, slot);
    slot.ptr += device_->GetDescriptorHandleIncrementSize(desc.Type);
    device_->CopyDescriptorsSimple(1, slot, depth.source, desc.Type);
    return heap;
}

void Renderer::draw(ID3D12GraphicsCommandList& list, const Geometry& geometry,
                    const Texture& texture, const std::array<float, 16>& local_to_clip,
                    const std::array<float, 4>& tint, Blend blend, ID3D12DescriptorHeap* sampled_descriptors,
                    const SceneDepth* scene) const {
    if (sampled_depth_ && (!scene || !sampled_descriptors || scene->width == 0 || scene->height == 0)) {
        throw std::runtime_error("The sampled-depth renderer needs a scene depth view");
    }
    list.SetPipelineState(blend == Blend::alpha ? alpha_.Get() : additive_.Get());
    list.SetGraphicsRootSignature(root_.Get());
    ID3D12DescriptorHeap* heap = sampled_depth_ ? sampled_descriptors : texture.descriptors.Get();
    list.SetDescriptorHeaps(1, &heap);
    list.SetGraphicsRoot32BitConstants(0, 16, local_to_clip.data(), 0);
    list.SetGraphicsRoot32BitConstants(0, 4, tint.data(), 16);
    if (sampled_depth_) {
        const float info[]{1.0f / scene->width, 1.0f / scene->height, !scene->test ? -1.0f : scene->reversed ? 1.0f : 0.0f,
                           scene->invert_sample ? 1.0f : 0.0f};
        list.SetGraphicsRoot32BitConstants(0, 4, info, 20);
    }
    list.SetGraphicsRootDescriptorTable(1, heap->GetGPUDescriptorHandleForHeapStart());
    list.IASetPrimitiveTopology(D3D_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    list.IASetVertexBuffers(0, 1, &geometry.view);
    list.DrawInstanced(geometry.count, 1, 0, 0);
}

}
