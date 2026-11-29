#pragma once

#include <h2/renderer/renderPipelines/renderPipeline.h>
#include <h2/renderer/passes/gBufferPass.h>
#include <h2/renderer/passes/buildTlasPass.h>
#include <h2/renderer/passes/tonemapPass.h>
#include <h2/renderer/passes/restirInitialCandidateGenerationPass.h>
#include <h2/renderer/passes/restirSpatialReusePass.h>
#include <h2/renderer/passes/restirShadingPass.h>
#include <h2/renderer/passes/debug/accumulationPass.h>

namespace Hydrogen
{
    class RealtimePathTracerRenderPipeline : public IRenderPipeline
    {
    public:
        static constexpr std::string_view Name = "RealtimePathTracer";

        void Initialize(GpuDevice& device, ShaderCompiler& shaderCompiler, uint32 renderWidth,
                        uint32 renderHeight) override;
        void Shutdown() override;

        std::string_view Render(FrameGraph& frameGraph, const FrameContext& frameContext) override;
        void BuildUI() override;

        std::string_view GetName() const override
        {
            return Name;
        }

    private:
        void DefineFrameGraphResources(FrameGraph& frameGraph, const FrameContext& frameContext);

    private:
        bool m_accumulate = false;

        // ReSTIR debug parameters; changing any of them restarts accumulation.
        bool m_spatialReuse = true;
        int32 m_candidateCount = 8;
        int32 m_spatialNeighborCount = 5;
        int32 m_spatialRadius = 30;
        bool m_settingsChanged = false;

        GBufferPass m_gBufferPass{};
        ReSTIRInitialCandidateGenerationPass m_restirInitialCandidateGenerationPass{};
        ReSTIRSpatialReusePass m_restirSpatialReusePass{};
        ReSTIRShadingPass m_restirShadingPass{};
        BuildTlasPass m_buildTlasPass{};
        TonemapPass m_tonemapPass{};
        AccumulationPass m_accumulationPass{};
    };
} // namespace Hydrogen
