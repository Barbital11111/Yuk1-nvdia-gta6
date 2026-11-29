use super::*;

/// The split record sets only the group X origin, then issues its dispatch.
pub(super) fn signature(
    root: &ID3D12RootSignature,
    param: u32,
    word: u32,
) -> Option<ID3D12CommandSignature> {
    let args = [
        D3D12_INDIRECT_ARGUMENT_DESC {
            Type: D3D12_INDIRECT_ARGUMENT_TYPE_CONSTANT,
            Anonymous: D3D12_INDIRECT_ARGUMENT_DESC_0 {
                Constant: D3D12_INDIRECT_ARGUMENT_DESC_0_1 {
                    RootParameterIndex: param,
                    DestOffsetIn32BitValues: word,
                    Num32BitValuesToSet: 1,
                },
            },
        },
        D3D12_INDIRECT_ARGUMENT_DESC {
            Type: D3D12_INDIRECT_ARGUMENT_TYPE_DISPATCH,
            ..Default::default()
        },
    ];
    let desc = D3D12_COMMAND_SIGNATURE_DESC {
        ByteStride: 16,
        NumArgumentDescs: 2,
        pArgumentDescs: args.as_ptr(),
        NodeMask: 0,
    };
    let mut sig = None;
    unsafe {
        crate::host::host()?
            .device
            .CreateCommandSignature(&desc, root, &mut sig)
    }
    .map_err(|e| tracing::warn!(%e,"wide indirect command signature unavailable"))
    .ok()?;
    sig
}

/// The first dword is the count; each following record sets the origin then dispatches.
pub(super) fn execute(list: &HostList, sig: &ID3D12CommandSignature, bounded: &ID3D12Resource) {
    unsafe {
        list.list
            .ExecuteIndirect(sig, crate::indirect::X_CHUNKS, bounded, 4, bounded, 0);
    }
}

#[cfg(test)]
mod wide_dispatch_tests {
    use super::*;
    use windows::core::s;

    #[test]
    fn wide_dispatch_records_visit_each_logical_group_once() {
        let host = crate::host::host().expect("D3D12 test device");
        let shader = crate::host::compile(
            r#"
            cbuffer Origin:register(b0){uint origin;};
            RWByteAddressBuffer visits:register(u0);
            [RootSignature("RootConstants(num32BitConstants=1,b0), UAV(u0)")]
            [numthreads(1,1,1)]
            void main(uint3 g:SV_GroupID) { uint was; visits.InterlockedAdd((origin+g.x)*4,1,was); }
        "#,
            s!("main"),
            s!("cs_5_1"),
        )
        .unwrap();
        unsafe {
            let root: ID3D12RootSignature = host.device.CreateRootSignature(0, &shader).unwrap();
            let sig = signature(&root, 0, 0).unwrap();
            let pipeline: ID3D12PipelineState = host
                .device
                .CreateComputePipelineState(&D3D12_COMPUTE_PIPELINE_STATE_DESC {
                    pRootSignature: std::mem::transmute_copy(&root),
                    CS: D3D12_SHADER_BYTECODE {
                        pShaderBytecode: shader.as_ptr().cast(),
                        BytecodeLength: shader.len(),
                    },
                    ..Default::default()
                })
                .unwrap();
            for groups in [0u32, 65535, 65536, 102496, 131073] {
                let list = host.new_list().unwrap();
                let (args, data) = host.upload_buffer(12).unwrap();
                std::ptr::copy_nonoverlapping([groups, 1, 1].as_ptr(), data.cast::<u32>(), 3);
                let out = host.uav_buffer((u64::from(groups) + 1) * 4).unwrap();
                let back = host.read_back_buffer((u64::from(groups) + 1) * 4).unwrap();
                let bounded = crate::indirect::bound_wide(&list, (&args, 0)).unwrap();
                list.list.SetComputeRootSignature(&root);
                list.list.SetPipelineState(&pipeline);
                list.list
                    .SetComputeRootUnorderedAccessView(1, out.GetGPUVirtualAddress());
                execute(&list, &sig, &bounded);
                list.list.ResourceBarrier(&[crate::host::transition(
                    &out,
                    D3D12_RESOURCE_STATE_UNORDERED_ACCESS,
                    D3D12_RESOURCE_STATE_COPY_SOURCE,
                )]);
                list.list
                    .CopyBufferRegion(&back, 0, &out, 0, (u64::from(groups) + 1) * 4);
                list.close();
                host.execute_sync_internal(&list);
                let mut ptr = std::ptr::null_mut();
                back.Map(0, None, Some(&mut ptr)).unwrap();
                let words = std::slice::from_raw_parts(ptr.cast::<u32>(), groups as usize + 1);
                let count = words[..groups as usize].iter().filter(|&&v| v == 1).count();
                assert_eq!(count, groups as usize, "{groups} groups");
                assert_eq!(words[groups as usize], 0, "first unrequested group");
                back.Unmap(0, None);
            }
        }
    }
}
