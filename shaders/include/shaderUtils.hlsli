#ifndef SHADERUTILS_HLSLI
#define SHADERUTILS_HLSLI

float3 LinearToSrgb(float3 linearColor)
{
    linearColor = max(linearColor, 0.0f);

    float3 low = linearColor * 12.92f;
    float3 high = 1.055f * pow(linearColor, 1.0f / 2.4f) - 0.055f;

    return lerp(low, high, step(0.0031308f, linearColor));
}

float2 EncodeOctahedral(float3 normal)
{
    normal /= (abs(normal.x) + abs(normal.y) + abs(normal.z));

    if (normal.z >= 0.0f)
    {
        return normal.xy;
    }

    float2 wrapped;
    wrapped.x = (1.0f - abs(normal.y)) * (normal.x >= 0.0f ? 1.0f : -1.0f);
    wrapped.y = (1.0f - abs(normal.x)) * (normal.y >= 0.0f ? 1.0f : -1.0f);

    return wrapped;
}

float3 DecodeOctahedral(float2 encoded)
{
    float3 normal = float3(encoded.x, encoded.y, 1.0f - abs(encoded.x) - abs(encoded.y));

    float fold = saturate(-normal.z);
    normal.x += normal.x >= 0.0f ? -fold : fold;
    normal.y += normal.y >= 0.0f ? -fold : fold;

    return normalize(normal);
}

// Narkowicz fit of the ACES filmic curve.
float3 TonemapAces(float3 color)
{
    const float a = 2.51f;
    const float b = 0.03f;
    const float c = 2.43f;
    const float d = 0.59f;
    const float e = 0.14f;

    return saturate((color * (a * color + b)) / (color * (c * color + d) + e));
}

// Based of https://jcgt.org/published/0006/01/01/
void OrthonormalBasis(out float3 tangent, const float3 normal, out float3 bitangent)
{
    const float s = (normal.z >= 0.0f) ? 1.0f : -1.0f;
    const float a = -1.0f / (s + normal.z);
    const float b = normal.x * normal.y * a;

    tangent = float3(1.0f + s * normal.x * normal.x * a, s * b, -s * normal.x);
    bitangent = float3(b, s + normal.y * normal.y * a, -normal.y);

    return;
}

float3 DebugColorFromId(uint id)
{
    uint hash = id * 2654435761u;
    return float3(float((hash >> 0) & 0xFF) / 255.0f, float((hash >> 8) & 0xFF) / 255.0f,
                  float((hash >> 16) & 0xFF) / 255.0f);
}

float3 ReconstructWorldPosition(float2 uv, float depth, float4x4 invViewProjection)
{
    float2 ndc = float2(uv.x * 2.0f - 1.0f, 1.0f - uv.y * 2.0f);

    float4 clipPosition = float4(ndc, depth, 1.0f);
    float4 worldPosition = mul(invViewProjection, clipPosition);

    return worldPosition.xyz / worldPosition.w;
}

// TODO: Implement RT Gems 2, Chapter 6's robust self-intersection avoidance instead of a fixed epsilon.
static const float kRayOriginBiasDistance = 0.001f;

float3 OffsetRayOrigin(const float3 worldPosition, const float3 geometryNormal)
{
    return worldPosition + geometryNormal * kRayOriginBiasDistance;
}

// Two values in [-1, 1] as 16-bit snorm each (e.g. an octahedral normal), matching an R16G16_SNORM texel.
uint PackSnorm2x16(float2 value)
{
    int2 quantized = int2(round(clamp(value, -1.0f, 1.0f) * 32767.0f));
    return (uint(quantized.x) & 0xFFFFu) | (uint(quantized.y) << 16);
}

float2 UnpackSnorm2x16(uint packed)
{
    int2 quantized = int2(int(packed << 16) >> 16, int(packed) >> 16);
    return max(float2(quantized) / 32767.0f, -1.0f);
}

#endif // SHADERUTILS_HLSLI
