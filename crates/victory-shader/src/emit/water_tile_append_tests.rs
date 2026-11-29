use super::host::{Dispatch, Host, Root, Stride, View};
use super::{set_host_max_wave, set_view_heap_limit, translate, with_program};
use std::collections::BTreeSet;
use windows::Win32::Graphics::Dxgi::Common::{DXGI_FORMAT_R32_FLOAT, DXGI_FORMAT_R32_UINT};

#[test]
#[ignore = "requires TRANSMISSION_TILE_FIXTURE and a wave32 D3D12 adapter"]
fn both_tile_lists_match_their_input_masks() {
    set_host_max_wave(32);
    set_view_heap_limit(999_999);
    let input = std::fs::read(std::env::var_os("TRANSMISSION_TILE_FIXTURE").unwrap()).unwrap();
    let shader = with_program("1aa247ed3653b616", || translate(&input)).unwrap();
    // Compare against the unmodified native program via the public IR emission path.
    let container = crate::Container::parse(&input).unwrap();
    let part = container
        .part(crate::FourCC::DXIL)
        .or(container.part(crate::FourCC::ACCC))
        .unwrap();
    let native = crate::native_programs(part.data)
        .unwrap()
        .into_iter()
        .find(|n| n.stage == crate::HwStage::Cs)
        .unwrap();
    let ir = crate::spill::build(&native).unwrap();
    let st = crate::structure::structure(&ir).unwrap();
    let res = crate::resource::track(&ir, &native.layout, native.stage, Some(&st)).unwrap();
    let io = crate::io::raise(&ir, &native).unwrap();
    let stock = with_program("1aa247ed3653b616", || {
        super::emit(&container, &native, &ir, &st, &io, &res)
    })
    .unwrap();
    let per_lane = std::env::var_os("VICTORY_TRANSMISSION_LANE_APPEND").is_some_and(|v| v == "1");
    assert_eq!(
        shader.dxil != stock.dxil,
        per_lane,
        "only the alternative should change the stock DXIL"
    );
    let host = Host::new(false).unwrap();
    let (root, pipeline) = host.compute_pipeline(&shader).unwrap();
    let (width, height) = (32u32, 16u32);
    let count = width * height;
    let mut constants = vec![0; shader.user_data_dwords() as usize];
    constants[5] = 64 * 32;
    let zeros = vec![0; 8192];
    let sentinel = vec![u32::MAX; count as usize];
    let texture = vec![[0.; 4]; count as usize];

    // One cluster per tile, one depth slice. Each cluster has a mask and 12 light words.
    let mut grid = vec![0; 327];
    grid[324..327].copy_from_slice(&[height, 1, 1]);
    let mut scene = [0; 19];
    scene[17..19].fill(1f32.to_bits());
    let mut params = [0; 64];
    params[6..8].fill((1f32 / 8.).to_bits());
    params[36..38].copy_from_slice(&[width / 8, height / 4]);
    params[47] = count;
    for layout in 0..6 {
        let words: Vec<u32> = (0..count / 32)
            .map(|i| match layout {
                0 => 0,
                1 => u32::MAX,
                2 => 0x55555555,
                3 => 0x24000005u32.rotate_left((i * 7) % 32),
                4 if i % 2 == 0 => 0x77777777,
                4 => 0x22222222,
                _ => 0x40404040,
            })
            .collect();
        let mask: Vec<_> = words
            .iter()
            .map(|&v| [f32::from_bits(v), 0., 0., 0.])
            .collect();
        let mut lights = vec![0; (count * 13 * 4) as usize];
        let mut expected = [BTreeSet::new(), BTreeSet::new()];
        for y in 0..height {
            for x in 0..width {
                let local = layout >= 2 && (x + 2 * y).is_multiple_of(3);
                if local {
                    let base = ((x * height + y) * 13 * 4) as usize;
                    lights[base] = 1;
                    lights[base + 4] = 1;
                }
                let word = words[(y / 4 * (width / 8) + x / 8) as usize];
                if word & (1 << (8 * (y % 4) + x % 8)) != 0 {
                    expected[usize::from(local)].insert(((y * 8) << 16) | (x * 8));
                }
            }
        }
        let mut views: Vec<_> = (0..71).map(|_| View::Cbv(&zeros[..64])).collect();
        views[6] = View::Buffer {
            data: &zeros,
            stride: Stride::Format(DXGI_FORMAT_R32_UINT, 4),
        };
        views[15] = View::Buffer {
            data: &grid,
            stride: Stride::Raw,
        };
        views[22] = View::Buffer {
            data: &lights,
            stride: Stride::Typed,
        };
        views[45] = View::Texture(width, height, &texture);
        views[64] = View::Buffer {
            data: &scene,
            stride: Stride::Raw,
        };
        views[65] = View::Texture(width / 8, height / 4, &mask);
        views[66] = View::Texture(width, height, &texture);
        views[67] = View::RawUav(16);
        views[68] = View::TypedUav {
            data: &sentinel,
            format: DXGI_FORMAT_R32_FLOAT,
            elem_bytes: 4,
        };
        views[69] = View::UintTextureUav(width / 8, height / 4);
        views[70] = View::Cbv(&params);
        let output = host
            .dispatch(
                &root,
                &pipeline,
                &Dispatch {
                    roots: vec![(0, Root::Constants(constants.clone()))],
                    views: &views,
                    samplers: &[],
                    groups: [width / 8, height / 8, 1],
                },
            )
            .unwrap();
        let (front, back) = (output[0][0] as usize, output[0][8] as usize);
        eprintln!(
            "layout {layout}: counts {front}/{back}, expected {}/{}",
            expected[0].len(),
            expected[1].len()
        );
        assert_eq!([front, back], [expected[0].len(), expected[1].len()]);
        let table = &output[1];
        assert_eq!(
            table[..front].iter().copied().collect::<BTreeSet<_>>(),
            expected[0]
        );
        assert_eq!(
            table[table.len() - back..]
                .iter()
                .copied()
                .collect::<BTreeSet<_>>(),
            expected[1]
        );
        assert!(
            table[front..table.len() - back]
                .iter()
                .all(|&v| v == u32::MAX)
        );
    }
}
