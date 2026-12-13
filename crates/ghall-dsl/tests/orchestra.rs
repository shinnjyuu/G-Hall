use ghall_dsl::{bank::Bank, compile};
use ghall_dsp::{Action, Engine, Layer};
use std::f64::consts::TAU;

const SCORE: &str = include_str!("../../../examples/abyssal_chimes.ghall");

fn solo(model: &str, pitch: &str, rate: usize) -> Vec<[f32; 2]> {
    let s = format!(
        "ghall 1
audio rate={rate} seed=23 tail_ms=0
score bpm=120 meter=4/4 bars=1
mat wall abs=0.1,0.2,0.3 scatter=0.1
room hall size=12,4,12 wall=wall floor=wall ceiling=wall
inst solo model={model} pos=0,1,-2 rot=0,0,0 gain_db=-20
mic mid model=xy pos=0,1,1 rot=0,0,0
voice line inst=solo vel=0.95
bar line 1 | {pitch}:w |
batch rooms=hall mics=mid"
    );
    let p = compile(&s).unwrap();
    let mut engine = Engine::prepare(&p.plans[0]);
    let mut samples = vec![[0.; 2]; rate];
    for chunk in samples.chunks_mut(128) {
        engine.process_raw(Layer::Dry, chunk);
    }
    assert_eq!(engine.counters.non_finite + engine.counters.clipping, 0);
    assert!(
        samples
            .iter()
            .flatten()
            .all(|x| x.is_finite() && x.abs() < 1.)
    );
    assert!(samples.iter().any(|x| x[0].abs() > 0.005));
    samples
}

// A Hann-windowed complex projection. Comparing phase at two absolute
// offsets estimates sub-bin pitch without locking on to the second harmonic.
fn component(pcm: &[[f32; 2]], hz: f64, offset: usize, len: usize) -> (f64, f64) {
    let mut re = 0.;
    let mut im = 0.;
    for (i, frame) in pcm[offset..offset + len].iter().enumerate() {
        let amp = frame[0] as f64 * (1. - (TAU * i as f64 / len as f64).cos());
        let (s, c) = (TAU * hz * (i + offset) as f64 / pcm.len() as f64).sin_cos();
        re += amp * c;
        im -= amp * s;
    }
    (re / len as f64, im / len as f64)
}

#[test]
fn lab_waveguides_hold_concert_pitch_at_both_rates() {
    for (model, pitch, hz) in [
        ("flute", "C4", 261.625565),
        ("flute", "A4", 440.),
        ("flute", "A5", 880.),
        ("flute", "D6", 1174.659),
        ("bowed", "D2", 73.4162),
        ("bowed", "A4", 440.),
    ] {
        for rate in [44100, 48000] {
            let pcm = solo(model, pitch, rate);
            let (a, b) = component(&pcm, hz, rate / 4, rate / 2);
            let (c, d) = component(&pcm, hz, rate / 4 + rate / 20, rate / 2);
            assert!(a.hypot(b) > 0.0002);
            let measured = hz + (a * d - b * c).atan2(a * c + b * d) * 20. / TAU;
            let cents = 1200. * (measured / hz).log2();
            println!("{model} {pitch} at {rate}: {cents:+.3} cents");
            assert!(cents.abs() <= 5.);
        }
    }
}

#[test]
fn bronze_has_hum_prime_tierce_quint_nominal_and_a_decaying_tail() {
    let pcm = solo("bell inharm=0 mallet=0.62 decay_s=5", "A3", 48000);
    for ratio in [0.5, 1., 1.189207, 1.4983, 2.] {
        let mag = |hz| {
            let (a, b) = component(&pcm, hz, 480, 46080);
            a.hypot(b)
        };
        let f = 220. * ratio;
        assert!(mag(f) > 0.001 && mag(f) > 8. * mag(f + 7.));
    }
    let power = |chunk: &[[f32; 2]]| chunk.iter().map(|x| x[0] * x[0]).sum::<f32>();
    assert!(power(&pcm[38400..]) < 0.2 * power(&pcm[..9600]));
}

#[test]
fn extremes_are_bounded_and_incompatible_parameters_are_rejected() {
    for (model, note) in [
        ("bell mallet=1 inharm=1 damp=0 decay_s=20", "C2"),
        ("bell mallet=0 inharm=0 damp=1 decay_s=0.05", "A5"),
        ("bowed pressure=1 bow=0.06 damp=0", "D2"),
        ("bowed pressure=0 bow=0.34 damp=1", "D6"),
        ("flute breath=1 jet=0.1 damp=0", "D6"),
        ("flute breath=0 jet=0.45 damp=1", "C4"),
    ] {
        solo(model, note, 48000);
    }
    for wrong in ["bow=1.001", "mallet=0.1", "bow=-1"] {
        assert!(compile(&SCORE.replace("bow=0.152", wrong)).is_err());
    }
}

#[test]
fn abyssal_chimes_preserves_every_part_and_timbre_through_ghp1() {
    let p = compile(SCORE).unwrap();
    assert!(p.is_live());
    let perf = &p.plans[0].performance;
    assert_eq!((perf.instruments.len(), perf.score_frames), (14, 2003478));
    // Count actual simultaneous notes, not merely appearances somewhere
    // in a six-bar window. Include rolled notes that cross the downbeat.
    for score in [perf, &p.alternate] {
        let mut held = [0u32; 14];
        let mut together = 0;
        let first = p.clock.frame(8 * 3840);
        let last = p.clock.frame(14 * 3840);
        let mut prev = first;
        for e in &score.events {
            let t = e.frame.clamp(first, last);
            if held.iter().all(|&n| n > 0) {
                together += t - prev;
            }
            prev = t;
            match e.action {
                Action::On { .. } => held[e.source] += 1,
                Action::Off => held[e.source] -= 1,
            }
        }
        // Over 70% of the climax must have every desk holding a note.
        // Rests between alternating chimes intentionally break the tutti.
        println!("simultaneous tutti frames {together} / {}", last - first);
        assert!(together * 10 > 7 * (last - first));
    }
    let bytes = Bank::from_project(p).encode();
    let offset = bytes.windows(4).position(|x| x == b"INS1").unwrap();
    assert_eq!(Bank::decode(&bytes).unwrap().encode(), bytes);
    let mut corrupt = bytes;
    corrupt[offset + 4] = 0xff;
    assert!(Bank::decode(&corrupt).is_none());
}

#[test]
fn jegog_odd_modes_and_saron_centre_hold_pitch() {
    for rate in [44100, 48000] {
        for (name, note, hz) in [
            ("jegog decay_s=2", "A0", 27.5),
            ("jegog decay_s=2", "D2", 73.4162),
            ("gamelan ombak_hz=0 decay_s=2", "A4", 440.),
        ] {
            let pcm = solo(name, note, rate);
            let (a, b) = component(&pcm, hz, rate / 12, rate / 2);
            let (c, d) = component(&pcm, hz, rate / 12 + rate / 10, rate / 2);
            let cents =
                1200. * ((hz + (a * d - b * c).atan2(a * c + b * d) * 10. / TAU) / hz).log2();
            println!("{rate} Hz {name} {note}: {cents:+.3} cents");
            assert!(a.hypot(b) > 0.001 && cents.abs() < 5.);
        }
    }
}

#[test]
fn saron_has_two_resolved_peaks_and_a_beating_envelope() {
    let pcm = solo("gamelan ombak_hz=8 decay_s=4", "A4", 48000);
    let band = |hz, from, len| {
        let (x, y) = component(&pcm, hz, from, len);
        x.hypot(y)
    };
    for hz in [436., 444.] {
        assert!(band(hz, 0, 48000) > 0.005 && band(hz, 0, 48000) > 8. * band(440., 0, 48000));
    }
    assert!(band(440., 4800, 2400) > 3. * band(440., 1800, 2400));
    for model in [
        "gamelan mallet=1 ombak_hz=14 damp=0 decay_s=20",
        "jegog mallet=1 damp=1 decay_s=0.05",
    ] {
        for note in ["A0", "C8"] {
            solo(model, note, 48000);
        }
    }
}

#[test]
fn podium_is_visual_only_and_validates_room_bounds() {
    let clean = SCORE
        .lines()
        .filter(|line| !line.starts_with("conductor "))
        .collect::<Vec<_>>()
        .join("\n");
    let bare = compile(&clean).unwrap();
    assert!(bare.conductor.is_none());
    let score =
        format!("{clean}\nconductor maestro pos=0,0,-2 rot=180,0,0 visual=concert_conductor_v1");
    let p = compile(&score).unwrap();
    assert_eq!(p.conductor.as_ref().unwrap().pose.pos, [0., 0., -2.]);
    assert_eq!(
        Bank::from_project(bare).encode(),
        Bank::from_project(p).encode()
    );
    for (invalid, code) in [
        (score.replace("pos=0,0,-2", "pos=0,-0.01,-2"), "E_BOUNDS"),
        (score.replace("pos=0,0,-2", "pos=0,0,24.45"), "E_BOUNDS"),
        (
            format!("{score}\nconductor second pos=0,0,-2 rot=0,0,0"),
            "E_DUP",
        ),
        (
            score.replace("model=bell", "model=gamelan ombak_hz=15"),
            "E_RANGE",
        ),
        (
            score.replace("model=bell", "model=jegog ombak_hz=3"),
            "E_UNSUPPORTED",
        ),
    ] {
        assert_eq!(compile(&invalid).err().unwrap().code, code);
    }
}

#[test]
fn concert_banks_round_trip_the_two_new_families_without_a_visual_track() {
    for score in [
        include_str!("../../../examples/air_on_g_transformed.ghall"),
        include_str!("../../../examples/neo_gamelan_ritual.ghall"),
    ] {
        let music = score
            .lines()
            .filter(|l| !l.starts_with("conductor "))
            .collect::<Vec<_>>()
            .join("\n");
        let bytes = Bank::from_project(compile(score).unwrap()).encode();
        assert_eq!(bytes, Bank::from_project(compile(&music).unwrap()).encode());
        assert_eq!(Bank::decode(&bytes).unwrap().encode(), bytes);
    }
}

#[test]
fn taiko_tension_relaxes_and_edge_excites_more_upper_modes() {
    let rate = 48000;
    let center = solo("taiko mallet=0.73 rim=0 decay_s=2", "A2", rate);
    let edge = solo("taiko mallet=0.73 rim=1 decay_s=2", "A2", rate);
    let dominant = |at, n| {
        (97..=148)
            .max_by(|&a, &b| {
                let band = |hz| {
                    let (x, y) = component(&center, f64::from(hz), at, n);
                    x.hypot(y)
                };
                band(a).total_cmp(&band(b))
            })
            .unwrap()
    };
    assert!(dominant(0, 2800) > 123);
    assert!((109..=111).contains(&dominant(11000, 8000)));
    let rim = |pcm: &[[f32; 2]]| {
        let (r, i) = component(pcm, 110. * 2.136, 500, 6000);
        r.hypot(i)
    };
    assert!(rim(&edge) > 3. * rim(&center));
}

#[test]
fn gong_octave_blooms_after_boss_attack() {
    let pcm = solo("gong mallet=0.25 decay_s=11 damp=0.25", "A1", 48000);
    let power = |hz, at| {
        let (re, im) = component(&pcm, hz, at, 5400);
        re.hypot(im)
    };
    assert!(power(55., 900) > 0.025);
    assert!(power(110., 16800) > 3. * power(110., 0));
    assert!(power(55., 41000) > 0.008);
}

#[test]
fn percussion_extremes_are_finite_at_both_rates() {
    for rate in [44100, 48000] {
        for model in [
            "taiko rim=0 mallet=1 decay_s=20 damp=0",
            "taiko rim=1 mallet=1 decay_s=0.05 damp=1",
            "gong mallet=1 decay_s=20 damp=0",
            "gong mallet=0 decay_s=0.05 damp=1",
        ] {
            for note in ["A0", "C8"] {
                solo(model, note, rate);
            }
        }
    }
    for (param, code) in [
        ("taiko rim=1.1", "E_RANGE"),
        ("gong rim=0.5", "E_UNSUPPORTED"),
    ] {
        let music = SCORE.replace("model=bell", &format!("model={param}"));
        assert_eq!(compile(&music).err().unwrap().code, code);
    }
}

#[test]
fn air_ties_extend_the_same_attack_and_reject_dangling_continuations() {
    let score = include_str!("../../../examples/air_on_g_transformed.ghall");
    let mut project = compile(score).unwrap();
    project.select_live(false);
    let perf = &project.plans[0].performance;
    assert!(
        perf.instruments
            .iter()
            .all(|inst| inst.model.name() == "bowed")
    );
    let line: Vec<_> = perf.events.iter().filter(|e| e.source == 0).collect();
    assert_eq!(line[0].frame, 0);
    assert_eq!(line[1].frame, 259200); // 4.5 beats at 50 BPM
    assert_eq!(line[0].note, line[1].note);
    assert!(matches!(line[1].action, Action::Off));
    for invalid in ["~:w", "R:h ~:h", "[E4,F#5]:h ~:h", "F#5:h ~:h@0.3"] {
        let bad = score.replacen("F#5:w@0.63", invalid, 1);
        assert_eq!(compile(&bad).err().unwrap().code, "E_NOTE");
    }
}

#[test]
fn short_bronze_strokes_leave_room_in_the_pool_for_the_gongs() {
    // A dense four-bar excerpt retains all fourteen voices, the two gongs,
    // and the complete room. Allow their tails to overlap naturally.
    let score = include_str!("../../../examples/neo_gamelan_ritual.ghall");
    let mut excerpt = String::new();
    for line in score.lines() {
        if line.starts_with("bar ") {
            let mut words = line.splitn(4, ' ');
            let _ = words.next();
            let voice = words.next().unwrap();
            let bar = words.next().unwrap().parse::<usize>().unwrap();
            if !(13..=16).contains(&bar) {
                continue;
            }
            excerpt.push_str(&format!(
                "bar {voice} {} {}",
                bar - 12,
                words.next().unwrap()
            ));
        } else {
            excerpt.push_str(&line.replace("bars=24", "bars=4"));
        }
        excerpt.push('\n');
    }
    let mut project = compile(&excerpt).unwrap();
    for live in [true, false] {
        project.select_live(live);
        let plan = &project.plans[1];
        let mut engine = Engine::prepare(plan);
        for _ in 0..plan.performance.score_frames / 128 {
            engine.process_raw(Layer::Final, &mut [[0.; 2]; 128]);
        }
        assert_eq!(engine.counters.stolen, 0);
        assert_eq!(engine.counters.clipping + engine.counters.non_finite, 0);
    }
}
