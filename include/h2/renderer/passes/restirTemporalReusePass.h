#pragma once

#include <string>

#include <h2/renderer/passes/renderPass.h>
#include <h2/renderer/framegraph/frameGraphBuilder.h>
#include <h2/renderer/gpu/pipeline/pipelineState.h>
#include <h2/renderer/gpu/device.h>

namespace Hydrogen
{
    class ReSTIRTemporalReusePass : public IRenderPass
    {
    public:
        struct PushConstants
        {
            uint32 albedoIndex;
            uint32 normalIndex;
            uint32 roughnessMetallicIndex;
            uint32 depthIndex;
            uint32 reservoirIndex;
            uint32 historyReservoirIndex;
            uint32 tlasIndex;
        };

        struct PassConstants
        {
            uint32 historyCapMultiplier;
            uint32 motionVectorsIndex;
            uint32 surfaceHistoryIndex;
        };

        uint32 historyCapMultiplier = 20;

        std::string reservoirs = "ReSTIR_WorkingReservoirs";
        std::string history = "ReSTIR_HistoryReservoirs";

        void Initialize(GpuDevice& device, ShaderCompiler& shaderCompiler) override;
        void Setup(FGBuilder& builder) override;
        void Execute(FGExecuteContext& fgExecuteContext, GraphicsContext& graphicsContext) override;

    private:
        static constexpr uint32 ThreadGroupSize = 8;

        GpuDevice* m_pDevice = nullptr;

        PipelineState m_pso{};

        uint32 m_width = 0;
        uint32 m_height = 0;
    };
} // namespace Hydrogen
