use crate::{Pattern, Room, Vec3};
use std::array::from_fn;
use std::f32::consts::FRAC_1_SQRT_2;
use std::f64::consts::PI;

pub const SPEED: f64 = 343.;
// Energy attenuation in nepers/m at the three representative frequencies.
pub(crate) const AIR: Vec3 = [0.0001, 0.0007, 0.005];

pub struct Decay {
    pub rt60: Vec3,
    pub mean_flight: f64,
    pub diffuse: [f32; 3],
}

impl Room {
    pub fn decay(&self) -> Decay {
        let [w, h, d] = self.size;
        let area = [h * d, h * d, w * d, w * d, w * h, w * h];
        let s: f64 = area.iter().sum();
        let v = w * h * d;
        let mean = |f: &dyn Fn(&crate::Material) -> f64| -> f64 {
            self.faces
                .iter()
                .zip(area)
                .map(|(face, a)| a * f(face))
                .sum::<f64>()
                / s
        };
        let scatter = mean(&|m| m.scatter);
        let alpha: Vec3 = from_fn(|b| mean(&|m| m.absorption[b]).clamp(0., 1.));
        let rt60 = from_fn(|b| 0.161 * v / (-s * (-alpha[b]).ln_1p() + 4. * v * AIR[b]));
        // Approximate diffuse pressure relative to 1 m. Reserve the first
        // specular bounce for the explicit image paths.
        let diffuse = from_fn(|b| {
            let reflected = 1. - alpha[b];
            let later = reflected * (scatter + (1. - scatter) * reflected);
            ((16. * PI * later / (s * alpha[b] + 4. * v * AIR[b]))
                .sqrt()
                .min(1.5)) as f32
        });
        Decay {
            rt60,
            mean_flight: 4. * v / (s * SPEED),
            diffuse,
        }
    }
}

type Bands = [f32; 3];

// The three FDN bands decay independently. A first-order splitter would leak
// a long bass decay into the mid-band T20. Use phase-aligned LR8 crossovers
// once on the shared send, preserving the image paths' original arrival times.
#[derive(Clone, Copy)]
struct Biquad {
    b: [f64; 3],
    a: [f64; 2],
    state: [f64; 2],
}
impl Biquad {
    fn step(&mut self, x: f64) -> f64 {
        let y = self.b[0] * x + self.state[0];
        self.state[0] = self.b[1] * x - self.a[0] * y + self.state[1];
        self.state[1] = self.b[2] * x - self.a[1] * y;
        if y.abs() < 1e-28 && x == 0. && self.state[0].abs() < 1e-28 {
            self.state = [0.; 2];
        }
        y
    }
}
struct Crossover {
    low: [Biquad; 4],
    high: [Biquad; 4],
}
impl Crossover {
    fn new(rate: u32, hz: f64) -> Self {
        let k = (PI * hz / rate as f64).tan();
        // Two identical fourth-order Butterworth sections on each branch.
        let branch = |sign: f64| {
            from_fn(|i| {
                let damping = 2. * (PI * (1 + 2 * (i % 2)) as f64 / 8.).cos();
                let norm = 1. / (1. + damping * k + k * k);
                let b = if sign > 0. { k * k * norm } else { norm };
                Biquad {
                    a: [2. * (k * k - 1.) * norm, (1. - damping * k + k * k) * norm],
                    b: [b, 2. * sign * b, b],
                    state: [0.; 2],
                }
            })
        };
        Self {
            low: branch(1.),
            high: branch(-1.),
        }
    }
    fn step(&mut self, x: f64) -> (f64, f64) {
        let low = self.low.iter_mut().fold(x, |y, b| b.step(y));
        let high = self.high.iter_mut().fold(x, |y, b| b.step(y));
        (low, high)
    }
}
struct Line {
    ring: Vec<Bands>,
    index: usize,
    gain: Bands,
}

pub(crate) struct Fdn {
    low: Crossover,
    high: Crossover,
    align: [Biquad; 2],
    lines: [Line; 8],
    feed: Bands,
    decode: [[f32; 2]; 8],
}

fn next_prime(mut n: usize) -> usize {
    while (2..)
        .take_while(|i| i * i <= n)
        .any(|i| n.is_multiple_of(i))
    {
        n += 1;
    }
    n
}

impl Fdn {
    pub fn new(rate: u32, room: &Room, mic: Pattern) -> Self {
        let decay = room.decay();
        let mean = (0.67 * decay.mean_flight).clamp(0.004, 0.035);
        let lengths = [0.53, 0.67, 0.79, 0.91, 1.04, 1.19, 1.34, 1.53]
            .map(|k| next_prime((mean * k * rate as f64).round() as usize));
        let lines = lengths.map(|n| Line {
            ring: vec![[0.; 3]; n],
            index: 0,
            gain: from_fn(|b| 10f64.powf(-3. * n as f64 / (rate as f64 * decay.rt60[b])) as f32),
        });
        let feed = from_fn(|b| {
            let loss = 1. - 10f64.powf(-6. * mean / decay.rt60[b]);
            decay.diffuse[b] * (loss / 8.).sqrt() as f32
        });
        // Diffuse wave directions in the receiver's local frame, cube vertices.
        let decode = from_fn(|i| {
            let x = if i & 1 == 0 { -1. } else { 1. };
            let z = if i & 2 == 0 { -1. } else { 1. };
            let card = |cos: f32| 0.5 + 0.5 * cos / 3f32.sqrt();
            match mic {
                Pattern::Omni => [1.; 2],
                Pattern::Cardioid => [card(z); 2],
                Pattern::Xy => [card((z - x) * FRAC_1_SQRT_2), card((z + x) * FRAC_1_SQRT_2)],
            }
        });
        let high = Crossover::new(rate, 2000.);
        let align = from_fn(|i| {
            let a = high.low[i].a;
            Biquad {
                a,
                b: [a[1], a[0], 1.],
                state: [0.; 2],
            }
        });
        Self {
            low: Crossover::new(rate, 500.),
            high,
            align,
            lines,
            feed,
            decode,
        }
    }

    pub fn step(&mut self, send: f32) -> [f32; 2] {
        let (low, rest) = self.low.step(send as f64);
        let (mid, high) = self.high.step(rest);
        let low = self.align.iter_mut().fold(low, |y, b| b.step(y));
        let input = [low as f32, mid as f32, high as f32];
        let mut output = [0.; 2];
        let mut v = [[0.; 3]; 8];
        for (i, line) in self.lines.iter().enumerate() {
            let tap = line.ring[line.index];
            let y = tap[0] + tap[1] + tap[2];
            output[0] += self.decode[i][0] * y;
            output[1] += self.decode[i][1] * y;
            for b in 0..3 {
                v[i][b] = tap[b] * line.gain[b];
            }
        }
        // In-place Walsh-Hadamard transform, normalized on write.
        for half in [1, 2, 4] {
            for base in (0..8).step_by(2 * half) {
                for i in base..base + half {
                    let (a, b) = (v[i], v[i + half]);
                    for k in 0..3 {
                        v[i][k] = a[k] + b[k];
                        v[i + half][k] = a[k] - b[k];
                    }
                }
            }
        }
        let signs = [1., -1., 1., 1., -1., 1., 1., -1.];
        for (i, line) in self.lines.iter_mut().enumerate() {
            line.ring[line.index] = from_fn(|b| {
                let s = v[i][b] * (FRAC_1_SQRT_2 * 0.5) + signs[i] * self.feed[b] * input[b];
                if s.abs() < 1e-25 { 0. } else { s }
            });
            line.index += 1;
            if line.index == line.ring.len() {
                line.index = 0;
            }
        }
        output
    }
}
