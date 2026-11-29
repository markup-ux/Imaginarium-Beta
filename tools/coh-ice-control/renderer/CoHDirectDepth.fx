texture CoHSceneDepth : DEPTH;
sampler CoHDepthSampler { Texture = CoHSceneDepth; };

void CoHDepthVS(uint vertex : SV_VertexID, out float4 position : SV_Position, out float2 uv : TEXCOORD0)
{
    uv = float2((vertex << 1) & 2, vertex & 2);
    position = float4(uv * float2(2, -2) + float2(-1, 1), 0, 1);
}
float4 CoHDepthPS(float4 position : SV_Position, float2 uv : TEXCOORD0) : SV_Target
{
    return tex2D(CoHDepthSampler, uv);
}
technique CoHDepthBinding < hidden = true; >
{
    pass
    {
        VertexShader = CoHDepthVS;
        PixelShader = CoHDepthPS;
        RenderTargetWriteMask = 0;
    }
}
