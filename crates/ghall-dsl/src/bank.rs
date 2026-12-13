//! GHP1: LE, self-contained, no pointers. IDs use a u8 byte length. Tables
//! follow the 48-byte header in room / microphone / instrument / event order.
use crate::Project;
use ghall_dsp::{
    Action, Event, Expression, Instrument, Key, Material, Mic, Model, Pattern, Performance,
    PluckParams, Room, Touch, Vec3,
};
use std::sync::Arc;
pub const ABI: u32 = 1;
pub const CAP: usize = 1 << 20;
pub const MAX_PLANS: u32 = 16;

// The largest image-source delay bounds the rings shared by every listener.
fn history_bytes(size: Vec3, rate: u32, instruments: u32) -> u64 {
    ghall_dsp::history_capacity(rate, size) as u64 * 12 * instruments as u64
}

pub struct Bank {
    pub bpm: u32,
    pub bars: u32,
    pub rooms: Vec<Room>,
    pub mics: Vec<Mic>,
    pub score: Arc<Performance>,
}

struct Writer(Vec<u8>);
impl Writer {
    fn u(&mut self, v: u32) {
        self.0.extend(v.to_le_bytes());
    }
    fn f(&mut self, v: f64) {
        self.0.extend(v.to_le_bytes());
    }
    fn vec3(&mut self, v: Vec3) {
        for x in v {
            self.f(x);
        }
    }
    fn name(&mut self, s: &str) {
        self.0.push(s.len() as u8);
        self.0.extend(s.as_bytes());
    }
    fn keys(&mut self, keys: &[Key]) {
        self.u(keys.len() as u32);
        for k in keys {
            self.u(k.frame as u32);
            self.vec3(k.pos);
            self.vec3(k.rot);
        }
    }
}

impl Bank {
    /// Prepare once on the control thread. Preserve the presets' original
    /// order, even when the project starts in camera-follow mode.
    pub fn into_live(mut self) -> Option<(ghall_dsp::Live, usize, Vec3)> {
        let camera = self.mics.len();
        if !(1..=MAX_PLANS as usize).contains(&self.rooms.len().checked_mul(camera)?)
            || !(1..=16).contains(&self.score.instruments.len())
        {
            return None;
        }
        let bytes = self
            .rooms
            .iter()
            .map(|r| history_bytes(r.size, self.score.rate, self.score.instruments.len() as u32))
            .max()?;
        if bytes > 64 * 1024 * 1024 {
            return None;
        }
        let bounds =
            std::array::from_fn(|i| self.rooms.iter().map(|r| r.size[i]).fold(200., f64::min));
        self.mics.push(Mic {
            id: String::new(),
            pattern: Pattern::Xy,
            keys: vec![*self.mics.first()?.keys.first()?],
        });
        Some((
            ghall_dsp::Live::prepare(&self.rooms, &self.mics, self.score),
            camera,
            bounds,
        ))
    }

    pub fn from_project(p: Project) -> Self {
        let count = p
            .plans
            .iter()
            .take_while(|a| a.room.id == p.plans[0].room.id)
            .count();
        Self {
            bpm: p.clock.bpm,
            bars: p.clock.bars,
            rooms: p
                .plans
                .iter()
                .step_by(count)
                .map(|a| a.room.clone())
                .collect(),
            mics: p.plans[..count].iter().map(|a| a.mic.clone()).collect(),
            score: Arc::clone(&p.plans[0].performance),
        }
    }
    pub fn encode(&self) -> Vec<u8> {
        let mut w = Writer(b"GHP1".to_vec());
        let s = &self.score;
        for v in [
            ABI,
            0,
            s.rate,
            self.bpm,
            self.bars,
            s.score_frames as u32,
            s.frames as u32,
            self.rooms.len() as u32,
            self.mics.len() as u32,
            s.instruments.len() as u32,
            s.events.len() as u32,
        ] {
            w.u(v);
        }
        for r in &self.rooms {
            w.name(&r.id);
            w.vec3(r.size);
            w.f(r.decay().rt60[1]);
            for mat in &r.faces {
                w.vec3(mat.absorption);
                w.f(mat.scatter);
            }
        }
        for m in &self.mics {
            w.name(&m.id);
            w.0.push(match m.pattern {
                Pattern::Omni => 0,
                Pattern::Cardioid => 1,
                Pattern::Xy => 2,
            });
            w.keys(&m.keys);
        }
        for i in &s.instruments {
            w.name(&i.id);
            w.keys(&i.keys);
            w.f(i.params.pick);
            w.f(i.params.decay_s);
            w.f(i.params.damp);
            w.u(i.params.gain.to_bits());
        }
        for e in &s.events {
            w.u(e.frame as u32);
            w.u(e.note);
            w.0.push(e.source as u8);
            match e.action {
                Action::Off => w.0.push(0),
                Action::On {
                    pitch,
                    velocity,
                    seed,
                } => {
                    w.0.push(pitch);
                    w.u(velocity.to_bits());
                    w.u(seed);
                }
            }
        }
        // No extension for legacy harp-only banks. Keep instrument records
        // fixed-width for old projections and append a tagged family table.
        if s.instruments.iter().any(|i| i.model != Model::Pluck) {
            w.0.extend_from_slice(b"INS1");
            for instrument in &s.instruments {
                let (kind, a, b) = match instrument.model {
                    Model::Pluck => (0, 0., 0.),
                    Model::Bell { mallet, inharm } => (1, mallet, inharm),
                    Model::Bowed { pressure, bow } => (2, pressure, bow),
                    Model::Flute { breath, jet } => (3, breath, jet),
                    Model::Gamelan { mallet, ombak_hz } => (4, mallet, ombak_hz),
                    Model::Jegog { mallet } => (5, mallet, 0.),
                    Model::Taiko { mallet, rim } => (6, mallet, rim),
                    Model::Gong { mallet } => (7, mallet, 0.),
                };
                w.0.push(kind);
                w.u(a.to_bits());
                w.u(b.to_bits());
            }
        }
        if let Some(expr) = &s.expression {
            w.0.extend_from_slice(b"EXP1");
            w.u(expr.seed);
            w.u(expr.touches.len() as u32);
            for t in &expr.touches {
                w.u(t.pick_delta.to_bits());
                w.u(t.cents.to_bits());
                w.u(t.tension.to_bits());
            }
        }
        let len = w.0.len() as u32;
        w.0[8..12].copy_from_slice(&len.to_le_bytes());
        w.0
    }
    pub fn decode(bytes: &[u8]) -> Option<Self> {
        let mut r = Reader(bytes);
        if bytes.len() > CAP
            || r.take::<4>()? != *b"GHP1"
            || r.u()? != ABI
            || r.u()? as usize != bytes.len()
        {
            return None;
        }
        let rate = r.u()?;
        let bpm = r.u()?;
        let bars = r.u()?;
        let score_frames = r.u()? as u64;
        let frames = r.u()? as u64;
        let (nr, nm, ni, ne) = (r.u()?, r.u()?, r.u()?, r.u()?);
        if !matches!(rate, 44100 | 48000)
            || !(30..=300).contains(&bpm)
            || !(1..=128).contains(&bars)
            || score_frames == 0
            || score_frames > frames
            || !(1..=16).contains(&ni)
            || !(1..=MAX_PLANS).contains(&nr.checked_mul(nm)?)
            || ne as usize > bytes.len() / 10
        {
            return None;
        }
        let mut rooms = Vec::new();
        let mut min = [200f64; 3];
        for _ in 0..nr {
            let id = r.name()?;
            let size = r.vec3()?;
            for (a, n) in size.iter().enumerate() {
                if !(0.1..=200.).contains(n) {
                    return None;
                }
                min[a] = min[a].min(*n);
            }
            let bytes_needed = history_bytes(size, rate, ni);
            if bytes_needed > 64 * 1024 * 1024 {
                return None;
            }
            r.f()?; // UI hint only. The DSP always recomputes the actual decay.
            let mut faces = [Material {
                absorption: [0.; 3],
                scatter: 0.,
            }; 6];
            for m in &mut faces {
                m.absorption = r.vec3()?;
                m.scatter = r.f()?;
                if !m
                    .absorption
                    .iter()
                    .chain([&m.scatter])
                    .all(|v| (0.0..=1.).contains(v))
                {
                    return None;
                }
            }
            rooms.push(Room { id, size, faces });
        }
        let mut mics = Vec::new();
        for _ in 0..nm {
            let id = r.name()?;
            let pattern = match r.byte()? {
                0 => Pattern::Omni,
                1 => Pattern::Cardioid,
                2 => Pattern::Xy,
                _ => return None,
            };
            mics.push(Mic {
                id,
                pattern,
                keys: r.keys(score_frames, min)?,
            });
        }
        let mut instruments = Vec::new();
        for _ in 0..ni {
            let id = r.name()?;
            let keys = r.keys(score_frames, min)?;
            let params = PluckParams {
                pick: r.f()?,
                decay_s: r.f()?,
                damp: r.f()?,
                gain: f32::from_bits(r.u()?),
            };
            if !(0.02..=0.98).contains(&params.pick)
                || !(0.05..=20.).contains(&params.decay_s)
                || !(0.0..=1.).contains(&params.damp)
                || !(0.001..=2.).contains(&params.gain)
            {
                return None;
            }
            instruments.push(Instrument {
                id,
                keys,
                params,
                model: Model::Pluck,
            });
        }
        let mut events = Vec::new();
        let mut last = 0;
        for _ in 0..ne {
            let frame = r.u()? as u64;
            let note = r.u()?;
            let source = r.byte()? as usize;
            let pitch = r.byte()?;
            if frame < last || frame > score_frames || source >= ni as usize {
                return None;
            }
            last = frame;
            let action = if pitch == 0 {
                Action::Off
            } else {
                let velocity = f32::from_bits(r.u()?);
                if !(21..=108).contains(&pitch) || !(0.0..=1.).contains(&velocity) {
                    return None;
                }
                Action::On {
                    pitch,
                    velocity,
                    seed: r.u()?,
                }
            };
            events.push(Event {
                frame,
                note,
                source,
                action,
            });
        }
        if r.0.starts_with(b"INS1") {
            r.take::<4>()?;
            for i in &mut instruments {
                let kind = r.byte()?;
                let a = f32::from_bits(r.u()?);
                let b = f32::from_bits(r.u()?);
                if !(0.0..=1.).contains(&a) {
                    return None;
                }
                i.model = match kind {
                    0 if a == 0. && b == 0. => Model::Pluck,
                    1 if (0.0..=1.).contains(&b) => Model::Bell {
                        mallet: a,
                        inharm: b,
                    },
                    2 if (0.06..=0.34).contains(&b) => Model::Bowed {
                        pressure: a,
                        bow: b,
                    },
                    3 if (0.1..=0.45).contains(&b) => Model::Flute { breath: a, jet: b },
                    4 if (0.0..=14.).contains(&b) => Model::Gamelan {
                        mallet: a,
                        ombak_hz: b,
                    },
                    5 if b == 0. => Model::Jegog { mallet: a },
                    6 if (0.0..=1.).contains(&b) => Model::Taiko { mallet: a, rim: b },
                    7 if b == 0. => Model::Gong { mallet: a },
                    _ => return None,
                };
            }
        }
        if instruments
            .iter()
            .any(|i| i.model == Model::Pluck && i.params.damp > 0.49)
        {
            return None;
        }
        let expression = if r.0.is_empty() {
            None
        } else {
            if r.take::<4>()? != *b"EXP1" {
                return None;
            }
            let seed = r.u()?;
            let count = r.u()?;
            if count.checked_mul(2)? != ne
                || events.iter().any(|e| e.note >= count)
                || r.0.len() != count as usize * 12
            {
                return None;
            }
            let mut touches = Vec::with_capacity(count as usize);
            for _ in 0..count {
                let pick_delta = f32::from_bits(r.u()?);
                let cents = f32::from_bits(r.u()?);
                let tension = f32::from_bits(r.u()?);
                if !(-0.05..=0.05).contains(&pick_delta)
                    || !(-4.0..=4.0).contains(&cents)
                    || !(0.0..=8.0).contains(&tension)
                {
                    return None;
                }
                touches.push(Touch {
                    pick_delta,
                    cents,
                    tension,
                });
            }
            Some(Expression { seed, touches })
        };
        Some(Self {
            bpm,
            bars,
            rooms,
            mics,
            score: Arc::new(Performance {
                rate,
                score_frames,
                frames,
                instruments,
                events,
                expression,
            }),
        })
    }
}

struct Reader<'a>(&'a [u8]);
impl Reader<'_> {
    fn take<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (a, b) = self.0.split_at_checked(N)?;
        self.0 = b;
        a.try_into().ok()
    }
    fn byte(&mut self) -> Option<u8> {
        Some(self.take::<1>()?[0])
    }
    fn u(&mut self) -> Option<u32> {
        Some(u32::from_le_bytes(self.take()?))
    }
    fn f(&mut self) -> Option<f64> {
        let x = f64::from_le_bytes(self.take()?);
        x.is_finite().then_some(x)
    }
    fn vec3(&mut self) -> Option<Vec3> {
        Some([self.f()?, self.f()?, self.f()?])
    }
    fn name(&mut self) -> Option<String> {
        let n = self.byte()? as usize;
        if !(1..=32).contains(&n) {
            return None;
        }
        let (a, b) = self.0.split_at_checked(n)?;
        self.0 = b;
        Some(std::str::from_utf8(a).ok()?.into())
    }
    fn keys(&mut self, end: u64, size: Vec3) -> Option<Vec<Key>> {
        let n = self.u()?;
        if n == 0 {
            return None;
        }
        let mut keys = Vec::new();
        let mut prev = 0;
        for i in 0..n {
            let frame = self.u()? as u64;
            let pos = self.vec3()?;
            let rot = self.vec3()?;
            if (i == 0 && frame != 0)
                || (i > 0 && frame <= prev)
                || frame > end
                || pos[0].abs() >= size[0] * 0.5
                || pos[2].abs() >= size[2] * 0.5
                || pos[1] <= 0.
                || pos[1] >= size[1]
                || rot.iter().any(|a| a.abs() > 360.)
            {
                return None;
            }
            keys.push(Key { frame, pos, rot });
            prev = frame;
        }
        Some(keys)
    }
}
