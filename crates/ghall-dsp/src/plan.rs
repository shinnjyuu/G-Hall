use std::sync::Arc;

pub type Vec3 = [f64; 3];

#[derive(Clone, Copy, Debug)]
pub struct Material {
    pub absorption: Vec3,
    pub scatter: f64,
}

#[derive(Clone, Debug)]
pub struct Room {
    pub id: String,
    pub size: Vec3,
    /// -X, +X, -Y, +Y, -Z, +Z
    pub faces: [Material; 6],
}

#[derive(Clone, Copy, Debug)]
pub struct Key {
    pub frame: u64,
    pub pos: Vec3,
    /// Yaw, pitch, roll in degrees. Zero looks down -Z.
    pub rot: Vec3,
}

#[derive(Clone, Copy, Debug)]
pub struct PluckParams {
    pub pick: f64,
    pub decay_s: f64,
    pub damp: f64,
    pub gain: f32,
}

/// Family-specific controls. Acoustic identity is independent of the visual pack.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Model {
    Pluck,
    Bell { mallet: f32, inharm: f32 },
    Bowed { pressure: f32, bow: f32 },
    Flute { breath: f32, jet: f32 },
    Gamelan { mallet: f32, ombak_hz: f32 },
    Jegog { mallet: f32 },
    Taiko { mallet: f32, rim: f32 },
    Gong { mallet: f32 },
}
impl Model {
    pub fn name(self) -> &'static str {
        match self {
            Self::Pluck => "pluck",
            Self::Bell { .. } => "bell",
            Self::Bowed { .. } => "bowed",
            Self::Flute { .. } => "flute",
            Self::Gamelan { .. } => "gamelan",
            Self::Jegog { .. } => "jegog",
            Self::Taiko { .. } => "taiko",
            Self::Gong { .. } => "gong",
        }
    }
}

#[derive(Clone, Debug)]
pub struct Instrument {
    pub model: Model,
    pub id: String,
    pub keys: Vec<Key>,
    pub params: PluckParams,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Pattern {
    Omni,
    Cardioid,
    Xy,
}

#[derive(Clone, Debug)]
pub struct Mic {
    pub id: String,
    pub keys: Vec<Key>,
    pub pattern: Pattern,
}

#[derive(Clone, Copy, Debug)]
pub enum Action {
    On { pitch: u8, velocity: f32, seed: u32 },
    Off,
}

#[derive(Clone, Copy, Debug)]
pub struct Event {
    pub frame: u64,
    pub note: u32,
    pub source: usize,
    pub action: Action,
}

/// Precomputed per-note deviations. The note index is invariant under sorting.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Touch {
    pub pick_delta: f32,
    pub cents: f32,
    pub tension: f32,
}

#[derive(Clone, Debug)]
pub struct Expression {
    pub seed: u32,
    pub touches: Vec<Touch>,
}

/// Shared immutable score across the whole room × microphone matrix.
#[derive(Debug)]
pub struct Performance {
    pub rate: u32,
    pub score_frames: u64,
    pub frames: u64,
    pub instruments: Vec<Instrument>,
    pub events: Vec<Event>,
    pub expression: Option<Expression>,
}

#[derive(Clone, Debug)]
pub struct RenderPlan {
    pub room: Room,
    pub mic: Mic,
    pub performance: Arc<Performance>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Layer {
    Dry,
    Direct,
    Early,
    Late,
    Final,
}

/// FNV-1a with length-prefixed strings and a fixed byte order. No host hash state.
pub fn excitation_seed(
    global: u32,
    inst: &str,
    voice: &str,
    tick: u64,
    midi: u8,
    index: u32,
) -> u32 {
    let mut hash = 0x811c9dc5_u32;
    let mut feed = |bytes: &[u8]| {
        for &b in bytes {
            hash = (hash ^ u32::from(b)).wrapping_mul(0x01000193);
        }
    };
    feed(&global.to_le_bytes());
    for id in [inst, voice] {
        feed(&(id.len() as u32).to_le_bytes());
        feed(id.as_bytes());
    }
    feed(&tick.to_le_bytes());
    feed(&[midi]);
    feed(&index.to_le_bytes());
    hash
}
