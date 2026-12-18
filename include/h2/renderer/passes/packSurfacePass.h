#pragma once

#include <string>

#include <h2/renderer/passes/renderPass.h>
#include <h2/renderer/gpu/pipeline/pipelineState.h>
#include <h2/core/basicTypes.h>

namespace Hydrogen
{
    class PackSurfacePass : public IRenderPass
    {
    public:
        static constexpr DXGI_FORMAT SurfaceFormat = DXGI_FORMAT_R32G32B32A32_UINT;

        struct PushConstants
        {
            uint32 normalIndex = 0;
            uint32 depthIndex = 0;
            uint32 surfaceIndex = 0;
        };

        std::string normal = "GBuffer_Normal";
        std::string depth = "SceneDepth";
        std::string surface = "SurfaceHistory";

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
