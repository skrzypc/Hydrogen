#include "include/common.hlsli"
#include "include/shaderUtils.hlsli"

struct PushConstants
{
    uint normalIndex;
    uint depthIndex;
    uint surfaceIndex;
};

ConstantBuffer<PushConstants> g_push : register(b0, space0);

[numthreads(8, 8, 1)]
void mainCS(uint3 dispatchThreadId : SV_DispatchThreadID)
{
    StructuredBuffer<ViewData> views = ResourceDescriptorHeap[g_frame.viewBufferIndex];
    ViewData view = views[g_frame.mainViewIndex];

    uint2 pixel = dispatchThreadId.xy;
    if (any(pixel >= uint2(view.viewportSize)))
    {
        return;
    }

    Texture2D<float4> normalTarget = ResourceDescriptorHeap[g_push.normalIndex];
    Texture2D<float> depthTarget = ResourceDescriptorHeap[g_push.depthIndex];
    RWTexture2D<uint4> surfaceTarget = ResourceDescriptorHeap[g_push.surfaceIndex];

    float4 normals = normalTarget[pixel];
    float depth = depthTarget[pixel];

    surfaceTarget[pixel] = uint4(asuint(depth), PackSnorm2x16(normals.xy), PackSnorm2x16(normals.zw), 0u);
}
