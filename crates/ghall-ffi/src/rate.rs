//! Streaming windowed-sinc conversion. Integer phase is independent of callback
//! size. Equal rates take the bit-exact path and never pass through the FIR.
use ghall_dsp::Live;
use std::f64::consts::PI;

const TAPS: usize = 32;
const PHASES: usize = 512;
const CHUNK: usize = 256;
type Frame = [f32; 2];

pub struct Converter {
    input: u32,
    output: u32,
    phase: u32,
    pub energy: f32,
    kernel: Vec<[f32; TAPS]>,
    scratch: Vec<Frame>,
}

impl Converter {
    pub fn new(input: u32, output: u32) -> Self {
        let mut kernel = Vec::new();
        let mut scratch = Vec::new();
        if input != output {
            let cutoff = 0.92 * (output as f64 / input as f64).min(1.);
            for p in 0..PHASES {
                let mut weights: [f32; TAPS] = std::array::from_fn(|j| {
                    let x = j as f64 - (TAPS / 2 - 1) as f64 - p as f64 / PHASES as f64;
                    let w = 0.5 + 0.5 * (2. * PI * x / TAPS as f64).cos();
                    let sinc = if x == 0. {
                        cutoff
                    } else {
                        (PI * cutoff * x).sin() / (PI * x)
                    };
                    (sinc * w) as f32
                });
                let sum = weights.iter().sum::<f32>();
                for v in &mut weights {
                    *v /= sum;
                }
                kernel.push(weights);
            }
            let count = (CHUNK * input as usize).div_ceil(output as usize);
            scratch.resize(TAPS + count, [0.; 2]);
        }
        Self {
            input,
            output,
            phase: 0,
            energy: 0.,
            kernel,
            scratch,
        }
    }

    pub fn render(
        &mut self,
        live: &mut Live,
        out: &mut [Frame],
        frame: &mut u64,
        playing: &mut bool,
    ) -> u64 {
        if self.input == self.output {
            let t = live.process(out);
            self.energy = t.energy.into_iter().sum();
            *frame = t.frame;
            *playing = t.playing;
            return out.len() as u64;
        }
        let mut consumed = 0;
        for chunk in out.chunks_mut(CHUNK) {
            let n = ((self.phase + chunk.len() as u32 * self.input) / self.output) as usize;
            if n != 0 {
                let t = live.process(&mut self.scratch[TAPS..TAPS + n]);
                self.energy = t.energy.into_iter().sum();
                *frame = t.frame;
                *playing = t.playing;
            }
            let mut i = 0;
            for sample in chunk {
                self.phase += self.input;
                i += (self.phase / self.output) as usize;
                self.phase %= self.output;
                let weights = &self.kernel[self.phase as usize * PHASES / self.output as usize];
                let mut pair = [0.; 2];
                for (w, x) in weights.iter().zip(&self.scratch[i..i + TAPS]) {
                    pair[0] += w * x[0];
                    pair[1] += w * x[1];
                }
                *sample = pair;
            }
            self.scratch.copy_within(n..n + TAPS, 0);
            consumed += n as u64;
        }
        consumed
    }
}
