use ghall_dsp::*;

const RATE: u32 = 48000;
fn room() -> Room {
    Room {
        id: "test".into(),
        size: [8., 4., 10.],
        faces: [Material {
            absorption: [1.; 3],
            scatter: 0.,
        }; 6],
    }
}
fn pose(pos: Vec3) -> Key {
    Key {
        pos,
        frame: 0,
        rot: [0.; 3],
    }
}
fn impulse(r: &Room, src: Vec3, recv: Vec3, pattern: Pattern, yaw: f64) -> Vec<Field> {
    let mut k = pose(recv);
    k.rot[0] = yaw;
    let mic = Mic {
        id: "probe".into(),
        pattern,
        keys: vec![k],
    };
    let mut space = Spatializer::prepare(RATE, r, &mic, [[pose(src)].as_slice()]);
    (0..3000)
        .map(|i| space.step(&[if i == 0 { 1. } else { 0. }]))
        .collect()
}
#[test]
fn first_order_floor_image_and_scattering() {
    let mut r = room();
    r.faces[2] = Material {
        absorption: [0.25; 3],
        scatter: 0.2,
    };
    let ir = impulse(&r, [0., 1.5, -2.], [0., 1.5, 2.], Pattern::Omni, 0.);
    let peak = |f: fn(&Field) -> f32| {
        ir.iter()
            .enumerate()
            .max_by(|a, b| f(a.1).total_cmp(&f(b.1)))
            .unwrap()
            .0
    };
    assert_eq!(peak(|s| s.direct[0]), 560);
    assert_eq!(peak(|s| s.early[0]), 700);
    let sum: f32 = ir.iter().map(|s| s.early[0]).sum();
    let expected = 0.6f32.sqrt() / 5. * (-0.5 * 0.0001f32 * 5.).exp();
    assert!((sum - expected).abs() < 1e-5);
}
#[test]
fn microphone_direction_and_xy_handedness() {
    let gain = |p, yaw, pos| {
        impulse(&room(), pos, [0., 1., 0.], p, yaw)
            .iter()
            .fold([0.; 2], |a, f| [a[0] + f.direct[0], a[1] + f.direct[1]])
    };
    let back = gain(Pattern::Cardioid, 0., [0., 1., 1.]);
    assert_eq!(back, [0.; 2]);
    assert!((gain(Pattern::Cardioid, 180., [0., 1., 1.])[0] - 1.).abs() < 0.001);
    let left = gain(Pattern::Xy, 0., [-1., 1., -1.]);
    let right = gain(Pattern::Xy, 0., [1., 1., -1.]);
    assert!(left[0] > left[1]);
    assert_eq!(left, [right[1], right[0]]);
    let center = gain(Pattern::Xy, 0., [0., 1., -1.]);
    assert_eq!(center[0], center[1]);
}
#[test]
fn seed_has_only_musical_inputs() {
    let s = excitation_seed(42, "s", "v", 960, 60, 1);
    assert_eq!(s, excitation_seed(42, "s", "v", 960, 60, 1));
    for other in [
        excitation_seed(43, "s", "v", 960, 60, 1),
        excitation_seed(42, "s2", "v", 960, 60, 1),
        excitation_seed(42, "s", "v2", 960, 60, 1),
        excitation_seed(42, "s", "v", 961, 60, 1),
        excitation_seed(42, "s", "v", 960, 61, 1),
        excitation_seed(42, "s", "v", 960, 60, 2),
    ] {
        assert_ne!(s, other);
    }
}
#[test]
fn wall_and_air_attenuate_highs() {
    let low = impulse(&room(), [0., 1., -2.], [0., 1., 2.], Pattern::Omni, 0.);
    let dc: f32 = low.iter().map(|x| x.direct[0]).sum();
    let nyquist: f32 = low
        .iter()
        .enumerate()
        .map(|(i, x)| {
            if i % 2 == 0 {
                x.direct[0]
            } else {
                -x.direct[0]
            }
        })
        .sum();
    assert!(nyquist.abs() < dc);
    assert!(low.iter().all(|x| x.early == [0.; 2] && x.late == [0.; 2]));
}
