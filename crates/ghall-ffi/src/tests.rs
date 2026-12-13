use super::*;
use ghall_dsp::{Engine, Layer};
use std::{
    alloc::{GlobalAlloc, Layout, System},
    cell::Cell,
};
const PROJECT: &str = include_str!("../../../examples/m1.ghall");
const RECITAL: &str = include_str!("../../../examples/recital.ghall");
const STUDIO: &str = include_str!("../../../examples/control_room.ghall");

struct Count;
thread_local! {static CALLS: Cell<Option<u32>> = const {Cell::new(None)};}
fn record() {
    let _ = CALLS.try_with(|c| c.set(c.get().map(|n| n + 1)));
}
unsafe impl GlobalAlloc for Count {
    unsafe fn alloc(&self, l: Layout) -> *mut u8 {
        record();
        unsafe { System.alloc(l) }
    }
    unsafe fn dealloc(&self, p: *mut u8, l: Layout) {
        record();
        unsafe { System.dealloc(p, l) }
    }
}
#[global_allocator]
static ALLOC: Count = Count;

struct Test(*mut Handle);
impl Drop for Test {
    fn drop(&mut self) {
        unsafe { gh_destroy(self.0) }
    }
}
impl Test {
    fn new(s: &str, rate: u32) -> Self {
        let h = Self(gh_create());
        assert_eq!(
            unsafe { gh_prepare(h.0, s.as_ptr(), s.len() as u32, rate) },
            1
        );
        h
    }
    fn send(&self, c: Command) -> bool {
        unsafe { gh_enqueue(self.0, &c) != 0 }
    }
    fn ctl(&self, kind: u32, index: u32, value: u32) {
        assert!(self.send(Command {
            kind,
            index,
            value,
            ..Command::default()
        }))
    }
    fn render(&self, b: &mut [[f32; 2]]) {
        let n = b.len() as u32;
        assert_eq!(unsafe { gh_mix(self.0, b.as_mut_ptr(), n) }, n);
    }
    fn meter(&self) -> Meter {
        let mut m = Meter::default();
        assert_eq!(unsafe { gh_read_meter(self.0, &mut m) }, 1);
        m
    }
}

#[test]
fn abi_and_failed_prepare_are_transactional() {
    assert_eq!(gh_abi_version(), 1);
    assert_eq!(
        (size_of::<Command>(), size_of::<Meter>(), size_of::<Item>()),
        (64, 112, 120)
    );
    let mut b = [[f32::NAN; 2]; 7];
    let h = Test(gh_create());
    unsafe {
        assert_eq!(gh_mix(h.0, b.as_mut_ptr(), 7), 0);
        assert_eq!(b, [[0.; 2]; 7]);
        assert_eq!(
            gh_prepare(h.0, RECITAL.as_ptr(), RECITAL.len() as u32, 48000),
            1
        );
        assert_eq!(gh_prepare(h.0, b"ghall 2".as_ptr(), 7, 48000), 0);
        assert!(
            std::ffi::CStr::from_ptr(gh_error(h.0))
                .to_str()
                .unwrap()
                .contains("E_VERSION")
        );
        let mut item = std::mem::MaybeUninit::<Item>::uninit();
        assert_eq!(gh_item(h.0, 0, 0, item.as_mut_ptr()), 1);
        assert_eq!(item.assume_init().visual, label("golden_hall_v1"));
        assert_eq!(gh_prepare(h.0, STUDIO.as_ptr(), STUDIO.len() as u32, 0), 0);
        assert_eq!(
            gh_prepare(h.0, STUDIO.as_ptr(), STUDIO.len() as u32, 44100),
            1
        );
        assert_eq!(gh_item(h.0, 0, 0, item.as_mut_ptr()), 1);
        assert_eq!(item.assume_init().visual, label("pro_studio_v1"));
        gh_destroy(std::ptr::null_mut());
    }
}

#[test]
fn arbitrary_blocks_equal_cli_limited_pcm_even_on_overload() {
    for text in [
        RECITAL,
        STUDIO,
        &PROJECT.replace("gain_db=-12", "gain_db=6"),
    ] {
        let p = ghall_dsl::compile(text).unwrap();
        let mut cli = Engine::prepare(&p.plans[0]);
        let h = Test::new(text, p.clock.rate);
        h.ctl(0, 1, 0);
        let mut expected = vec![[0.; 2]; 36001];
        for part in expected.chunks_mut(512) {
            cli.process(Layer::Final, part);
        }
        let mut actual = vec![[0.; 2]; expected.len()];
        let mut offset = 0;
        for len in [1, 127, 128, 3, 257, 4097, 511].into_iter().cycle() {
            let end = (offset + len).min(actual.len());
            h.render(&mut actual[offset..end]);
            offset = end;
            if offset == actual.len() {
                break;
            }
        }
        for (a, b) in expected.iter().zip(&actual) {
            assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
        }
        assert_eq!(h.meter().clipped, cli.counters.clipping);
        assert!(h.meter().peak[0] > 0.);
        if text.contains("gain_db=6") {
            assert!(h.meter().clipped > 0);
        }
    }
}

#[test]
fn no_audio_allocations_including_resampling_and_controls() {
    for rate in [44100, 48000, 96000] {
        let h = Test::new(PROJECT, rate);
        let mut b = [[0.; 2]; 257];
        CALLS.with(|c| c.set(Some(0)));
        h.ctl(0, 1, 1);
        for i in 0..32 {
            h.ctl(1, i % 2, i % 3);
            assert!(h.send(Command {
                kind: 2,
                pos: [0., 1.6, 2.],
                rot: [i as f64, 0., 0.],
                ..Command::default()
            }));
            assert!(h.send(Command {
                kind: 3,
                pos: [0.5, 1.2, -1.],
                ..Command::default()
            }));
            h.render(&mut b);
            assert_eq!(h.meter().non_finite, 0);
        }
        assert_eq!(CALLS.with(|c| c.replace(None)), Some(0));
    }
}

#[test]
fn converter_has_exact_clock_and_is_partition_invariant() {
    for (source, output) in [
        (48000, 44100),
        (44100, 48000),
        (48000, 96000),
        (48000, 8000),
    ] {
        let s = STUDIO.replace("48000", &source.to_string());
        let mut a = vec![[0.; 2]; output as usize / 4];
        let mut b = a.clone();
        for (buf, block) in [(&mut a, 127), (&mut b, 2049)] {
            let h = Test::new(&s, output);
            h.ctl(0, 1, 0);
            for part in buf.chunks_mut(block) {
                h.render(part);
            }
            let m = h.meter();
            assert_eq!(m.frame, source / 4);
            assert_eq!(m.elapsed, m.frame);
            assert_eq!(m.non_finite + m.clipped, 0);
            assert!(m.peak[0] > 0.);
        }
        assert_eq!(a, b);
    }
}

#[test]
fn follow_does_not_overwrite_presets_and_transport_pauses_clock() {
    let h = Test::new(PROJECT, 48000);
    let mut b = [[0.; 2]; 128];
    h.ctl(0, 2, 1);
    let camera = Command {
        kind: 2,
        pos: [-3., 6., 18.],
        rot: [12., 1., 0.],
        ..Command::default()
    };
    assert!(!h.send(Command { index: 1, ..camera }));
    assert!(!h.send(Command {
        pos: [0., f64::NAN, 0.],
        ..camera
    }));
    assert!(h.send(camera));
    h.render(&mut b);
    assert_eq!(h.meter().listener, camera.pos);
    assert_eq!(h.meter().rotation, camera.rot);
    h.ctl(1, 1, 2);
    h.ctl(0, 0, 1);
    h.render(&mut b);
    assert_eq!(
        (h.meter().room, h.meter().mic, h.meter().frame),
        (1, 2, 128)
    );
    assert_eq!(h.meter().listener, [0., 1.2, 2.5]);
    assert!(h.send(Command {
        kind: 4,
        index: 2,
        pos: [0., 1.4, 2.1],
        ..Command::default()
    }));
    h.render(&mut b);
    assert_eq!(h.meter().listener, [0., 1.4, 2.1]);
}

#[test]
fn full_queue_is_bounded_and_recovers() {
    let h = Test::new(RECITAL, 48000);
    for _ in 0..127 {
        h.ctl(0, 1, 1);
    }
    assert!(!h.send(Command::default()));
    h.render(&mut [[0.; 2]; 1]);
    assert_eq!(h.meter().playing, 1);
    h.ctl(0, 0, 0);
    h.render(&mut [[0.; 2]; 1]);
    assert_eq!(h.meter().playing, 0);
}

#[test]
fn control_and_mixer_can_run_concurrently() {
    let h = Test::new(STUDIO, 48000);
    h.ctl(0, 1, 1);
    let raw = h.0 as usize;
    std::thread::scope(|scope| {
        let t = scope.spawn(move || {
            for _ in 0..300 {
                let mut b = [[0.; 2]; 128];
                assert_eq!(
                    unsafe { gh_mix(raw as *const Handle, b.as_mut_ptr(), 128) },
                    128
                );
            }
        });
        let mut prev = 0;
        while !t.is_finished() {
            let m = h.meter();
            assert!(m.frame >= prev);
            prev = m.frame;
            if m.mic == -1 {
                assert_eq!(m.listener[0], -m.listener[2]);
            }
            let x = (prev % 50) as f64 * 0.02;
            h.send(Command {
                kind: 2,
                pos: [x, 1.5, -x],
                ..Command::default()
            });
            std::thread::yield_now();
        }
    });
    assert_eq!(h.meter().frame, 38400);
}

#[test]
fn live_switch_is_continuous_allocation_free_and_does_not_seek() {
    let h = Test::new(RECITAL, 48000);
    assert!(!h.send(Command {
        kind: 5,
        index: 2,
        ..Command::default()
    }));
    let mut buf = [[0.; 2]; 128];
    h.ctl(0, 1, 1);
    let mut prev = 0_f32;
    let mut max_step = 0_f32;
    CALLS.with(|c| c.set(Some(0)));
    for block in 0..900 {
        let mode = u32::from(block % 120 < 60);
        if block % 60 == 0 {
            h.ctl(5, mode, 0);
        }
        h.render(&mut buf);
        assert_eq!(unsafe { gh_mode(h.0) }, mode);
        assert_eq!(h.meter().elapsed, (block + 1) * 128);
        for sample in buf {
            max_step = max_step.max((prev - sample[0]).abs());
            prev = sample[0];
        }
        if block > 8 {
            assert!(buf.iter().any(|x| x[0] != 0. && x[1] != 0.));
        }
    }
    assert_eq!(CALLS.with(|c| c.replace(None)), Some(0));
    assert!(max_step < 0.15, "discontinuity {max_step}");
    assert_eq!(h.meter().non_finite + h.meter().clipped, 0);
}

#[test]
fn zero_tail_loop_keeps_both_plans_on_the_wrapped_sample_clock() {
    let text = RECITAL
        .replace("tail_ms=4000", "tail_ms=0")
        .replace("bpm=96", "bpm=300");
    let h = Test::new(&text, 48000);
    let period = 48000 * 60 * 16 / 300;
    let mut loop_and_pickup = vec![[0.; 2]; period + 129];
    h.ctl(0, 1, 1);
    h.render(&mut loop_and_pickup);
    let m = h.meter();
    assert_eq!(
        (m.frame, m.elapsed, m.playing),
        (129, period as u64 + 129, 1)
    );
    h.ctl(5, 0, 0);
    h.ctl(0, 1, 0);
    h.render(&mut loop_and_pickup[..2048]);
    assert_eq!(h.meter().frame, 129 + 2048);
    assert_eq!(unsafe { gh_mode(h.0) }, 0);
}

#[test]
fn sixteen_instruments_and_sixty_four_voices_render_without_heap_activity() {
    use std::fmt::Write;
    let mut score = String::from(
        "ghall 1
audio rate=48000 seed=36 tail_ms=0
score bpm=92 meter=4/4 bars=1
mat wood abs=0.12,0.18,0.28 scatter=0.15
room hall size=19.1,17.75,48.9 wall=wood floor=wood ceiling=wood
mic mid model=xy pos=0,1,1 rot=0,0,0
",
    );
    for i in 0..16 {
        let model = [
            "pluck pick=0.21 damp=0.2 decay_s=2",
            "bowed",
            "flute",
            "bell",
        ][i % 4];
        writeln!(
            score,
            "inst s{i} model={model} pos={},1,-5 rot=0,0,0 gain_db=-48",
            i as i32 - 8
        )
        .unwrap();
        writeln!(
            score,
            "voice v{i} inst=s{i} vel=0.9\nbar v{i} 1 | [C4,E4,G4,A4]:w |"
        )
        .unwrap();
    }
    score.push_str("batch rooms=hall mics=mid\n");
    let p = ghall_dsl::compile(&score).unwrap();
    let mut engine = Engine::prepare(&p.plans[0]);
    let h = Test::new(&score, 48000);
    h.ctl(0, 1, 1);
    let mut b = [[0.; 2]; 128];
    let mut reference = b;
    CALLS.with(|c| c.set(Some(0)));
    for i in 0..128 {
        if i == 96 {
            h.ctl(5, 1, 0);
        }
        h.render(&mut b);
        engine.process(Layer::Final, &mut reference);
        if i < 96 {
            assert_eq!(b, reference);
        }
    }
    assert_eq!(CALLS.with(|c| c.replace(None)), Some(0));
    assert_eq!(engine.counters.stolen, 0);
    assert_eq!(h.meter().non_finite + h.meter().clipped, 0);
    assert!(h.meter().peak[0] > 0.00001);
}

#[test]
fn orchestra_exposes_acoustic_models_even_when_visuals_change() {
    let text = include_str!("../../../examples/abyssal_chimes.ghall");
    let a = Test::new(text, 48000);
    let b = Test::new(
        &text
            .replace("tubular_bells_v1", "other")
            .replace("concert_cello_v1", "other"),
        48000,
    );
    for h in [&a, &b] {
        for (i, expected) in [(0, "pluck"), (2, "bell"), (4, "bowed"), (12, "flute")] {
            let name = unsafe { gh_model(h.0, i) };
            assert!(!name.is_null());
            assert_eq!(
                unsafe { std::ffi::CStr::from_ptr(name) }.to_bytes(),
                expected.as_bytes()
            );
        }
        assert!(unsafe { gh_model(h.0, 14) }.is_null());
        h.ctl(0, 1, 1);
    }
    let mut x = [[0.; 2]; 128];
    let mut y = x;
    CALLS.with(|c| c.set(Some(0)));
    for _ in 0..256 {
        a.render(&mut x);
        b.render(&mut y);
        assert_eq!(x, y);
    }
    assert_eq!(CALLS.with(|c| c.replace(None)), Some(0));
    assert!(a.meter().peak[0] > 0.);
}

#[test]
fn podium_and_mallets_do_not_allocate_or_change_audio() {
    let src = "ghall 1
audio rate=48000 seed=37 tail_ms=0
score bpm=120 meter=4/4 bars=1
mat oak abs=0.3,0.2,0.1 scatter=0.1
room hall size=16,8,20 wall=oak floor=oak ceiling=oak
inst gong model=gamelan pos=-2,1,-5 rot=0,0,0 gain_db=-15 ombak_hz=6
inst bass model=jegog pos=2,1,-5 rot=0,0,0 gain_db=-10
mic mid model=xy pos=0,1,0 rot=0,0,0
voice a inst=gong vel=0.8
voice b inst=bass vel=0.9
bar a 1 | A4:e E4:e D5:q A4:h |
bar b 1 | D2:h A1:h |
batch rooms=hall mics=mid";
    for mode in ["lab", "live"] {
        let score = format!("{src}\nperformance mode={mode}");
        let a = Test::new(&score, 48000);
        let b = Test::new(
            &format!("{score}\nconductor guide pos=0,0,-3 rot=180,0,0 visual=maestro"),
            48000,
        );
        let mut item = std::mem::MaybeUninit::uninit();
        unsafe {
            assert_eq!(gh_item(a.0, 3, 0, item.as_mut_ptr()), 0);
            assert_eq!(gh_item(b.0, 3, 0, item.as_mut_ptr()), 1);
            assert_eq!(item.assume_init().pos, [0., 0., -3.]);
        }
        a.ctl(0, 1, 1);
        b.ctl(0, 1, 1);
        let mut x = [[0.; 2]; 128];
        let mut y = x;
        CALLS.with(|c| c.set(Some(0)));
        for _ in 0..760 {
            a.render(&mut x);
            b.render(&mut y);
            assert!(
                x.iter()
                    .flatten()
                    .zip(y.iter().flatten())
                    .all(|(l, r)| l.to_bits() == r.to_bits())
            );
        }
        assert_eq!(CALLS.with(|c| c.replace(None)), Some(0));
        assert_eq!(b.meter().non_finite + b.meter().clipped, 0);
        assert!(b.meter().peak[0] > 0.0001);
    }
}

#[test]
fn ritual_drums_and_gongs_are_audible_and_heap_free() {
    let project = include_str!("../../../examples/neo_gamelan_ritual.ghall");
    for model in ["taiko", "gong"] {
        let score = format!(
            "ghall 1
audio rate=48000 seed=182 tail_ms=800
score bpm=120 meter=4/4 bars=1
performance mode=live
mat oak abs=0.3,0.2,0.1 scatter=0.1
room hall size=16,8,20 wall=oak floor=oak ceiling=oak
inst solo model={model} pos=-2,1,-5 rot=0,0,0 gain_db=-15
mic mid model=xy pos=0,1,0 rot=0,0,0
voice line inst=solo vel=0.8
bar line 1 | A1:e D2:e F2:q D2:h |
batch rooms=hall mics=mid"
        );
        let h = Test::new(&score, 48000);
        let name = unsafe { gh_model(h.0, 0) };
        assert!(!name.is_null());
        assert_eq!(
            unsafe { std::ffi::CStr::from_ptr(name) }.to_bytes(),
            model.as_bytes()
        );
        h.ctl(0, 1, 1);
        let mut block = [[0.; 2]; 128];
        let mut peak = 0f32;
        CALLS.with(|c| c.set(Some(0)));
        for _ in 0..880 {
            h.render(&mut block);
            for &x in block.iter().flatten() {
                peak = peak.max(x.abs());
            }
        }
        assert_eq!(CALLS.with(|c| c.replace(None)), Some(0));
        assert!(peak > 0.01);
        assert_eq!(h.meter().non_finite + h.meter().clipped, 0);
    }
    let h = Test::new(project, 48000);
    for (i, expected) in [(9, "taiko"), (11, "taiko"), (12, "gong"), (13, "gong")] {
        let ptr = unsafe { gh_model(h.0, i) };
        assert!(!ptr.is_null());
        assert_eq!(
            unsafe { std::ffi::CStr::from_ptr(ptr) }.to_bytes(),
            expected.as_bytes()
        );
    }
}
