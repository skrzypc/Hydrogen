// Spatial reuse: resample this pixel's reservoir together with nearby ones.
// 1) Merge own and neighbor reservoirs. 2) Compute W using visibility-aware 1/Z.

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
    uint inputReservoirIndex;
    uint outputReservoirIndex;
    uint tlasIndex;
};

struct PassConstants
{
    uint neighborCount;
    uint radiusPixels;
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

    // Seed 1 keeps this sequence separate from the candidate pass.
    // TODO: Pass seed from the CPU.
    RngState rngState = InitRng(pixel, view.viewportSize, g_frame.frameNumber, 1);
    
    StructuredBuffer<Reservoir> inputReservoirBuffer = ResourceDescriptorHeap[g_push.inputReservoirIndex];

    uint pixelIndex = pixel.y * view.viewportSize.x + pixel.x;
    Reservoir inReservoir = inputReservoirBuffer[pixelIndex];

    Reservoir outReservoir;
    InitializeReservoir(outReservoir);

    StructuredBuffer<GpuLight> lightsBuffer = ResourceDescriptorHeap[g_frame.lightBufferIndex];

    Texture2D<float4> albedoTarget = ResourceDescriptorHeap[g_push.albedoIndex];
    Texture2D<float4> normalTarget = ResourceDescriptorHeap[g_push.normalIndex];
    Texture2D<float2> roughnessMetallicTarget = ResourceDescriptorHeap[g_push.roughnessMetallicIndex];

    Texture2D<float> depthTarget = ResourceDescriptorHeap[g_push.depthIndex];

    RWStructuredBuffer<Reservoir> outputReservoirBuffer = ResourceDescriptorHeap[g_push.outputReservoirIndex];
    
    float depth = depthTarget[pixel];

    if (depth <= 0.0f)
    {
        outputReservoirBuffer[pixel.y * view.viewportSize.x + pixel.x] = outReservoir;
        return;
    }

    float2 uv = (float2(pixel) + 0.5f) / view.viewportSize;
    float3 surfaceWorldPosition = ReconstructWorldPosition(uv, depth, view.invViewProjectionMx);

    float cameraDistance = length(surfaceWorldPosition - view.worldPosition);
    
    Surface surface;
    
    surface.albedo = albedoTarget[pixel].rgb;
    
    float2 roughnessMetallic = roughnessMetallicTarget[pixel];
    surface.roughness = roughnessMetallic.x;
    surface.metallic = roughnessMetallic.y;

    float4 rawNormals = normalTarget[pixel];
    
    float3 shadingNormal = DecodeOctahedral(rawNormals.xy);
    float3 V = normalize(view.worldPosition - surfaceWorldPosition);
    
    // Merge own reservoir first. p_hat * W * M is a reservoir's resampling weight.
    // Empty reservoirs have no valid light index; their p_hat is 0.
    float ownPHat = 0.0f;
    if (inReservoir.lightIndex < g_frame.lightCount)
    {
        ownPHat = CalculatePHat(lightsBuffer[inReservoir.lightIndex], surfaceWorldPosition, surface, shadingNormal, V);
    }

    float selectedPHat = 0.0f;
    if (UpdateReservoir(outReservoir, inReservoir.lightIndex, ownPHat * inReservoir.contributionWeight * inReservoir.sampleCount,
                    inReservoir.sampleCount, rngState))
    {
        selectedPHat = ownPHat;
    }

    int2 mergedPixels[8];
    uint mergedPixelCount = 0;
    
    for (uint i = 0; i < g_pass.neighborCount; ++i)
    {
        // Sample a random neighbor pixel in a disk around the current pixel.
        float randomRadius = g_pass.radiusPixels * sqrt(NextRandomFloat(rngState));
        float randomAngle = 2.0f * kPi * NextRandomFloat(rngState);

        float angleSin, angleCos;
        sincos(randomAngle, angleSin, angleCos);
        
        int2 offset = int2(round(float2(angleCos, angleSin) * randomRadius));

        int2 neighborPixel = int2(pixel) + offset;

        // Skip off-screen neighbors.
        if (any(neighborPixel < 0) || any(neighborPixel >= int2(view.viewportSize)) || all(neighborPixel == int2(pixel)))
        {
            continue;
        }

        float4 neighborRawNormals = normalTarget[neighborPixel];
        
        float neighborDepth = depthTarget[neighborPixel];
        float3 neighborShadingNormal = DecodeOctahedral(neighborRawNormals.xy);

        float2 neighborUv = (float2(neighborPixel) + 0.5f) / view.viewportSize;
        float3 neighborSurfaceWorldPosition = ReconstructWorldPosition(neighborUv, neighborDepth, view.invViewProjectionMx);

        // Reject neighbors that are too far away in camera space or have a significantly different normal.
        // Thresholds from Bitterli et al. 2020, section 4.4: camera distance within 10%, normals within 25 degrees
        // (cos = 0.906). Are there better ways to do this?
        float neighborCameraDistance = length(neighborSurfaceWorldPosition - view.worldPosition);
        if (neighborCameraDistance > 1.1f * cameraDistance || neighborCameraDistance < 0.9f * cameraDistance || dot(shadingNormal, neighborShadingNormal) < 0.906f)
        {
            continue;
        }

        Reservoir neighborReservoir = inputReservoirBuffer[neighborPixel.y * view.viewportSize.x + neighborPixel.x];

        // The neighbor's light, evaluated at this pixel's surface.
        float neighborPHat = 0.0f;
        if (neighborReservoir.lightIndex < g_frame.lightCount)
        {
            neighborPHat = CalculatePHat(lightsBuffer[neighborReservoir.lightIndex], surfaceWorldPosition, surface, shadingNormal, V);
        }

        // Remember every merged neighbor, even if its sample is not selected: its M is in the total,
        // so the Z loop must test it.
        mergedPixels[mergedPixelCount++] = neighborPixel;
        
        float resamplingWeight = neighborPHat * neighborReservoir.contributionWeight * neighborReservoir.sampleCount;
        
        if (UpdateReservoir(outReservoir, neighborReservoir.lightIndex, resamplingWeight, neighborReservoir.sampleCount, rngState))
        {
            selectedPHat = neighborPHat;
        }
    }

    // For unbiased results, Z is the total M of the merged reservoirs that could have produced the selected light:
    // p_hat > 0 and the light visible from their pixel. Visibility matters because the candidate pass discards
    // occluded samples.
    if (selectedPHat > 0.0f)
    {
        uint selectedLightIndex = outReservoir.lightIndex;

        GpuLight selectedLight = lightsBuffer[selectedLightIndex];

        RaytracingAccelerationStructure tlas = ResourceDescriptorHeap[g_push.tlasIndex];
  
        uint Z = 0;

        // Own p_hat > 0 is already known (selectedPHat). If the light is occluded here, W = 0,
        // so shading needs no shadow ray.
        if (TraceVisibilityRayInline(tlas, surfaceWorldPosition, DecodeOctahedral(normalTarget[pixel].zw), selectedLight))
        {
            Z += inReservoir.sampleCount;
        }
        else
        {
            outReservoir.contributionWeight = 0.0f;
            outputReservoirBuffer[pixel.y * view.viewportSize.x + pixel.x] = outReservoir;

            return;
        }
        
        for (uint i = 0; i < mergedPixelCount; ++i)
        {
            int2 neighborPixel = mergedPixels[i];

            float4 neighborRawNormals = normalTarget[neighborPixel];
            
            float neighborDepth = depthTarget[neighborPixel];
            float3 neighborNormal = DecodeOctahedral(neighborRawNormals.xy);

            float2 neighborUv = (float2(neighborPixel) + 0.5f) / view.viewportSize;
            float3 neighborSurfaceWorldPosition = ReconstructWorldPosition(neighborUv, neighborDepth, view.invViewProjectionMx);
        
            Reservoir neighborReservoir = inputReservoirBuffer[neighborPixel.y * view.viewportSize.x + neighborPixel.x];

            Surface neighborSurface;
    
            neighborSurface.albedo = albedoTarget[neighborPixel].rgb;
    
            float2 neighborRoughnessMetallic = roughnessMetallicTarget[neighborPixel];
            neighborSurface.roughness = neighborRoughnessMetallic.x;
            neighborSurface.metallic = neighborRoughnessMetallic.y;

            // Could the neighbor have produced the selected light? Test p_hat on its surface, then visibility.
            if (CalculatePHat(selectedLight, neighborSurfaceWorldPosition, neighborSurface, neighborNormal, normalize(view.worldPosition - neighborSurfaceWorldPosition)) > 0.0f)
            {
                if (TraceVisibilityRayInline(tlas, neighborSurfaceWorldPosition, DecodeOctahedral(neighborRawNormals.zw), selectedLight))
                {
                    Z += neighborReservoir.sampleCount;
                }
            }
        }

        // W = weightSum / (Z * p_hat of the selected light at this pixel).
        outReservoir.contributionWeight = Z > 0 ? outReservoir.weightSum / (float(Z) * selectedPHat) : 0.0f;
    }
    else
    {    
        outReservoir.contributionWeight = 0.0f;
    }
    
    outputReservoirBuffer[pixel.y * view.viewportSize.x + pixel.x] = outReservoir;
}
