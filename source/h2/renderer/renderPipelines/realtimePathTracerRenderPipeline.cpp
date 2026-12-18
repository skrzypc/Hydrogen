#include <array>
#include <string_view>

#include <directx/d3d12.h>

#include <imgui.h>

#include <h2/renderer/framegraph/frameGraph.h>
#include <h2/renderer/gpu/scene/gpuScene.h>
#include <h2/shaders/shaderInterop.h>
#include <h2/renderer/renderPipelines/realtimePathTracerRenderPipeline.h>

namespace Hydrogen
{
    void RealtimePathTracerRenderPipeline::Initialize(GpuDevice& device, ShaderCompiler& shaderCompiler,
                                                      uint32 renderWidth, uint32 renderHeight)
    {
        m_pDevice = &device;

        m_gBufferPass.Initialize(device, shaderCompiler);
        m_packSurfacePass.Initialize(device, shaderCompiler);
        m_buildTlasPass.Initialize(device, shaderCompiler);
        m_tonemapPass.Initialize(device, shaderCompiler);
        m_restirInitialCandidateGenerationPass.Initialize(device, shaderCompiler);
        m_restirTemporalReusePass.Initialize(device, shaderCompiler);
        m_restirSpatialReusePass.Initialize(device, shaderCompiler);
        m_restirShadingPass.Initialize(device, shaderCompiler);
        m_accumulationPass.Initialize(device, shaderCompiler);

        m_ReSTIRReservoirBuffers[0] =
            m_pDevice->CreateBuffer(L"ReSTIR_BufferA",
                                    Buffer::Desc{.elementCount = renderWidth * renderHeight,
                                                 .stride = sizeof(Reservoir),
                                                 .flags = D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS},
                                    ResourceState{});
        m_ReSTIRReservoirBuffers[1] =
            m_pDevice->CreateBuffer(L"ReSTIR_BufferB",
                                    Buffer::Desc{.elementCount = renderWidth * renderHeight,
                                                 .stride = sizeof(Reservoir),
                                                 .flags = D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS},
                                    ResourceState{});

        m_pSurfaceHistory = m_pDevice->CreateTexture(L"SurfaceHistory",
                                                     Texture::Desc{
                                                         .width = renderWidth,
                                                         .height = renderHeight,
                                                         .mipLevels = 1,
                                                         .arraySize = 1,
                                                         .format = PackSurfacePass::SurfaceFormat,
                                                         .flags = D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS,
                                                         .dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D,
                                                     },
                                                     ResourceState{.layout = D3D12_BARRIER_LAYOUT_COMMON});

        m_pAccumulationTarget = m_pDevice->CreateTexture(L"DebugAccumulationTarget",
                                                         Texture::Desc{
                                                             .width = renderWidth,
                                                             .height = renderHeight,
                                                             .mipLevels = 1,
                                                             .arraySize = 1,
                                                             .format = DXGI_FORMAT_R32G32B32A32_FLOAT,
                                                             .flags = D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS,
                                                             .dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D,
                                                         },
                                                         ResourceState{.layout = D3D12_BARRIER_LAYOUT_COMMON});
    }

    void RealtimePathTracerRenderPipeline::Shutdown() {}

    void RealtimePathTracerRenderPipeline::DefineFrameGraphResources(FrameGraph& frameGraph,
                                                                     const FrameContext& frameContext)
    {
        frameGraph.CreateTexture("GBuffer_Albedo", {
                                                       .width = frameContext.renderWidth,
                                                       .height = frameContext.renderHeight,
                                                       .mipLevels = 1,
                                                       .arraySize = 1,
                                                       .format = GBufferPass::AlbedoFormat,
                                                       .flags = D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET,
                                                       .dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D,
                                                       .optimizedClearColor = {0.0f, 0.0f, 0.0f, 1.0f},
                                                   });

        frameGraph.CreateTexture("GBuffer_Normal", {
                                                       .width = frameContext.renderWidth,
                                                       .height = frameContext.renderHeight,
                                                       .mipLevels = 1,
                                                       .arraySize = 1,
                                                       .format = GBufferPass::NormalFormat,
                                                       .flags = D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET,
                                                       .dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D,
                                                       .optimizedClearColor = {0.0f, 0.0f},
                                                   });

        frameGraph.CreateTexture("GBuffer_RM", {
                                                   .width = frameContext.renderWidth,
                                                   .height = frameContext.renderHeight,
                                                   .mipLevels = 1,
                                                   .arraySize = 1,
                                                   .format = GBufferPass::RoughnessMetallicFormat,
                                                   .flags = D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET,
                                                   .dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D,
                                                   .optimizedClearColor = {0.0f, 0.0f},
                                               });

        frameGraph.CreateTexture("GBuffer_MotionVectors", {
                                                              .width = frameContext.renderWidth,
                                                              .height = frameContext.renderHeight,
                                                              .mipLevels = 1,
                                                              .arraySize = 1,
                                                              .format = GBufferPass::MotionVectorsFormat,
                                                              .flags = D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET,
                                                              .dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D,
                                                              .optimizedClearColor = {0.0f, 0.0f},
                                                          });

        frameGraph.CreateTexture("SceneColor", {
                                                   .width = frameContext.renderWidth,
                                                   .height = frameContext.renderHeight,
                                                   .mipLevels = 1,
                                                   .arraySize = 1,
                                                   .format = DXGI_FORMAT_R16G16B16A16_FLOAT,
                                                   .flags = D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS,
                                                   .dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D,
                                                   .optimizedClearColor = {0.0f, 0.0f, 0.0f, 1.0f},
                                               });

        frameGraph.ImportTexture("AccumulationTarget", m_pAccumulationTarget.get());

        frameGraph.CreateTexture("Output", {
                                               .width = frameContext.displayWidth,
                                               .height = frameContext.displayHeight,
                                               .mipLevels = 1,
                                               .arraySize = 1,
                                               .format = frameContext.displayFormat,
                                               .flags = D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS,
                                               .dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D,
                                               .optimizedClearColor = {0.0f, 0.0f, 0.0f, 1.0f},
                                           });

        frameGraph.CreateTexture("SceneDepth", {
                                                   .width = frameContext.renderWidth,
                                                   .height = frameContext.renderHeight,
                                                   .mipLevels = 1,
                                                   .arraySize = 1,
                                                   .format = GBufferPass::DepthFormat,
                                                   .flags = D3D12_RESOURCE_FLAG_ALLOW_DEPTH_STENCIL,
                                                   .dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D,
                                                   .optimizedDepthClearValue = 0.0f,
                                               });

        frameGraph.ImportTexture("SurfaceHistory", m_pSurfaceHistory.get());

        const uint32 instanceCount = static_cast<uint32>(frameContext.renderScene.objects.size());
        const AccelerationStructureSizes tlasSizes = m_pDevice->GetTlasPrebuildSizes(instanceCount);

        frameGraph.CreateBuffer("TLAS", Buffer::Desc{.elementCount = static_cast<uint32>(tlasSizes.resultSize),
                                                     .stride = 1,
                                                     .flags = D3D12_RESOURCE_FLAG_RAYTRACING_ACCELERATION_STRUCTURE});

        frameGraph.CreateBuffer("TLASScratch", Buffer::Desc{.elementCount = static_cast<uint32>(tlasSizes.scratchSize),
                                                            .stride = 1,
                                                            .flags = D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS});

        frameGraph.CreateBuffer("ReSTIR_WorkingReservoirs",
                                Buffer::Desc{.elementCount = frameContext.renderWidth * frameContext.renderHeight,
                                             .stride = sizeof(Reservoir),
                                             .flags = D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS});

        frameGraph.ImportBuffer("ReSTIR_HistoryReservoirs",
                                m_ReSTIRReservoirBuffers.at((frameContext.frameNumber + 0) % 2).get());
        frameGraph.ImportBuffer("ReSTIR_FinalReservoirs",
                                m_ReSTIRReservoirBuffers.at((frameContext.frameNumber + 1) % 2).get());
    }

    std::string_view RealtimePathTracerRenderPipeline::Render(FrameGraph& frameGraph, const FrameContext& frameContext)
    {
        DefineFrameGraphResources(frameGraph, frameContext);

        m_bHistoryValid = !frameContext.sceneChanged;

        m_buildTlasPass.pScene = &frameContext.gpuScene;
        frameGraph.AddPass("BuildTLAS", m_buildTlasPass);

        m_gBufferPass.pScene = &frameContext.gpuScene;
        m_gBufferPass.renderObjects = frameContext.renderScene.objects;
        frameGraph.AddPass("GBuffer", m_gBufferPass);

        m_restirInitialCandidateGenerationPass.candidateCount = static_cast<uint32>(m_candidateCount);
        frameGraph.AddPass("ReSTIR_CandidatesGeneration", m_restirInitialCandidateGenerationPass);

        if (m_temporalReuse && m_bHistoryValid)
        {
            m_restirTemporalReusePass.historyCapMultiplier = static_cast<uint32>(m_temporalHistoryCap);
            frameGraph.AddPass("ReSTIR_TemporalReuse", m_restirTemporalReusePass);
        }

        m_restirSpatialReusePass.neighborCount = m_spatialReuse ? static_cast<uint32>(m_spatialNeighborCount) : 0u;
        m_restirSpatialReusePass.radiusPixels = static_cast<uint32>(m_spatialRadius);
        frameGraph.AddPass("ReSTIR_SpatialReuse", m_restirSpatialReusePass);

        frameGraph.AddPass("ReSTIR_Shading", m_restirShadingPass);

        // After every pass that reads last frame's surfaces.
        frameGraph.AddPass("PackSurface", m_packSurfacePass);

        if (m_accumulate)
        {
            m_accumulationPass.frameNumber = frameContext.frameNumber;
            m_accumulationPass.resetAccumulation = frameContext.sceneChanged || m_settingsChanged;
            frameGraph.AddPass("Accumulation", m_accumulationPass);
        }
        m_settingsChanged = false;

        frameGraph.AddPass("Tonemap", m_tonemapPass);

        return "Output";
    }

    void RealtimePathTracerRenderPipeline::BuildUI()
    {
        ImGui::SeparatorText("ReSTIR");

        m_settingsChanged |= ImGui::SliderInt("Candidates", &m_candidateCount, 1, 32);
        m_settingsChanged |= ImGui::Checkbox("Temporal reuse", &m_temporalReuse);
        if (m_temporalReuse)
        {
            m_settingsChanged |= ImGui::SliderInt("History cap (x M)", &m_temporalHistoryCap, 1, 50);
        }
        m_settingsChanged |= ImGui::Checkbox("Spatial reuse", &m_spatialReuse);
        if (m_spatialReuse)
        {
            m_settingsChanged |= ImGui::SliderInt("Spatial neighbors", &m_spatialNeighborCount, 0, 8);
            m_settingsChanged |= ImGui::SliderInt("Spatial radius (px)", &m_spatialRadius, 1, 60);
        }

        ImGui::SeparatorText("Debug");

        ImGui::Checkbox("Accumulate", &m_accumulate);
        if (m_accumulate)
        {
            ImGui::SameLine();
            ImGui::TextDisabled("(%u frames)", m_accumulationPass.GetAccumulatedFramesCount());
        }
    }
} // namespace Hydrogen
