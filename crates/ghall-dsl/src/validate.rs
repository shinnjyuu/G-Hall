use crate::{
    score::{Clock, Note, notes},
    syntax::{Document, Result, Row, Tok},
};
use ghall_dsp::{Instrument, Key, Material, Mic, Model, Pattern, PluckParams, Room};
use std::collections::{BTreeMap, BTreeSet};

#[derive(Clone, Debug, PartialEq)]
pub struct Player {
    pub id: String,
    pub source: usize,
}

#[derive(Clone, Debug)]
pub struct Conductor {
    pub id: String,
    pub pose: Key,
}

pub struct Validated<'a> {
    pub clock: Clock,
    pub live: bool,
    pub expression_seed: u32,
    pub players: Vec<Player>,
    pub conductor: Option<Conductor>,
    pub notes: Vec<Note<'a>>,
    pub rooms: Vec<Room>,
    pub mics: Vec<Mic>,
    pub instruments: Vec<Instrument>,
    pub visuals: BTreeMap<String, String>,
}

fn select<T: Clone>(list: Tok, map: &BTreeMap<&str, T>) -> Result<Vec<T>> {
    let mut seen = BTreeSet::new();
    list.split(',')
        .into_iter()
        .map(|id| {
            if !seen.insert(id.text) {
                return Err(id.error("E_DUP", "批量列表内 ID 重复"));
            }
            map.get(id.text)
                .cloned()
                .ok_or_else(|| id.error("E_REF", format!("未知引用 {}", id.text)))
        })
        .collect()
}
fn key(row: &Row, frame: u64, rooms: &[Room]) -> Result<Key> {
    let pos_token = row.get("pos")?;
    let pos = pos_token.triple(-200., 200.)?;
    for room in rooms {
        let [w, h, d] = room.size;
        let lo = [-w / 2., 0., -d / 2.];
        let hi = [w / 2., h, d / 2.];
        for ax in 0..3 {
            let floor = row.kind == "conductor" && ax == 1 && pos[ax] == 0.;
            if (!floor && pos[ax] <= lo[ax]) || pos[ax] >= hi[ax] {
                return Err(pos_token.split(',')[ax].error(
                    "E_BOUNDS",
                    format!("{} 超出房间 {} 的边界", row.id.text, room.id),
                ));
            }
        }
    }
    Ok(Key {
        frame,
        pos,
        rot: row.get("rot")?.triple(-360., 360.)?,
    })
}

pub fn validate<'a>(doc: &Document<'a>) -> Result<Validated<'a>> {
    let clock = Clock::read(doc)?;
    let batch = doc.one("batch")?;
    let mut live = false;
    let mut expression_seed = clock.seed;
    if let Some(perf) = doc.rows("performance").next() {
        let mode = perf.get("mode")?;
        live = match mode.text {
            "lab" => false,
            "live" => true,
            _ => return Err(mode.error("E_UNSUPPORTED", "演奏模式应为 lab 或 live")),
        };
        if let Some(seed) = perf.attrs.get("seed") {
            expression_seed = seed.uint(0, u32::MAX)?;
        }
        if let Some(style) = perf.attrs.get("style")
            && style.text != "lyrical"
        {
            return Err(style.error("E_UNSUPPORTED", "目前支持 lyrical 风格"));
        }
    }
    let mut visuals = BTreeMap::new();
    for row in &doc.0 {
        if let Some(v) = row.attrs.get("visual") {
            visuals.insert(row.id.text.into(), v.id()?.into());
        }
    }
    let mut mats = BTreeMap::new();
    for r in doc.rows("mat") {
        mats.insert(
            r.id.text,
            Material {
                absorption: r.get("abs")?.triple(0., 1.)?,
                scatter: r.get("scatter")?.number(0., 1.)?,
            },
        );
    }
    let material = |id: Tok| {
        mats.get(id.text)
            .copied()
            .ok_or_else(|| id.error("E_REF", format!("找不到材质 {}", id.text)))
    };
    let mut all_rooms = BTreeMap::new();
    for r in doc.rows("room") {
        let wall = material(r.get("wall")?)?;
        let mut faces = [wall; 6];
        for (i, k) in ["left", "right", "floor", "ceiling", "front", "back"]
            .iter()
            .enumerate()
        {
            if let Some(id) = r.attrs.get(k) {
                faces[i] = material(*id)?;
            } else if i == 2 || i == 3 {
                return Err(r.id.error("E_FIELD", format!("缺少字段 {k}")));
            }
        }
        all_rooms.insert(
            r.id.text,
            Room {
                id: r.id.text.into(),
                size: r.get("size")?.triple(0.1, 200.)?,
                faces,
            },
        );
    }
    let rooms = select(batch.get("rooms")?, &all_rooms)?;
    let mut conductor = None;
    for row in doc.rows("conductor") {
        if conductor.is_some() {
            return Err(row.id.error("E_DUP", "只允许一位指挥"));
        }
        conductor = Some(Conductor {
            id: row.id.text.into(),
            pose: key(row, 0, &rooms)?,
        });
    }
    let mut instruments = Vec::new();
    let mut ids = BTreeMap::new();
    for r in doc.rows("inst") {
        let model = r.get("model")?;
        let control = |k: &str, default: f64, min: f64, max: f64| {
            r.attrs.get(k).map_or(Ok(default), |v| v.number(min, max))
        };
        let normalized = |k: &str, default| control(k, default, 0., 1.).map(|v| v as f32);
        let (family, fields) = match model.text {
            "pluck" => (Model::Pluck, &["pick"][..]),
            "bell" => (
                Model::Bell {
                    mallet: normalized("mallet", 0.56)?,
                    inharm: normalized("inharm", 0.35)?,
                },
                &["mallet", "inharm"][..],
            ),
            "bowed" => (
                Model::Bowed {
                    pressure: normalized("pressure", 0.56)?,
                    bow: control("bow", 0.14, 0.06, 0.34)? as f32,
                },
                &["pressure", "bow"][..],
            ),
            "flute" => (
                Model::Flute {
                    breath: normalized("breath", 0.58)?,
                    jet: control("jet", 0.23, 0.1, 0.45)? as f32,
                },
                &["breath", "jet"][..],
            ),
            "gamelan" => (
                Model::Gamelan {
                    mallet: normalized("mallet", 0.6)?,
                    ombak_hz: control("ombak_hz", 5.5, 0., 14.)? as f32,
                },
                &["mallet", "ombak_hz"][..],
            ),
            "taiko" => (
                Model::Taiko {
                    mallet: normalized("mallet", 0.63)?,
                    rim: normalized("rim", 0.18)?,
                },
                &["mallet", "rim"][..],
            ),
            "gong" => (
                Model::Gong {
                    mallet: normalized("mallet", 0.25)?,
                },
                &["mallet"][..],
            ),
            "jegog" => (
                Model::Jegog {
                    mallet: normalized("mallet", 0.42)?,
                },
                &["mallet"][..],
            ),
            _ => {
                return Err(model.error(
                    "E_UNSUPPORTED",
                    "支持 pluck、bell、bowed、flute、gamelan、jegog、taiko、gong",
                ));
            }
        };
        for key in [
            "pick", "mallet", "rim", "inharm", "ombak_hz", "pressure", "bow", "breath", "jet",
        ] {
            if r.attrs.contains_key(key) && !fields.contains(&key) {
                return Err(
                    model.error("E_UNSUPPORTED", format!("{} 不支持参数 {key}", model.text))
                );
            }
        }
        if instruments.len() >= 16 {
            return Err(r.id.error("E_RANGE", "最多 16 件乐器"));
        }
        let params = PluckParams {
            pick: if family == Model::Pluck {
                r.get("pick")?.number(0.02, 0.98)?
            } else {
                0.2
            },
            decay_s: if family == Model::Pluck {
                r.get("decay_s")?.number(0.05, 20.)?
            } else {
                control(
                    "decay_s",
                    match family {
                        Model::Bell { .. } => 6.,
                        Model::Gamelan { .. } => 1.75,
                        Model::Jegog { .. } => 1.4,
                        Model::Taiko { .. } => 1.1,
                        Model::Gong { .. } => 9.,
                        _ => 0.55,
                    },
                    0.05,
                    20.,
                )?
            },
            damp: if family == Model::Pluck {
                r.get("damp")?.number(0., 0.49)?
            } else {
                control("damp", 0.3, 0., 1.)?
            },
            gain: 10f64.powf(r.get("gain_db")?.number(-60., 6.)? / 20.) as f32,
        };
        ids.insert(r.id.text, instruments.len());
        instruments.push(Instrument {
            model: family,
            id: r.id.text.into(),
            keys: vec![key(r, 0, &rooms)?],
            params,
        });
    }
    let mut players = Vec::new();
    let mut assigned = BTreeSet::new();
    for row in doc.rows("player") {
        let inst = row.get("inst")?;
        let source = *ids
            .get(inst.text)
            .ok_or_else(|| inst.error("E_REF", "乐手必须绑定已有乐器"))?;
        if !assigned.insert(source) {
            return Err(inst.error("E_DUP", "同一乐器只能绑定一位乐手"));
        }
        players.push(Player {
            id: row.id.text.to_owned(),
            source,
        });
    }
    let mut all_mics = BTreeMap::new();
    for r in doc.rows("mic") {
        let model = r.get("model")?;
        let pattern = match model.text {
            "omni" => Pattern::Omni,
            "cardioid" => Pattern::Cardioid,
            "xy" => Pattern::Xy,
            _ => return Err(model.error("E_UNSUPPORTED", "目前支持 omni、cardioid、xy")),
        };
        all_mics.insert(
            r.id.text,
            Mic {
                id: r.id.text.into(),
                pattern,
                keys: vec![key(r, 0, &rooms)?],
            },
        );
    }
    for r in doc.rows("key") {
        let keys = if let Some(&idx) = ids.get(r.id.text) {
            &mut instruments[idx].keys
        } else if let Some(m) = all_mics.get_mut(r.id.text) {
            &mut m.keys
        } else {
            return Err(r.id.error("E_REF", "关键帧必须引用乐器或机位"));
        };
        let at = r.get("at")?;
        let frame = clock.key_time(at)?;
        if frame <= keys.last().unwrap().frame {
            return Err(at.error("E_KEY", "关键帧时间必须递增，初始位姿已在 1:0 定义"));
        }
        keys.push(key(r, frame, &rooms)?);
    }
    let mics = select(batch.get("mics")?, &all_mics)?;
    let notes = notes(doc, clock, &ids)?;
    Ok(Validated {
        clock,
        live,
        players,
        conductor,
        expression_seed,
        notes,
        rooms,
        mics,
        instruments,
        visuals,
    })
}
