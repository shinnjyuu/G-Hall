//! Deterministic sample-domain synthesis and room propagation. No host I/O.
mod fdn;
mod live;
pub use live::{Live, Telemetry, Transport};
mod orchestra;
mod plan;
mod pluck;
mod space;
mod voice;

pub use fdn::{Decay, SPEED};
pub use plan::*;
use pluck::Body;
pub use pluck::{frequency, single_note};
pub use space::{Field, Spatializer, distance, history_capacity};
use std::sync::Arc;
use voice::{Attack, Voice};

pub const MAX_VOICES: usize = 64;

#[derive(Default, Debug)]
pub struct Counters {
    pub non_finite: u64,
    pub nan: u64,
    pub infinite: u64,
    pub clipping: u64,
    pub stolen: u64,
}

struct Air {
    seed: u32,
    low: f32,
    high: f32,
    level: f32,
}
impl Air {
    // Filtered air at the stage, propagated through the same direct path,
    // reflections and FDN as the strings. Fade before the offline tail.
    fn tick(&mut self, active: bool) -> f32 {
        self.level += 0.0008 * (if active { 0.00073 } else { 0. } - self.level);
        let w = pluck::white(&mut self.seed);
        self.low += 0.092 * (w - self.low);
        self.high += 0.007 * (w - self.high);
        (self.low - self.high) * self.level
    }
}

struct Synth {
    air: Option<Air>,
    score: Arc<Performance>,
    params: Vec<PluckParams>,
    event: usize,
    frame: u64,
    voices: Vec<Voice>,
    active: u64,
    bodies: Vec<Body>,
    mix: Vec<f32>,
}
impl Synth {
    fn new(score: Arc<Performance>) -> Self {
        let n = score.instruments.len();
        Self {
            air: score.expression.as_ref().map(|e| Air {
                seed: (e.seed ^ 0x8ba2_f609).max(1),
                low: 0.,
                high: 0.,
                level: 0.,
            }),
            params: score.instruments.iter().map(|i| i.params).collect(),
            voices: (0..MAX_VOICES).map(|_| Voice::new()).collect(),
            active: 0,
            bodies: (0..n).map(|_| Body::new(score.rate)).collect(),
            mix: vec![0.; n],
            event: 0,
            frame: 0,
            score,
        }
    }
    fn dispatch(&mut self, event: Event, counters: &mut Counters) {
        match event.action {
            Action::Off => {
                if let Some(v) = self
                    .voices
                    .iter_mut()
                    .find(|v| !v.released && v.note == Some(event.note))
                {
                    v.release();
                }
            }
            Action::On {
                pitch,
                velocity,
                seed,
            } => {
                let idx = self
                    .voices
                    .iter()
                    .position(|v| v.note.is_none())
                    .unwrap_or_else(|| {
                        counters.stolen += 1;
                        self.voices
                            .iter()
                            .enumerate()
                            .min_by_key(|(_, v)| (!v.released, v.energy.to_bits()))
                            .unwrap()
                            .0
                    });
                let v = &mut self.voices[idx];
                v.source = event.source;
                v.note = Some(event.note);
                let touch = self
                    .score
                    .expression
                    .as_ref()
                    .and_then(|e| e.touches.get(event.note as usize))
                    .copied();
                v.start(
                    self.score.instruments[event.source].model,
                    Attack {
                        rate: self.score.rate,
                        params: self.params[event.source],
                        pitch,
                        velocity,
                        seed,
                        touch,
                    },
                );
                self.active |= 1 << idx;
            }
        }
    }

    fn step(&mut self, advance: bool, counters: &mut Counters) {
        if advance {
            while let Some(&e) = self.score.events.get(self.event) {
                if e.frame > self.frame {
                    break;
                }
                self.dispatch(e, counters);
                self.event += 1;
            }

            self.frame += 1;
        }
        self.mix.fill(0.);
        let mut mask = self.active;
        while mask != 0 {
            let i = mask.trailing_zeros() as usize;
            mask &= mask - 1;
            let v = &mut self.voices[i];
            self.mix[v.source] += v.step();
            if v.note.is_none() {
                self.active &= !(1 << i);
            }
        }
        for ((body, x), inst) in self
            .bodies
            .iter_mut()
            .zip(&mut self.mix)
            .zip(&self.score.instruments)
        {
            if inst.model == Model::Pluck {
                *x = body.step(*x);
            }
        }
        if let Some(air) = &mut self.air {
            self.mix[0] += air.tick(advance && self.frame <= self.score.score_frames);
        }
    }
}

pub struct Engine {
    synth: Synth,
    space: Spatializer,
    pub counters: Counters,
}
impl Engine {
    pub fn prepare(plan: &RenderPlan) -> Self {
        let score = &plan.performance;
        let sources = score.instruments.iter().map(|i| i.keys.as_slice());
        Self {
            space: Spatializer::prepare(score.rate, &plan.room, &plan.mic, sources),
            synth: Synth::new(Arc::clone(score)),
            counters: Counters::default(),
        }
    }

    /// Bounded, allocation-free playback. Counters always observe pre-ceiling values.
    pub fn process(&mut self, layer: Layer, out: &mut [[f32; 2]]) {
        self.process_raw(layer, out);
        for x in out.iter_mut().flatten() {
            *x = x.clamp(-1., 1.);
        }
    }

    /// Offline metering and floating-point export retain finite over-range values.
    pub fn process_raw(&mut self, layer: Layer, out: &mut [[f32; 2]]) {
        for frame in out {
            self.synth.step(true, &mut self.counters);
            let field = self.space.step(&self.synth.mix);
            *frame = field.select(layer, self.synth.mix.iter().sum());
            self.counters.guard(frame);
        }
    }
}
impl Counters {
    fn guard(&mut self, frame: &mut [f32; 2]) {
        for s in frame {
            if !s.is_finite() {
                self.non_finite += 1;
                if s.is_nan() {
                    self.nan += 1;
                } else {
                    self.infinite += 1;
                }
                *s = 0.;
            } else if s.abs() >= 1. {
                self.clipping += 1;
            }
        }
    }
}
