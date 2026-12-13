use ghall_dsl::{PPQ, bank::Bank, compile};
use ghall_dsp::{Action, Engine, Layer};

const LIVE: &str = include_str!("../../../examples/recital.ghall");
const MODE: &str = "performance mode=live seed=42 style=lyrical";
const PLAYER: &str = "player alice inst=harp visual=concert_harpist_v1";

fn render(text: &str, layer: Layer, frames: usize, block: usize) -> Vec<[f32; 2]> {
    let project = compile(text).unwrap();
    let mut engine = Engine::prepare(&project.plans[0]);
    let mut pcm = vec![[0.; 2]; frames];
    for part in pcm.chunks_mut(block) {
        engine.process(layer, part);
    }
    assert_eq!(engine.counters.clipping + engine.counters.non_finite, 0);
    pcm
}

#[test]
fn implicit_lab_and_explicit_lab_are_identical() {
    let legacy = LIVE.replace(MODE, "").replace(PLAYER, "");
    let lab = LIVE.replace("mode=live seed=42", "mode=lab seed=51");
    assert_eq!(PPQ, 960);
    assert!(!compile(&legacy).unwrap().is_live());
    let bank = |s: &str| Bank::from_project(compile(s).unwrap()).encode();
    assert_eq!(bank(&legacy), bank(&lab));
    assert_eq!(
        render(&legacy, Layer::Final, 96000, 64),
        render(&lab, Layer::Final, 96000, 257)
    );
}

#[test]
fn performance_is_deterministic_independent_of_skin_and_block_size() {
    let pcm = render(LIVE, Layer::Final, 480000, 128);
    for (changed, block) in [
        (LIVE.replace("concert_harpist_v1", "missing"), 511),
        (LIVE.replace(PLAYER, ""), 64),
    ] {
        let other = render(&changed, Layer::Final, pcm.len(), block);
        assert!(
            pcm.iter()
                .zip(other)
                .all(|(a, b)| a.map(f32::to_bits) == b.map(f32::to_bits))
        );
    }
    let variant = LIVE.replace("mode=live seed=42", "mode=live seed=43");
    assert!(pcm[..4096] != render(&variant, Layer::Final, 4096, 128));
}

#[test]
fn expressive_contour_roll_and_tuning_stay_bounded() {
    for rate in [44100_u64, 48000] {
        let project = compile(&LIVE.replace("48000", &rate.to_string())).unwrap();
        let lab = &project.alternate;
        let live = &project.plans[0].performance;
        assert_eq!(lab.score_frames, live.score_frames);
        let touches = &live.expression.as_ref().unwrap().touches;
        let mut rolled = Vec::new();
        let mut largest = 0;
        for e in &live.events {
            let Action::On {
                pitch, velocity, ..
            } = e.action
            else {
                continue;
            };
            let nominal = lab
                .events
                .iter()
                .find(|n| n.note == e.note && matches!(n.action, Action::On { .. }))
                .unwrap();
            let Action::On { velocity: v, .. } = nominal.action else {
                unreachable!()
            };
            if pitch >= 60 && nominal.frame * 4 == rate * 30 {
                rolled.push((pitch, e.frame));
            } else {
                largest = largest.max(nominal.frame.abs_diff(e.frame));
            }
            assert!((velocity / v - 1.).abs() <= 0.08001);
            let t = &touches[e.note as usize];
            assert!(t.cents.abs() <= 3.36 && (0.6..6.5).contains(&t.tension));
            assert!(t.pick_delta.abs() <= 0.032);
        }
        assert!((8 * rate / 1000..=15 * rate / 1000).contains(&largest));
        assert_eq!(rolled.iter().map(|e| e.0).collect::<Vec<_>>(), [60, 64, 67]);
        for pair in rolled.windows(2) {
            assert!((16 * rate / 1000..=22 * rate / 1000).contains(&(pair[1].1 - pair[0].1)));
        }
    }
}

#[test]
fn rests_have_quiet_propagated_air_only_in_live() {
    let silent = LIVE
        .lines()
        .map(|s| {
            if s.starts_with("bar ") {
                format!("{}| R:w |", s.split('|').next().unwrap())
            } else {
                s.to_owned()
            }
        })
        .collect::<Vec<_>>()
        .join("\n");
    let lab = silent.replace("mode=live", "mode=lab");
    for layer in [Layer::Dry, Layer::Late, Layer::Final] {
        let air = render(&silent, layer, 48000, 256);
        let peak = air.into_iter().flatten().map(f32::abs).fold(0., f32::max);
        assert!((1e-8..0.001).contains(&peak), "air peak {peak}");
        assert!(
            render(&lab, layer, 48000, 128)
                .into_iter()
                .flatten()
                .all(|v| v == 0.)
        );
    }
}

#[test]
fn expression_bank_round_trip_and_reject_invalid_controls() {
    let mut data = Bank::from_project(compile(LIVE).unwrap()).encode();
    assert_eq!(Bank::decode(&data).unwrap().encode(), data);
    let end = data.len();
    data[end - 4..].copy_from_slice(&f32::NAN.to_le_bytes());
    assert!(Bank::decode(&data).is_none());
    for (from, to, code) in [
        ("mode=live", "mode=other", "E_UNSUPPORTED"),
        ("style=lyrical", "style=other", "E_UNSUPPORTED"),
        (PLAYER, "player alice inst=none", "E_REF"),
        (
            PLAYER,
            "player alice inst=harp\nplayer bob inst=harp",
            "E_DUP",
        ),
    ] {
        assert_eq!(compile(&LIVE.replace(from, to)).err().unwrap().code, code);
    }
}
