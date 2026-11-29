#ifndef RESERVOIR_HLSLI
#define RESERVOIR_HLSLI

#include "../../include/h2/shaders/shaderInterop.h"
#include "rng.hlsli"

void InitializeReservoir(out Reservoir reservoir)
{
    reservoir.lightIndex = 0xffffffff;
    reservoir.contributionWeight = 0.0f;
    reservoir.sampleCount = 0;
    reservoir.weightSum = 0.0f;
}

// Streams one sample into the reservoir
// `weight` : the sample's resampling weight
// `sampleCount` : how many samples it stands for
//      Raw candidate passes p_hat / pdf and 1
//      Whole reservoir being reused passes p_hat * W * M (p_hat evaluated at the receiving surface) and its M.
bool UpdateReservoir(inout Reservoir reservoir, uint lightIndex, float weight, uint sampleCount,
                     inout RngState rngState)
{
    bool sampleAccepted = false;

    reservoir.weightSum += weight;
    reservoir.sampleCount += sampleCount;

    if (weight > 0.0f && NextRandomFloat(rngState) < (weight / reservoir.weightSum))
    {
        reservoir.lightIndex = lightIndex;
        sampleAccepted = true;
    }

    return sampleAccepted;
}

#endif // RESERVOIR_HLSLI
