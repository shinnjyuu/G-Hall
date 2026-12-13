use crate::{
    Key, Layer, Mic, Pattern, Room, Vec3,
    fdn::{AIR, Fdn, SPEED},
};
use std::array::from_fn;
use std::f64::consts::{FRAC_1_SQRT_2, TAU};

fn sub(a: Vec3, b: Vec3) -> Vec3 {
    from_fn(|i| a[i] - b[i])
}
fn dot(a: Vec3, b: Vec3) -> f64 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}
pub fn distance(a: Vec3, b: Vec3) -> f64 {
    let v = sub(a, b);
    dot(v, v).sqrt()
}

type Quat = [f64; 4];
fn rotation(rot: Vec3) -> Quat {
    let [yaw, pitch, roll] = rot.map(|v| v.to_radians() * 0.5);
    let (y, c) = (-yaw).sin_cos();
    let (x, d) = pitch.sin_cos();
    let (z, e) = (-roll).sin_cos();
    [
        c * d * e + y * x * z,
        c * x * e + y * d * z,
        y * d * e - c * x * z,
        c * d * z - y * x * e,
    ]
}
fn pose(keys: &[Key], frame: u64) -> (Vec3, Quat) {
    let i = keys.partition_point(|k| k.frame <= frame);
    let a = keys[i.saturating_sub(1)];
    let qa = rotation(a.rot);
    let Some(b) = keys.get(i) else {
        return (a.pos, qa);
    };
    let t = (frame - a.frame) as f64 / (b.frame - a.frame) as f64;
    let qb = rotation(b.rot);
    let cos = qa.iter().zip(qb).map(|(x, y)| x * y).sum::<f64>();
    let theta = cos.abs().min(1.).acos();
    let weight = |x: f64| {
        if theta < 1e-7 {
            x
        } else {
            (theta * x).sin() / theta.sin()
        }
    };
    let (u, v) = (weight(1. - t), weight(t) * cos.signum());
    (
        from_fn(|j| a.pos[j] + t * (b.pos[j] - a.pos[j])),
        from_fn(|j| u * qa[j] + v * qb[j]),
    )
}
fn response(pattern: Pattern, q: Quat, delta: Vec3, dist: f64) -> [f32; 2] {
    if pattern == Pattern::Omni || dist < 1e-10 {
        return [1.; 2];
    }
    let [w, x, y, z] = q;
    let forward = [
        -2. * (x * z + w * y),
        2. * (w * x - y * z),
        2. * (x * x + y * y) - 1.,
    ];
    let right = [
        1. - 2. * (y * y + z * z),
        2. * (x * y + w * z),
        2. * (x * z - w * y),
    ];
    let f = dot(forward, delta) / dist;
    let r = dot(right, delta) / dist;
    let card = |cos: f64| (0.5 + 0.5 * cos.clamp(-1., 1.)) as f32;
    if pattern == Pattern::Cardioid {
        [card(f); 2]
    } else {
        [card((f - r) * FRAC_1_SQRT_2), card((f + r) * FRAC_1_SQRT_2)]
    }
}

#[derive(Clone, Copy, Default)]
struct Path {
    delay: f64,
    gains: [[f32; 3]; 2],
}

fn face_plane(room: &Room, face: usize) -> (usize, f64) {
    let axis = face / 2;
    let lo = if axis == 1 {
        0.
    } else {
        -room.size[axis] * 0.5
    };
    (axis, lo + (face % 2) as f64 * room.size[axis])
}

fn geometry(keys: &[Key], mic: &Mic, room: &Room, rate: u32, frame: u64) -> [Path; 7] {
    let src = pose(keys, frame).0;
    let (recv, rot) = pose(&mic.keys, frame);
    from_fn(|i| {
        let mut image = src;
        if i > 0 {
            let face = i - 1;
            let (axis, plane) = face_plane(room, face);
            image[axis] = 2. * plane - src[axis];
        }
        let d = distance(image, recv);
        let polar = response(mic.pattern, rot, sub(image, recv), d);
        let level: [f32; 3] = from_fn(|b| {
            let reflection = if i == 0 {
                1.
            } else {
                let mat = room.faces[i - 1];
                ((1. - mat.absorption[b]) * (1. - mat.scatter)).sqrt()
            };
            (reflection * (-0.5 * AIR[b] * d).exp() / d.max(0.5)) as f32
        });
        Path {
            delay: d * rate as f64 / SPEED,
            gains: polar.map(|g| level.map(|x| x * g)),
        }
    })
}

struct Emitter {
    keys: Vec<Key>,
    paths: [Path; 7],
    slope: [Path; 7],
    next: u64,
    moving: bool,
    dirty: bool,
    old: [Path; 7],
    fade_left: u32,
    fade_len: u32,
}

impl Emitter {
    fn update(&mut self, room: &Room, mic: &Mic, rate: u32, frame: u64) {
        // The geometry control clock follows absolute frames, never host block boundaries.
        self.paths = geometry(&self.keys, mic, room, rate, frame);
        let next = [&self.keys, &mic.keys]
            .into_iter()
            .filter_map(|keys| {
                keys.get(keys.partition_point(|k| k.frame <= frame))
                    .map(|k| k.frame)
            })
            .min();
        let Some(boundary) = next else {
            self.moving = false;
            return;
        };
        self.moving = true; // Also resume automation after a loop or snapshot recall.
        self.next = boundary.min(frame + 64);
        let n = (self.next - frame) as f64;
        let end = geometry(&self.keys, mic, room, rate, self.next);
        self.slope = from_fn(|i| Path {
            delay: (end[i].delay - self.paths[i].delay) / n,
            gains: from_fn(|ch| {
                from_fn(|b| (end[i].gains[ch][b] - self.paths[i].gains[ch][b]) / n as f32)
            }),
        });
    }
}

// Splitting a dry source into bands and writing its sample history do not
// depend on the room or receiver. All live listeners read the same rings.
struct History {
    history: Vec<[f32; 3]>,
    cursor: usize,
    lp: [f32; 2],
}

pub(crate) struct Propagation {
    sources: Vec<History>,
    coeff: [f32; 2],
}

impl Propagation {
    pub fn new(rate: u32, rooms: &[Room], count: usize) -> Self {
        let cap = rooms
            .iter()
            .map(|r| history_capacity(rate, r.size))
            .max()
            .unwrap();
        let sources = (0..count)
            .map(|_| History {
                history: vec![[0.; 3]; cap],
                cursor: cap - 1,
                lp: [0.; 2],
            })
            .collect();
        let coeff = [500., 2000.].map(|hz| (1. - (-TAU * hz / rate as f64).exp()) as f32);
        Self { sources, coeff }
    }
    pub fn push(&mut self, samples: &[f32]) {
        debug_assert_eq!(samples.len(), self.sources.len());
        for (history, &x) in self.sources.iter_mut().zip(samples) {
            history.push(x, self.coeff);
        }
    }
}

pub fn history_capacity(rate: u32, size: Vec3) -> usize {
    let max_distance = 2. * dot(size, size).sqrt();
    ((max_distance * rate as f64 / SPEED).ceil() as usize + 2).next_power_of_two()
}

impl History {
    #[inline]
    fn push(&mut self, x: f32, coeff: [f32; 2]) {
        self.cursor = (self.cursor + 1) & (self.history.len() - 1);
        for (state, c) in self.lp.iter_mut().zip(coeff) {
            *state += c * (x - *state);
            if state.abs() < 1e-25 {
                *state = 0.;
            }
        }
        // Complementary split sums back to x when path gains are flat.
        self.history[self.cursor] = [self.lp[0], self.lp[1] - self.lp[0], x - self.lp[1]];
    }

    #[inline]
    fn read(&self, delay: f64) -> [f32; 3] {
        let mask = self.history.len() - 1;
        let i = self.cursor.wrapping_sub(delay as usize) & mask;
        let a = self.history[i];
        let b = self.history[i.wrapping_sub(1) & mask];
        let t = (delay - (delay as usize) as f64) as f32;
        from_fn(|k| a[k] + t * (b[k] - a[k]))
    }
}

#[derive(Default)]
pub struct Field {
    pub direct: [f32; 2],
    pub early: [f32; 2],
    pub late: [f32; 2],
}
impl Field {
    pub fn select(&self, layer: Layer, dry: f32) -> [f32; 2] {
        match layer {
            Layer::Dry => [dry; 2],
            Layer::Direct => self.direct,
            Layer::Early => self.early,
            Layer::Late => self.late,
            Layer::Final => from_fn(|i| self.direct[i] + self.early[i] + self.late[i]),
        }
    }
}

pub struct Spatializer {
    propagation: Propagation,
    receiver: Receiver,
}
impl Spatializer {
    pub fn prepare<'a>(
        rate: u32,
        room: &Room,
        mic: &Mic,
        sources: impl IntoIterator<Item = &'a [Key]>,
    ) -> Self {
        let receiver = Receiver::prepare(rate, room, mic, sources);
        let propagation =
            Propagation::new(rate, std::slice::from_ref(room), receiver.sources.len());
        Self {
            propagation,
            receiver,
        }
    }
    pub fn step(&mut self, samples: &[f32]) -> Field {
        self.propagation.push(samples);
        self.receiver.tick(&self.propagation, true, true)
    }
}

pub(crate) struct Receiver {
    room: Room,
    mic: Mic,
    rate: u32,
    sources: Vec<Emitter>,
    fdn: Fdn,
    frame: u64,
}
impl Receiver {
    pub fn prepare<'a>(
        rate: u32,
        room: &Room,
        mic: &Mic,
        sources: impl IntoIterator<Item = &'a [Key]>,
    ) -> Self {
        let sources = sources
            .into_iter()
            .map(|keys| Emitter {
                keys: keys.to_vec(),
                paths: geometry(keys, mic, room, rate, 0),
                slope: [Path::default(); 7],
                next: 0,
                dirty: false,
                old: [Path::default(); 7],
                fade_left: 0,
                fade_len: 1,
                moving: keys.len() > 1 || mic.keys.len() > 1,
            })
            .collect();
        Self {
            room: room.clone(),
            mic: mic.clone(),
            rate,
            sources,
            fdn: Fdn::new(rate, room, mic.pattern),
            frame: 0,
        }
    }

    // The key vectors retain their original capacities. A manual pose uses
    // one slot and restoring the original automation never reallocates.
    pub(crate) fn edit(&mut self, source: Option<usize>, keys: &[Key]) {
        if let Some(i) = source {
            let s = &mut self.sources[i];
            s.keys.clear();
            s.keys.extend_from_slice(keys);
            s.moving = false;
            s.dirty = true;
        } else {
            self.mic.keys.clear();
            self.mic.keys.extend_from_slice(keys);
            for s in &mut self.sources {
                s.moving = false;
                s.dirty = true;
            }
        }
    }

    pub(crate) fn receiver_pose(&mut self, pos: Vec3, rot: Vec3) -> bool {
        let [w, h, d] = self.room.size;
        if !(pos[0].abs() < w * 0.5
            && pos[2].abs() < d * 0.5
            && pos[1] > 0.
            && pos[1] < h
            && rot.iter().all(|a| a.abs() <= 360.))
        {
            return false;
        }
        self.edit(None, &[Key { frame: 0, pos, rot }]);
        true
    }

    pub(crate) fn prime(&mut self) {
        for s in &mut self.sources {
            if s.dirty {
                s.update(&self.room, &self.mic, self.rate, self.frame);
                s.dirty = false;
            }
        }
    }

    pub(crate) fn rewind(&mut self) {
        self.frame = 0;
        for s in &mut self.sources {
            if s.keys.len() > 1 || self.mic.keys.len() > 1 {
                s.moving = false;
                s.dirty = true;
            }
        }
    }

    /// Direct endpoints followed by the six specular bounce points.
    pub(crate) fn rays(&self, i: usize) -> [Vec3; 8] {
        let src = pose(&self.sources[i].keys, self.frame).0;
        let recv = pose(&self.mic.keys, self.frame).0;
        from_fn(|n| match n {
            0 => src,
            1 => recv,
            _ => {
                let (axis, plane) = face_plane(&self.room, n - 2);
                let mut image = src;
                image[axis] = 2. * plane - src[axis];
                let t = (plane - recv[axis]) / (image[axis] - recv[axis]);
                from_fn(|j| recv[j] + t * (image[j] - recv[j]))
            }
        })
    }

    pub(crate) fn tick(
        &mut self,
        propagation: &Propagation,
        advance: bool,
        audible: bool,
    ) -> Field {
        debug_assert_eq!(propagation.sources.len(), self.sources.len());
        let mut field = Field::default();
        let mut send = 0.;
        for (s, history) in self.sources.iter_mut().zip(&propagation.sources) {
            // Crossfade two read heads on the same history. Rapid edits coalesce
            // until this transition finishes, including jumps across the room.
            if s.dirty && s.fade_left == 0 {
                s.old = s.paths;
                s.update(&self.room, &self.mic, self.rate, self.frame);
                let jump =
                    (s.old[0].delay - s.paths[0].delay).abs() > self.rate as f64 * 0.5 / SPEED;
                s.fade_len = if jump { self.rate / 40 } else { self.rate / 64 };
                s.fade_left = s.fade_len;
                s.dirty = false;
            } else if s.moving && self.frame == s.next {
                s.update(&self.room, &self.mic, self.rate, self.frame);
            }
            if !audible && !s.moving && s.fade_left == 0 {
                let tap = history.read(s.paths[0].delay);
                send += tap[0] + tap[1] + tap[2];
                continue;
            }
            // Inactive presets need their direct send and warm delay/FDN history,
            // but no early stereo projection until a crossfade starts.
            for i in 0..if audible || s.moving { 7 } else { 1 } {
                let path = s.paths[i];
                let tap = history.read(path.delay);
                let out = if i == 0 {
                    &mut field.direct
                } else {
                    &mut field.early
                };
                let project =
                    |p: Path, v: [f32; 3]| p.gains.map(|g| v[0] * g[0] + v[1] * g[1] + v[2] * g[2]);
                let mut levels = project(path, tap);
                let mut mono = tap[0] + tap[1] + tap[2];
                if s.fade_left > 0 {
                    let old = s.old[i];
                    let prev = history.read(old.delay);
                    let w = s.fade_left as f32 / s.fade_len as f32;
                    let before = project(old, prev);
                    for c in 0..2 {
                        levels[c] += w * (before[c] - levels[c]);
                    }
                    mono += w * (prev[0] + prev[1] + prev[2] - mono);
                }
                if i == 0 {
                    send += mono;
                }
                for ch in 0..2 {
                    out[ch] += levels[ch];
                }
                if advance && s.moving {
                    s.paths[i].delay += s.slope[i].delay;
                    for ch in 0..2 {
                        for b in 0..3 {
                            s.paths[i].gains[ch][b] += s.slope[i].gains[ch][b];
                        }
                    }
                }
            }
            s.fade_left = s.fade_left.saturating_sub(1);
        }
        field.late = self.fdn.step(send);
        self.frame += u64::from(advance);
        field
    }
}
