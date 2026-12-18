#include <directx/d3d12.h>

#include <h2/renderer/gpu/device.h>
#include <h2/shaders/shaderCompiler.h>
#include <h2/renderer/framegraph/frameGraphBuilder.h>
#include <h2/renderer/gpu/commands/graphicsContext.h>
#include <h2/renderer/passes/packSurfacePass.h>

namespace Hydrogen
{
    void PackSurfacePass::Initialize(GpuDevice& device, ShaderCompiler& shaderCompiler)
    {
        m_pDevice = &device;

        Shader::Desc csDesc{
            .sourcePath = "packSurface.cs.hlsl",
            .name = "PackSurfaceCS",
            .entryPoint = "mainCS",
            .type = eShaderType::CS,
        };

        Shader cs(csDesc);
        shaderCompiler.Compile(cs);

        PipelineState::ComputeDesc psoDesc{
            .pComputeShader = &cs,
        };

        m_pso.CreateCompute(device, psoDesc);
    }

    void PackSurfacePass::Setup(FGBuilder& builder)
    {
        builder.Read(normal, FGAccess::Read::ShaderResource);
        builder.Read(depth, FGAccess::Read::ShaderResource);
        builder.Write(surface, FGAccess::Write::UnorderedAccess);

        const Texture::Desc& desc = builder.GetTextureDesc(surface);
        m_width = desc.width;
        m_height = desc.height;
    }

    void PackSurfacePass::Execute(FGExecuteContext& fgExecuteContext, GraphicsContext& graphicsContext)
    {
        ID3D12GraphicsCommandList10* cmd = graphicsContext.CmdList();

        cmd->SetComputeRootSignature(m_pDevice->GetRootSignature().Get());
        cmd->SetComputeRootConstantBufferView(static_cast<uint32>(eRootParam::FrameConstantBuffer),
                                              GraphicsContext::s_frameDataAddr);
        cmd->SetPipelineState(m_pso.Get());

        const PushConstants push{
            .normalIndex = fgExecuteContext.GetSRVIndex(normal),
            .depthIndex = fgExecuteContext.GetSRVIndex(depth),
            .surfaceIndex = fgExecuteContext.GetUAVIndex(surface),
        };
        graphicsContext.SetComputePushConstants(push);

        const uint32 groupCountX = (m_width + ThreadGroupSize - 1) / ThreadGroupSize;
        const uint32 groupCountY = (m_height + ThreadGroupSize - 1) / ThreadGroupSize;
        cmd->Dispatch(groupCountX, groupCountY, 1);
    }
} // namespace Hydrogen
