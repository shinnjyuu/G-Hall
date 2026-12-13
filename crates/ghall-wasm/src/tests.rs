use super::*;
use ghall_dsp::{Engine, Layer};
const M1: &str = include_str!("../../../examples/m1.ghall");

#[test]
fn batch_limit_points_to_the_declaration_before_plan_expansion() {
    let Err(d) = ghall_dsl::compile_with_plan_limit(M1, 5) else {
        panic!("accepted six plans");
    };
    assert_eq!(d.code, "E_RANGE");
    assert_eq!(&M1[d.span.start_byte..d.span.end_byte], "hall,studio");
    assert_eq!(
        ghall_dsl::compile_with_plan_limit(M1, 6)
            .unwrap()
            .plans
            .len(),
        6
    );
}

#[test]
fn ghp1_roundtrip_and_invalid_input() {
    let p = ghall_dsl::compile(&format!("{M1}\nkey near at=1:33 pos=1,1,-1 rot=5,4,3")).unwrap();
    let mut original = Engine::prepare(&p.plans[0]);
    let bytes = Bank::from_project(p).encode();
    assert_eq!(&bytes[..4], b"GHP1");
    let bank = Bank::decode(&bytes).unwrap();
    assert_eq!(bytes, bank.encode());
    assert_eq!(
        (bank.rooms.len(), bank.mics.len(), bank.score.events.len()),
        (2, 3, 44)
    );
    let mut engine = Live::prepare(&bank.rooms, &bank.mics, bank.score);
    engine.transport(Transport::Play, false);
    for _ in 0..128 {
        let mut a = [[0.; 2]; 128];
        let mut b = a;
        original.process(Layer::Final, &mut a);
        engine.process(&mut b);
        assert_eq!(a, b);
    }
    for i in [0, 4, 8, 12, 32, 36, 40, 44] {
        let mut bad = bytes.clone();
        bad[i] = 255;
        assert!(Bank::decode(&bad).is_none());
    }
    for i in 0..bytes.len() {
        assert!(Bank::decode(&bytes[..i]).is_none());
    }
}

#[test]
fn manual_pose_rays_switch_and_transport() {
    let b = Bank::from_project(ghall_dsl::compile(M1).unwrap());
    let mut l = Live::prepare(&b.rooms, &b.mics, b.score);
    let mut out = [[0.; 2]; 512];
    assert!(l.trigger(0, 69, 0.7));
    let t = l.process(&mut out);
    assert_eq!(t.frame, 0);
    assert!(t.energy[0] > 0. && t.peak[0] > 0.);
    l.transport(Transport::Play, true);
    for _ in 0..4 {
        l.process(&mut out);
    }
    let prev = out[511];
    assert!(l.select(1, 2));
    assert!(l.set_pose(false, 0, [2., 1., 1.], [45., 0., 0.]));
    let t = l.process(&mut out);
    assert_eq!(t.frame, 2560);
    assert!((prev[0] - out[0][0]).abs() < 0.2);
    let rays = l.rays(0).unwrap();
    assert_eq!(rays[0], [2., 1., 1.]);
    assert_eq!(rays[1], [0., 1.2, 2.5]);
    for (i, v) in [-3., 3., 0., 3.5, -4., 4.].into_iter().enumerate() {
        assert!((rays[i + 2][i / 2] - v).abs() < 1e-9);
    }
    l.transport(Transport::Pause, false);
    assert_eq!(l.process(&mut out).frame, t.frame);
    l.transport(Transport::Restart, true);
    assert_eq!(l.process(&mut out).frame, 512);
    assert!(!l.select(3, 2));
    assert!(!l.trigger(0, 0, 1.));
}

#[test]
fn first_attack_uses_preselected_room_mic_and_dragged_position() {
    let p = ghall_dsl::compile(M1).unwrap();
    let mut far = p.plans[5].clone();
    far.mic.keys[0].pos[0] = 1.5;
    let mut reference = Engine::prepare(&far);
    let b = Bank::from_project(p);
    let mut live = Live::prepare(&b.rooms, &b.mics, b.score);
    let mut a = [[0.; 2]; 2048];
    let mut b = a;
    live.process(&mut a);
    assert!(live.select(1, 2));
    assert!(live.set_pose(true, 2, far.mic.keys[0].pos, far.mic.keys[0].rot));
    live.transport(Transport::Play, false);
    live.process(&mut a);
    reference.process(Layer::Final, &mut b);
    assert!(b.iter().any(|x| x[0] != 0.));
    assert_eq!(a, b);
}

#[test]
fn changing_room_and_mic_crossfades_the_same_performance_for_25_ms() {
    let p = ghall_dsl::compile(M1).unwrap();
    let mut near = Engine::prepare(&p.plans[0]);
    let mut far = Engine::prepare(&p.plans[5]);
    let b = Bank::from_project(p);
    let mut live = Live::prepare(&b.rooms, &b.mics, b.score);
    live.transport(Transport::Play, false);
    let mut buf = [[0.; 2]; 8192];
    near.process(Layer::Final, &mut buf);
    far.process(Layer::Final, &mut buf);
    live.process(&mut buf);
    assert!(live.select(1, 2));
    let mut a = [[0.; 2]; 1500];
    let mut b = a;
    near.process(Layer::Final, &mut a);
    far.process(Layer::Final, &mut b);
    live.process(&mut buf[..1500]);
    assert_ne!(a, b);
    for i in 0..1500 {
        let t = ((i + 1) as f32 / 1200.).min(1.);
        for ch in 0..2 {
            let mix = a[i][ch] * (1. - t) + b[i][ch] * t;
            assert!((buf[i][ch] - mix).abs() < 1e-5);
        }
    }
    assert_eq!(buf[1200..1500], b[1200..]);
}

#[test]
fn camera_is_room_local_and_does_not_replace_any_preset() {
    let mut h = Host::new();
    h.input[..M1.len()].copy_from_slice(M1.as_bytes());
    assert!(h.compile(M1.len()) > 0);
    let original = h.output.clone();
    let new = M1.replace("golden_hall_v1", "other_finish");
    h.input[..new.len()].copy_from_slice(new.as_bytes());
    h.compile(new.len());
    assert_eq!(original, h.output);
    assert!(
        std::str::from_utf8(&h.visuals)
            .unwrap()
            .contains("hall other_finish")
    );
    assert!(h.prepare(0));
    let l = h.live.as_mut().unwrap();
    let before = l.rays(0).unwrap();
    let rear = [-3., 6., 18.];
    assert!(l.listen_in_room(0, h.camera, rear, [12., -8., 0.]));
    assert_eq!(l.rays(0).unwrap()[1], rear);
    assert!(!l.listen_in_room(1, h.camera, rear, [0.; 3]));
    assert!(!l.listen_in_room(0, h.camera, [f64::NAN; 3], [0.; 3]));
    assert!(l.select(0, 0));
    assert_eq!(before, l.rays(0).unwrap());
}
