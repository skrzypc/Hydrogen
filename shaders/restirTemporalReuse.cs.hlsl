
#include "include/common.hlsli"
#include "include/lighting.hlsli"
#include "include/brdf.hlsli"
#include "include/reservoir.hlsli"

struct PushConstants
{
    uint albedoIndex;
    uint normalIndex;
    uint roughnessMetallicIndex;
    uint depthIndex;
    uint reservoirIndex; // UAV, updated in place.
    uint historyReservoirIndex;
    uint tlasIndex;
};

struct PassConstants
{
    uint historyCapMultiplier;
    uint motionVectorsIndex;
    uint surfaceHistoryIndex;
};

ConstantBuffer<PushConstants> g_push : register(b0, space0);
ConstantBuffer<PassConstants> g_pass : register(b1, space0);

// Unshadowed target function of the given light, evaluated at the receiving surface (never taken from the source pixel).
float CalculatePHat(GpuLight light, float3 surfaceWorldPosition, Surface surface, float3 N, float3 V)
{
    float3 lightDirection;
    float lightDistance;
    GetLightDirectionAndDistance(light, surfaceWorldPosition, lightDirection, lightDistance);

    float3 lightIrradiance = GetLightIrradiancePT(light, lightDirection, lightDistance);

    float3 materialBrdf = EvaluateBrdfGgx(surface, N, V, lightDirection); // GGX
    float NoL = saturate(dot(N, lightDirection));

    return CalculateLuminance(materialBrdf * lightIrradiance * NoL);
}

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

    uint pixelIndex = pixel.y * view.viewportSize.x + pixel.x;

    RngState rngState = InitRng(pixel, view.viewportSize, g_frame.frameNumber, 2);
    
    StructuredBuffer<GpuLight> lightsBuffer = ResourceDescriptorHeap[g_frame.lightBufferIndex];

    Texture2D<float4> albedoTarget = ResourceDescriptorHeap[g_push.albedoIndex];
    Texture2D<float4> normalTarget = ResourceDescriptorHeap[g_push.normalIndex];
    Texture2D<float2> roughnessMetallicTarget = ResourceDescriptorHeap[g_push.roughnessMetallicIndex];

    Texture2D<float> depthTarget = ResourceDescriptorHeap[g_push.depthIndex];
    
    float depth = depthTarget[pixel];

    if (depth <= 0.0f)
    {
        return;
    }
    
    float2 uv = (float2(pixel) + 0.5f) / view.viewportSize;
    float3 surfaceWorldPosition = ReconstructWorldPosition(uv, depth, view.invViewProjectionMx);
        
    Texture2D<float2> motionVectors = ResourceDescriptorHeap[g_pass.motionVectorsIndex];
    
    float2 prevUv = uv + motionVectors[pixel];

    if (any(prevUv < 0.0f) || any(prevUv >= 1.0f))
    {
        return;
    }
    
    uint2 prevPixel = uint2(prevUv * view.viewportSize);
    uint prevPixelIndex = prevPixel.y * view.viewportSize.x + prevPixel.x;
    
    RWStructuredBuffer<Reservoir> reservoirBuffer = ResourceDescriptorHeap[g_push.reservoirIndex];
    StructuredBuffer<Reservoir> historyReservoirBuffer = ResourceDescriptorHeap[g_push.historyReservoirIndex];

    Reservoir reservoir = reservoirBuffer[pixelIndex];
    Reservoir historyReservoir = historyReservoirBuffer[prevPixelIndex];

    // Cap influence of history reservoir to avoid over-accumulation.
    historyReservoir.sampleCount = min(g_pass.historyCapMultiplier * reservoir.sampleCount, historyReservoir.sampleCount);

    float cameraDistance = length(surfaceWorldPosition - view.worldPosition);
    
    Surface surface;
    
    surface.albedo = albedoTarget[pixel].rgb;
    
    float2 roughnessMetallic = roughnessMetallicTarget[pixel];
    surface.roughness = roughnessMetallic.x;
    surface.metallic = roughnessMetallic.y;

    float4 rawNormals = normalTarget[pixel];
    float3 shadingNormal = DecodeOctahedral(rawNormals.xy);
    float3 geometryNormal = DecodeOctahedral(rawNormals.zw);
    float3 V = normalize(view.worldPosition - surfaceWorldPosition);
    
    Reservoir temporalReservoir;
    InitializeReservoir(temporalReservoir);

    Texture2D<uint4> surfaceHistoryTexture = ResourceDescriptorHeap[g_pass.surfaceHistoryIndex];

    uint4 surfaceHistory = surfaceHistoryTexture[prevPixel];

    float prevDepth = asfloat(surfaceHistory.x);
    float3 prevGeometryNormal = DecodeOctahedral(UnpackSnorm2x16(surfaceHistory.b));

    float3 prevSurfaceWorldPosition = ReconstructWorldPosition(prevUv, prevDepth, view.prevInvViewProjectionMx);

    float prevCameraDistance = length(prevSurfaceWorldPosition - view.prevWorldPosition);
        
    if (prevCameraDistance <= 1.1f * cameraDistance && prevCameraDistance >= 0.9f * cameraDistance && dot(geometryNormal, prevGeometryNormal) >= 0.906f)
    {
        float initalPHat = reservoir.lightIndex < g_frame.lightCount ?
            CalculatePHat(lightsBuffer[reservoir.lightIndex], surfaceWorldPosition, surface, shadingNormal, V) :
            0.0f;

        UpdateReservoir(temporalReservoir, reservoir.lightIndex, initalPHat * reservoir.contributionWeight * reservoir.sampleCount, reservoir.sampleCount, rngState);
        
        float historyPHat = historyReservoir.lightIndex < g_frame.lightCount ?
            CalculatePHat(lightsBuffer[historyReservoir.lightIndex], surfaceWorldPosition, surface, shadingNormal, V) :
            0.0f;
        
        bool bReservoirUpdated = UpdateReservoir(temporalReservoir, historyReservoir.lightIndex, historyPHat * historyReservoir.contributionWeight * historyReservoir.sampleCount, historyReservoir.sampleCount, rngState);

        float selectedPHat = bReservoirUpdated ? historyPHat : initalPHat;
        temporalReservoir.contributionWeight = (selectedPHat > 0.0f && temporalReservoir.sampleCount > 0) ?
            temporalReservoir.weightSum / (float(temporalReservoir.sampleCount) * selectedPHat) :
            0.0f;

        reservoirBuffer[pixelIndex] = temporalReservoir;
    }
}
