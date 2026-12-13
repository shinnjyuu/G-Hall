use ghall_dsl::{Diagnostic, compile};
use ghall_dsp::Action;

const M1: &str = include_str!("../../../examples/m1.ghall");
fn bad(source: &str) -> Diagnostic {
    match compile(source) {
        Err(d) => d,
        Ok(_) => panic!("invalid input accepted"),
    }
}
#[test]
fn m1_contract_and_clock() {
    let p = compile(M1).unwrap();
    assert_eq!(
        (p.plans.len(), p.visuals.len(), p.clock.ticks()),
        (6, 3, 15360)
    );
    let perf = &p.plans[0].performance;
    assert_eq!(
        (perf.score_frames, perf.frames, perf.events.len()),
        (480000, 672000, 44)
    );
    assert_eq!(
        perf.events
            .iter()
            .filter(|e| matches!(e.action, Action::On { .. }))
            .count(),
        22
    );
    for plan in &p.plans {
        assert!(std::sync::Arc::ptr_eq(perf, &plan.performance));
    }
    for w in perf.events.windows(2) {
        assert!(w[0].frame <= w[1].frame);
        if w[0].frame == w[1].frame {
            assert!(!matches!(
                (w[0].action, w[1].action),
                (Action::On { .. }, Action::Off)
            ));
        }
    }
    let q = compile(&M1.replace("48000", "44100")).unwrap();
    let f = &q.plans[0].performance;
    assert_eq!(
        (q.clock.frame(960), f.score_frames, f.frames),
        (27563, 441000, 617400)
    );
}
#[test]
fn diagnostics_cover_all_v1_codes_and_locations() {
    let cases = [
        ("ghall 1", "ghall 2", "E_VERSION", 1, 7),
        ("score bpm", "tempo bpm", "E_KIND", 3, 1),
        ("rate=48000", "speed=48000", "E_FIELD", 2, 7),
        ("seed=42", "seed=42 seed=5", "E_DUP", 2, 26),
        ("mic far", "mic mid", "E_DUP_ID", 14, 5),
        ("mid,far", "mid,back", "E_REF", 27, 39),
        ("bpm=96", "bpm=0", "E_RANGE", 3, 11),
        ("1.2,2.5", "1.2,4.5", "E_BOUNDS", 14, 28),
        ("G4:q C5", "G4:n C5", "E_NOTE", 18, 28),
        ("G4:q C5", "G4:e C5", "E_BAR_LEN", 18, 10),
        ("bar lead 2", "// bar lead 2", "E_MISSING_BAR", 16, 7),
        (
            "batch rooms",
            "key near at=1:0 pos=1,1,1 rot=0,0,0\nbatch rooms",
            "E_KEY",
            27,
            13,
        ),
        ("model=pluck", "model=flute", "E_UNSUPPORTED", 11, 17),
    ];
    for (from, to, code, line, col) in cases {
        let src = M1.replacen(from, to, 1);
        let e = bad(&src);
        assert_eq!(
            (e.code, e.span.line, e.span.column),
            (code, line, col),
            "{from} -> {to} {e}"
        );
        assert!(!src[e.span.start_byte..e.span.end_byte].is_empty());
    }
}
#[test]
fn utf8_bytes_crlf_and_accidentals() {
    let src = format!(
        "\u{feff}// 音高与中文\r\n{}",
        M1.replace("\r\n", "\n")
            .replace('\n', "\r\n")
            .replace("C4:q@0.8", "C#4:q@0.8")
            .replace("A4:h", "Bb4:h")
    );
    let p = compile(&src).unwrap();
    let events = &p.plans[0].performance.events;
    for pitch in [61, 70] {
        assert!(
            events
                .iter()
                .any(|e| matches!(e.action,Action::On{pitch:x,..} if x==pitch))
        );
    }
    let malformed = src.replace("G4:q C5", "猫:q C5");
    let e = bad(&malformed);
    assert_eq!((e.code, e.span.line, e.span.column), ("E_NOTE", 19, 29));
    assert_eq!(&malformed[e.span.start_byte..e.span.end_byte], "猫");
}
#[test]
fn bad_chords_keys_and_ranges() {
    for (from, to, code) in [
        ("[C4,E4,G4]", "[C4,B#3,G4]", "E_NOTE"),
        ("[C4,E4,G4]", "[C4,猫,G4]", "E_NOTE"),
        ("R:q", "R:q@0.1", "E_NOTE"),
        ("damp=0.18", "damp=NaN", "E_RANGE"),
        ("pick=0.22", "pick=0.0", "E_RANGE"),
        ("model=xy", "model=hrtf", "E_UNSUPPORTED"),
        (
            "batch rooms",
            "key near at=5:1 pos=0,1,0 rot=0,0,0\nbatch rooms",
            "E_KEY",
        ),
        (
            "batch rooms",
            "key harp at=2:0 pos=0,1,0 rot=0,0,0\nkey harp at=1:3 pos=0,1,0 rot=0,0,0\nbatch rooms",
            "E_KEY",
        ),
    ] {
        assert_eq!(bad(&M1.replacen(from, to, 1)).code, code);
    }
}
#[test]
fn forward_refs_and_specific_wall_override() {
    let doc = M1
        .replace("wall=gold", "wall=gold left=panel")
        .replace("ghall 1", "ghall 1\nkey harp at=2:0 pos=0,1,0 rot=10,20,30");
    let p = compile(&doc).unwrap();
    let plan = &p.plans[0];
    assert_eq!(plan.room.faces[0].absorption, [0.30, 0.54, 0.72]);
    assert_eq!(plan.room.faces[1].absorption, [0.18, 0.295, 0.4]);
    assert_eq!(plan.performance.instruments[0].keys[1].frame, 120000);
}
