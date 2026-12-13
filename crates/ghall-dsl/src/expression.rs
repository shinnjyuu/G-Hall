//! Lyrical timing is a bounded deformation of the absolute PPQ clock.
//! Never integrate tempo increments: bar loops must always have the same length.
use crate::{Clock, score::Note};
use ghall_dsp::{Action, Event, Expression, Performance, Touch, excitation_seed};
use std::f64::consts::TAU;

pub(crate) struct ExpressionPlanner {
    clock: Clock,
    seed: u32,
}

// Independent lanes, without traversal-dependent PRNG state.
fn bipolar(key: u32, lane: u32) -> f64 {
    let mut x = key ^ lane.wrapping_mul(0x9e37_79b9);
    x = (x ^ (x >> 16)).wrapping_mul(0x7feb_352d);
    x = (x ^ (x >> 15)).wrapping_mul(0x846c_a68b);
    (x ^ (x >> 16)) as i32 as f64 / 2147483648.
}

impl ExpressionPlanner {
    pub fn new(clock: Clock, seed: u32) -> Self {
        Self { clock, seed }
    }

    pub fn expand(&self, lab: &Performance, notes: &[Note<'_>]) -> Performance {
        let mut events = Vec::with_capacity(lab.events.len());
        let mut touches = Vec::with_capacity(notes.len());
        let mut start = 0;
        while start < notes.len() {
            let first = &notes[start];
            let mut end = start + 1;
            while end < notes.len()
                && notes[end].voice == first.voice
                && notes[end].tick == first.tick
            {
                end += 1;
            }
            let group = &notes[start..end];
            let name = &lab.instruments[first.source].id;
            let key = excitation_seed(self.seed, name, first.voice, first.tick, 0, 0);
            let phrase = (self.clock.bar_ticks as u64 * 4).min(self.clock.ticks());
            let t = (first.tick % phrase) as f64 / phrase as f64;
            let arc = (TAU * t).sin();
            let rubato = ((t - 0.66) / 0.3).clamp(0., 1.);
            let voice = bipolar(excitation_seed(self.seed, name, first.voice, 0, 0, 0), 1);
            let ms =
                (-8.2 * arc + 6.0 * rubato + 2.8 * voice + 3.6 * bipolar(key, 2)).clamp(-15., 15.);
            let nominal = self.clock.frame(first.tick);
            let stop = self.clock.frame(first.tick + first.duration as u64);
            let span = stop - nominal;
            let frames = |ms: f64| (ms * 0.001 * lab.rate as f64).round() as i64;
            let drift = frames(ms).clamp(-(span as i64 / 5), span as i64 / 5);
            let base = nominal.saturating_add_signed(drift);
            let roll = (frames(19. + 2.6 * bipolar(key, 3)) as u64)
                .min(span / 2 / (group.len() as u64).max(1));
            for (i, n) in group.iter().enumerate() {
                let note = (start + i) as u32;
                let rank = group.iter().filter(|x| x.pitch < n.pitch).count() as u64;
                let frame = base + rank * roll;
                let k = excitation_seed(self.seed, name, n.voice, n.tick, n.pitch, n.index);
                let seed =
                    excitation_seed(self.clock.seed, name, n.voice, n.tick, n.pitch, n.index);
                let contour =
                    0.055 * (TAU * (t - 0.12)).sin() + 0.018 * voice + 0.032 * bipolar(k, 4);
                let velocity = (n.velocity * (1.0 + contour.clamp(-0.08, 0.08)) as f32).min(1.);
                let on = Event {
                    frame,
                    note,
                    source: n.source,
                    action: Action::On {
                        pitch: n.pitch,
                        velocity,
                        seed,
                    },
                };
                let off = stop
                    .saturating_add_signed(drift)
                    .clamp(frame + 1, lab.score_frames);
                events.push(on);
                events.push(Event {
                    frame: off,
                    action: Action::Off,
                    ..on
                });
                touches.push(Touch {
                    pick_delta: (0.014 * arc + 0.017 * bipolar(k, 5)) as f32,
                    cents: (2.8 * bipolar(k, 6) + 0.55 * voice) as f32,
                    tension: 0.65 + 5.8 * velocity.powi(2),
                });
            }
            start = end;
        }
        events.sort_by_key(|e| (e.frame, matches!(e.action, Action::On { .. }), e.note));
        Performance {
            rate: lab.rate,
            score_frames: lab.score_frames,
            frames: lab.frames,
            instruments: lab.instruments.clone(),
            events,
            expression: Some(Expression {
                seed: self.seed,
                touches,
            }),
        }
    }
}
