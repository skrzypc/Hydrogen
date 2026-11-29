#include <directx/d3d12.h>

#include <h2/renderer/gpu/device.h>
#include <h2/shaders/shaderCompiler.h>
#include <h2/renderer/gpu/commands/graphicsContext.h>
#include <h2/renderer/framegraph/frameGraphBuilder.h>
#include <h2/renderer/passes/restirSpatialReusePass.h>

namespace Hydrogen
{
    void ReSTIRSpatialReusePass::Initialize(GpuDevice& device, ShaderCompiler& shaderCompiler)
    {
        m_pDevice = &device;

        Shader::Desc csDesc{
            .sourcePath = "restirSpatialReuse.cs.hlsl",
            .name = "ReSTIRSpatialReuse",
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

    void ReSTIRSpatialReusePass::Setup(FGBuilder& builder)
    {
        builder.Read("TLAS", FGAccess::Read::AccelerationStructure);

        builder.Read("GBuffer_Albedo", FGAccess::Read::ShaderResource);
        builder.Read("GBuffer_Normal", FGAccess::Read::ShaderResource);
        builder.Read("GBuffer_RM", FGAccess::Read::ShaderResource);
        builder.Read("SceneDepth", FGAccess::Read::ShaderResource);

        builder.Read(input, FGAccess::Read::ShaderResource);
        builder.Write(output, FGAccess::Write::UnorderedAccess);

        const Texture::Desc& desc = builder.GetTextureDesc("GBuffer_Normal");
        m_width = desc.width;
        m_height = desc.height;
    }

    void ReSTIRSpatialReusePass::Execute(FGExecuteContext& fgExecuteContext, GraphicsContext& graphicsContext)
    {
        ID3D12GraphicsCommandList10* cmd = graphicsContext.CmdList();

        cmd->SetComputeRootSignature(m_pDevice->GetRootSignature().Get());
        cmd->SetComputeRootConstantBufferView(static_cast<uint32>(eRootParam::FrameConstantBuffer),
                                              GraphicsContext::s_frameDataAddr);
        cmd->SetPipelineState(m_pso.Get());

        const PushConstants push{
            .albedoIndex = fgExecuteContext.GetSRVIndex("GBuffer_Albedo"),
            .normalIndex = fgExecuteContext.GetSRVIndex("GBuffer_Normal"),
            .roughnessMetallicIndex = fgExecuteContext.GetSRVIndex("GBuffer_RM"),
            .depthIndex = fgExecuteContext.GetSRVIndex("SceneDepth"),
            .inputReservoirIndex = fgExecuteContext.GetSRVIndex(input),
            .outputReservoirIndex = fgExecuteContext.GetUAVIndex(output),
            .tlasIndex = fgExecuteContext.GetSRVIndex("TLAS"),
        };
        graphicsContext.SetComputePushConstants(push);

        const PassConstants passConstants{
            .neighborCount = neighborCount,
            .radiusPixels = radiusPixels,
        };
        graphicsContext.SetComputePassData(passConstants);

        const uint32 groupCountX = (m_width + ThreadGroupSize - 1) / ThreadGroupSize;
        const uint32 groupCountY = (m_height + ThreadGroupSize - 1) / ThreadGroupSize;
        cmd->Dispatch(groupCountX, groupCountY, 1);
    }
} // namespace Hydrogen
