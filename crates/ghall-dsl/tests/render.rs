use ghall_dsl::compile;
use ghall_dsp::{Engine, Layer, Live, RenderPlan, Transport};
use std::alloc::{GlobalAlloc, Layout, System};
use std::cell::Cell;
const M1: &str = include_str!("../../../examples/m1.ghall");

// Per-thread counter isolates process() from the test harness and parallel tests.
struct CountAlloc;
thread_local! {static COUNT:Cell<Option<usize>>=const {Cell::new(None)};}
fn count() {
    let _ = COUNT.try_with(|c| {
        if let Some(n) = c.get() {
            c.set(Some(n + 1));
        }
    });
}
unsafe impl GlobalAlloc for CountAlloc {
    unsafe fn alloc(&self, l: Layout) -> *mut u8 {
        count();
        unsafe { System.alloc(l) }
    }
    unsafe fn dealloc(&self, p: *mut u8, l: Layout) {
        count();
        unsafe { System.dealloc(p, l) }
    }
}
#[global_allocator]
static ALLOC: CountAlloc = CountAlloc;

fn pcm(plan: &RenderPlan, layer: Layer, n: usize, block: usize) -> Vec<[u32; 2]> {
    let mut engine = Engine::prepare(plan);
    let mut out = vec![[0.; 2]; n];
    COUNT.with(|c| c.set(Some(0)));
    for buf in out.chunks_mut(block) {
        engine.process(layer, buf);
    }
    assert_eq!(
        COUNT.with(|c| c.replace(None)),
        Some(0),
        "allocation or free inside process"
    );
    assert_eq!(engine.counters.non_finite, 0);
    assert_eq!(engine.counters.clipping, 0);
    out.into_iter().map(|f| f.map(f32::to_bits)).collect()
}
fn same(a: &[[u32; 2]], b: &[[u32; 2]]) {
    assert_eq!(a.len(), b.len());
    assert_eq!(
        a.iter().zip(b).position(|(x, y)| x != y),
        None,
        "first differing frame"
    );
}
#[test]
fn realtime_controls_rays_and_audio_do_not_allocate_or_free() {
    let src = format!("{M1}\nkey mid at=2:0 pos=0.5,1.2,1 rot=30,0,0");
    let p = compile(&src).unwrap();
    let rooms = [p.plans[0].room.clone(), p.plans[3].room.clone()];
    let mics: Vec<_> = p.plans[..3].iter().map(|p| p.mic.clone()).collect();
    let score = p.plans[0].performance.clone();
    let mut params = score.instruments[0].params;
    let mut live = Live::prepare(&rooms, &mics, score);
    let mut buf = [[0.; 2]; 128];
    COUNT.with(|c| c.set(Some(0)));
    live.transport(Transport::Play, true);
    for i in 0..36 {
        if i % 6 == 0 {
            assert!(live.select(i / 6 % 2, 1));
            assert!(live.trigger(0, 62, 0.6));
            params.damp += 0.01;
            assert!(live.set_pluck(0, params));
            assert!(live.set_pose(false, 0, [0., 1., -1.], [0.; 3]));
            assert!(live.set_pose(true, 1, [2., 1., 2.], [0.; 3]));
        } else if i % 6 == 3 {
            assert!(live.restore_pose(true, 1));
        }
        live.process(&mut buf);
        assert!(
            live.rays(0)
                .unwrap()
                .iter()
                .flatten()
                .all(|x| x.is_finite())
        );
    }
    let rays = live.rays(0).unwrap();
    assert_eq!(COUNT.with(|c| c.replace(None)), Some(0));
    // Restoring a snapshot re-enters the original automation at the current frame.
    assert!((rays[1][0] - 0.5 * 36.0 * 128.0 / 120000.0).abs() < 1e-9);
    assert_eq!(live.counters.non_finite, 0);
}
#[test]
fn full_score_bit_exact_for_all_blocks_and_no_allocations() {
    let project = compile(M1).unwrap();
    let plan = &project.plans[0];
    let n = plan.performance.frames as usize;
    let expected = pcm(plan, Layer::Final, n, 128);
    assert!(expected.iter().any(|s| s[0] != 0));
    for block in [64, 256, 512] {
        same(&expected, &pcm(plan, Layer::Final, n, block));
    }
}
#[test]
fn visuals_do_not_change_pcm() {
    let p = compile(M1).unwrap();
    let src = M1
        .replace(" visual=golden_hall_v1", "")
        .replace("harp_v1", "other_harp")
        .replace("xy_pair_v1", "new_mic");
    let q = compile(&src).unwrap();
    assert_ne!(p.visuals, q.visuals);
    let a = &p.plans[0];
    let b = &q.plans[0];
    let n = a.performance.frames as usize;
    same(&pcm(a, Layer::Final, n, 128), &pcm(b, Layer::Final, n, 128));
}

#[test]
fn separate_layers_reconstruct_final_and_preserve_xy() {
    let p = compile(M1).unwrap();
    let plan = &p.plans[2];
    let layer = |kind| pcm(plan, kind, 96000, 128);
    let direct = layer(Layer::Direct);
    let early = layer(Layer::Early);
    let late = layer(Layer::Late);
    let mixed = layer(Layer::Final);
    for stem in [&direct, &early, &late] {
        assert!(stem.iter().any(|f| f[0] != 0));
    }
    assert!(direct.iter().all(|f| f[0] == f[1]));
    assert!(mixed.iter().any(|f| f[0] != f[1]));
    for i in 0..mixed.len() {
        for ch in 0..2 {
            let s = f32::from_bits(direct[i][ch])
                + f32::from_bits(early[i][ch])
                + f32::from_bits(late[i][ch]);
            assert_eq!(s.to_bits(), mixed[i][ch]);
        }
    }
}
#[test]
fn dry_signal_is_independent_of_room_mic_and_batch_order() {
    let src = M1
        .replace("hall,studio", "studio,hall")
        .replace("near,mid,far", "far,mid,near");
    let a = compile(M1).unwrap();
    let b = compile(&src).unwrap();
    let reference = pcm(&a.plans[0], Layer::Dry, 480001, 128);
    same(&reference, &pcm(&b.plans[0], Layer::Dry, 480001, 128));
    let other = compile(&src.replace("seed=42", "seed=43")).unwrap();
    assert!(reference[..1000] != pcm(&other.plans[0], Layer::Dry, 1000, 128));
}
#[test]
fn motion_on_both_endpoints_uses_absolute_frames() {
    let src = format!(
        "{M1}\nkey near at=1:531 pos=1,1.2,-0.5 rot=-45,0,0\nkey near at=5:0 pos=0,1.2,-0.5 rot=0,0,0\nkey harp at=2:0 pos=0.25,1.5,-1.5 rot=90,0,0"
    );
    let p = compile(&src).unwrap();
    let plan = &p.plans[0];
    let moving = pcm(plan, Layer::Direct, 126001, 64);
    same(&moving, &pcm(plan, Layer::Direct, 126001, 511));
    let fixed = compile(M1).unwrap();
    assert!(moving != pcm(&fixed.plans[0], Layer::Direct, 126001, 128));
}
#[test]
fn output_guard_reports_pre_limit_values() {
    let p = compile(&M1.replace("gain_db=-12", "gain_db=6")).unwrap();
    let plan = &p.plans[0];
    let mut out = vec![[0.; 2]; 4000];
    let mut engine = Engine::prepare(plan);
    engine.process(Layer::Dry, &mut out);
    assert!(engine.counters.clipping > 0);
    assert!(out.iter().flatten().all(|s| s.abs() <= 1.));
    let mut raw = Engine::prepare(plan);
    raw.process_raw(Layer::Dry, &mut out);
    assert!(out.iter().flatten().any(|s| s.abs() > 1.));
    let mut corrupt = plan.clone();
    corrupt.room.faces[2].absorption = [f64::NAN; 3];
    let mut invalid = Engine::prepare(&corrupt);
    invalid.process(Layer::Early, &mut out);
    assert!(invalid.counters.non_finite > 0);
    assert!(out.iter().flatten().all(|s| s.is_finite()));
}
