mod metrics;
mod wav;

use ghall_dsl::Project;
use ghall_dsp::{Action, Layer, RenderPlan};
use std::fmt::Write as _;
use std::{collections::BTreeSet, env, fs, io, path::PathBuf, process::ExitCode};
use wav::Format;

const HELP: &str = "ghall check|inspect|measure <file> [--json] [--mode lab|live]\nghall render <file> (--out <dir> | --wav <path> --mic <id>) [--mode lab|live] [--layer final|dry|direct|early|late] [--format pcm16|f32]";

fn quoted(text: &str) -> String {
    let mut s = String::from("\"");
    for c in text.chars() {
        match c {
            '"' => s.push_str("\\\""),
            '\\' => s.push_str("\\\\"),
            c if c < ' ' => write!(s, "\\u{:04x}", c as u32).unwrap(),
            _ => s.push(c),
        }
    }
    s.push('"');
    s
}

fn inspect(p: &Project, json: bool) {
    let c = p.clock;
    let perf = &p.plans[0].performance;
    let mode = if p.is_live() { "live" } else { "lab" };
    let players = p.players.len();
    let mut held = 0;
    let mut max_held = 0;
    let mut events = Vec::new();
    for e in &perf.events {
        let action = match e.action {
            Action::On {
                pitch,
                velocity,
                seed,
            } => {
                held += 1;
                max_held = max_held.max(held);
                format!(r#""action":"on","pitch":{pitch},"velocity":{velocity},"seed":{seed}"#)
            }
            Action::Off => {
                held -= 1;
                String::from(r#""action":"off""#)
            }
        };
        events.push(format!(
            r#"{{"frame":{},"note":{},"instrument":"{}",{action}}}"#,
            e.frame, e.note, perf.instruments[e.source].id
        ));
    }
    let mut cases = Vec::new();
    for plan in &p.plans {
        let room = &plan.room;
        let mic = &plan.mic;
        if json {
            cases.push(format!(
                r#"{{"room":"{}","mic":"{}","size_m":{:?},"mic_pos_m":{:?},"rt60_s":{:?}}}"#,
                room.id,
                mic.id,
                room.size,
                mic.keys[0].pos,
                room.decay().rt60
            ));
        } else {
            println!(
                "{}-{}  {:?} m  RT60 {:?} s",
                room.id,
                mic.id,
                mic.keys[0].pos,
                room.decay().rt60
            );
        }
    }
    if json {
        let visuals = p
            .visuals
            .iter()
            .map(|(id, v)| format!(r#""{id}":"{v}""#))
            .collect::<Vec<_>>()
            .join(",");
        let instruments = perf
            .instruments
            .iter()
            .map(|i| {
                format!(
                    r#"{{"id":"{}","model":"{}","pos_m":{:?},"keys":{}}}"#,
                    i.id,
                    i.model.name(),
                    i.keys[0].pos,
                    i.keys.len()
                )
            })
            .collect::<Vec<_>>()
            .join(",");
        println!(
            r#"{{"mode":"{mode}","players":{players},"rate":{},"bpm":{},"bars":{},"ticks":{},"score_frames":{},"frames":{},"notes":{},"max_held":{max_held},"instruments":[{instruments}],"visuals":{{{visuals}}},"plans":[{}],"events":[{}]}}"#,
            c.rate,
            c.bpm,
            c.bars,
            c.ticks(),
            perf.score_frames,
            perf.frames,
            events.len() / 2,
            cases.join(","),
            events.join(",")
        );
    } else {
        println!(
            "{mode}, {players} players, {} Hz, {} bars, {} notes, {} frames, peak polyphony {max_held}",
            c.rate,
            c.bars,
            events.len() / 2,
            perf.frames
        );
    }
}

fn optional(n: Option<f64>) -> String {
    n.map_or_else(|| "null".into(), |x| format!("{x:.6}"))
}

fn measure(p: &Project, json: bool) -> bool {
    let rate = p.clock.rate;
    let first = &p.plans[0];
    let inst = &first.performance.instruments[0];
    let mut passed = true;
    // This legacy calibration uses a dry pluck. A bell's inharmonic
    // waveform has no single autocorrelation period. Never pass a wind,
    // bow or bell damping control to the plucked-string waveguide.
    let probe = first
        .performance
        .instruments
        .iter()
        .find(|i| i.model == ghall_dsp::Model::Pluck);
    let params = probe.map_or(
        ghall_dsp::PluckParams {
            pick: 0.21,
            decay_s: 3.,
            damp: 0.23,
            gain: 0.25,
        },
        |i| i.params,
    );
    let mut pitches = Vec::new();
    for (name, midi) in [("A3", 57), ("A4", 69), ("A5", 81)] {
        let cents = metrics::cents(rate, params, midi);
        passed &= cents.is_some_and(|x| x.abs() <= 5.);
        pitches.push(format!(r#""{name}":{}"#, optional(cents)));
    }
    // Fixed anechoic comparison using direct taps only, independent of score/mic layout.
    let mut reference = first.room.clone();
    reference.size = [10., 4., 12.];
    let levels =
        [1., 2., 4.].map(|d| metrics::direct(rate, &reference, [0., 1., 0.], [0., 1., d]).gain_db);
    let drops = [levels[1] - levels[0], levels[2] - levels[1]];
    passed &= drops.iter().all(|v| (v + 6.02).abs() <= 0.2);
    let mut rooms = vec![];
    let mut measured = BTreeSet::new();
    let mut cases = vec![];
    for plan in &p.plans {
        let room = &plan.room;
        if measured.insert(&room.id) {
            let t = metrics::mid_t20(rate, room);
            let target = room.decay().rt60[1];
            let error = t.filter(|_| target > 0.).map(|s| (s / target - 1.) * 100.);
            passed &= error.is_some_and(|x| x.abs() <= 15.);
            rooms.push(format!(
                r#"{{"room":"{}","target_mid_s":{target:.6},"t20_mid_s":{},"error_pct":{}}}"#,
                room.id,
                optional(t),
                optional(error)
            ));
        }
        let direct = metrics::direct(rate, room, inst.keys[0].pos, plan.mic.keys[0].pos);
        let lv = metrics::levels(plan);
        let counts = lv.counts;
        passed &= counts.non_finite == 0
            && counts.clipping == 0
            && (direct.arrival as f64 - direct.expected).abs() <= 1.;
        cases.push(format!(
            concat!(
                r#"{{"case":"{}-{}","peak_dbfs":{:.6},"rms":{:.8},"rms_dbfs":{:.6},"#,
                r#""non_finite":{},"nan":{},"infinite":{},"clipping":{},"stolen":{},"#,
                r#""distance_m":{:.6},"direct_frame":{},"expected_frame":{:.6},"omni_gain_db":{:.6}}}"#
            ),
            room.id,plan.mic.id,metrics::db(lv.peak),lv.rms,metrics::db(lv.rms),
            counts.non_finite,counts.nan,counts.infinite,counts.clipping,counts.stolen,
            direct.distance,direct.arrival,direct.expected,direct.gain_db
        ));
    }
    if json {
        println!(
            r#"{{"passed":{passed},"pitch_probe":"pluck","pitch_cents":{{{}}},"doubling_db":{drops:?},"rooms":[{}],"renders":[{}]}}"#,
            pitches.join(","),
            rooms.join(","),
            cases.join(",")
        );
    } else {
        println!(
            "Pluck reference (cent) {}  |  distance doubling (dB) {drops:.4?}",
            pitches.join(", ")
        );
        for row in rooms.iter().chain(cases.iter()) {
            println!("{row}");
        }
        println!("{}", if passed { "PASS" } else { "FAIL" });
    }
    passed
}

fn render(plans: &[RenderPlan], out: PathBuf, layer: Layer, format: Format) -> io::Result<()> {
    fs::create_dir_all(&out)?;
    let suffix = if layer == Layer::Final {
        String::new()
    } else {
        format!("-{layer:?}").to_lowercase()
    };
    let encoding = if format == Format::Float32 {
        "-f32"
    } else {
        ""
    };
    for plan in plans {
        let path = out.join(format!(
            "{}-{}{suffix}{encoding}.wav",
            plan.room.id, plan.mic.id
        ));
        wav::render(&path, plan, layer, format)?;
        println!("{}", path.display());
    }
    Ok(())
}

fn run(json: bool) -> Result<u8, (u8, String)> {
    let mut args = env::args_os().skip(1);
    let misuse = || (2u8, HELP.to_owned());
    let cmd = args.next().ok_or_else(misuse)?;
    if cmd == "--help" || cmd == "-h" {
        println!("{HELP}");
        return Ok(0);
    }
    let Some(cmd @ ("check" | "inspect" | "render" | "measure")) = cmd.to_str() else {
        return Err(misuse());
    };
    let file = PathBuf::from(args.next().ok_or_else(misuse)?);
    let (mut out, mut layer, mut format) = (None, Layer::Final, Format::Pcm16);
    let (mut live, mut wav, mut mic) = (None, None, None);
    let mut used = BTreeSet::new();
    while let Some(opt) = args.next() {
        if !used.insert(opt.clone()) {
            return Err(misuse());
        }
        if opt == "--mode" {
            live = Some(match args.next().as_deref().and_then(|s| s.to_str()) {
                Some("lab") => false,
                Some("live") => true,
                _ => return Err(misuse()),
            });
            continue;
        }
        if cmd != "render" {
            if opt == "--json" {
                continue;
            }
            return Err(misuse());
        }
        let val = args.next().ok_or_else(misuse)?;
        match opt.to_str() {
            Some("--wav") => wav = Some(PathBuf::from(val)),
            Some("--mic") => mic = Some(val.into_string().map_err(|_| misuse())?),
            Some("--out") => out = Some(PathBuf::from(val)),
            Some("--format") => {
                format = match val.to_str() {
                    Some("pcm16") => Format::Pcm16,
                    Some("f32") => Format::Float32,
                    _ => return Err(misuse()),
                }
            }
            Some("--layer") => {
                layer = match val.to_str() {
                    Some("dry") => Layer::Dry,
                    Some("direct") => Layer::Direct,
                    Some("early") => Layer::Early,
                    Some("late") => Layer::Late,
                    Some("final") => Layer::Final,
                    _ => return Err(misuse()),
                }
            }
            _ => return Err(misuse()),
        }
    }
    let source = fs::read_to_string(&file).map_err(|e| (2, format!("{}: {e}", file.display())))?;
    let mut project = match ghall_dsl::compile(&source) {
        Ok(p) => p,
        Err(d) if json => {
            let s = d.span;
            println!(
                r#"{{"ok":false,"code":"{}","line":{},"column":{},"start_byte":{},"end_byte":{},"message":{}}}"#,
                d.code,
                s.line,
                s.column,
                s.start_byte,
                s.end_byte,
                quoted(&d.message)
            );
            return Ok(2);
        }
        Err(d) => return Err((2, format!("{}:{d}", file.display()))),
    };
    if let Some(mode) = live {
        project.select_live(mode);
    }
    if wav.is_some() || mic.is_some() {
        let (Some(path), Some(id), None) = (wav, mic, out.as_ref()) else {
            return Err(misuse());
        };
        let mut matching = project.plans.iter().filter(|p| p.mic.id == id);
        let Some(plan) = matching.next() else {
            return Err((2, format!("未知机位 {id}")));
        };
        if matching.next().is_some() {
            return Err((2, "--wav 需要唯一的场馆与机位".into()));
        }
        wav::render(&path, plan, layer, format).map_err(|e| (3, e.to_string()))?;
        println!("{}", path.display());
        return Ok(0);
    }
    match cmd {
        "check" if json => println!(r#"{{"ok":true,"plans":{}}}"#, project.plans.len()),
        "check" => println!("OK  {}  ({} renders)", file.display(), project.plans.len()),
        "inspect" => inspect(&project, json),
        "render" => render(&project.plans, out.ok_or_else(misuse)?, layer, format)
            .map_err(|e| (3, e.to_string()))?,
        "measure" => return Ok(if measure(&project, json) { 0 } else { 4 }),
        _ => return Err(misuse()),
    }
    Ok(0)
}
fn main() -> ExitCode {
    let json = env::args_os().any(|s| s == "--json");
    match run(json) {
        Ok(code) => ExitCode::from(code),
        Err((code, msg)) => {
            if json {
                println!(r#"{{"ok":false,"message":{}}}"#, quoted(&msg));
            } else {
                eprintln!("{msg}");
            }
            ExitCode::from(code)
        }
    }
}
