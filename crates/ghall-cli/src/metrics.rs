use ghall_dsp::{
    Counters, Engine, Key, Layer, Mic, Pattern, PluckParams, RenderPlan, Room, SPEED, Spatializer,
    Vec3, distance, frequency, single_note,
};
use std::f64::consts::TAU;

pub fn db(x: f64) -> f64 {
    20. * x.max(1e-15).log10()
}
pub struct Levels {
    pub peak: f64,
    pub rms: f64,
    pub counts: Counters,
}

pub fn levels(plan: &RenderPlan) -> Levels {
    let mut engine = Engine::prepare(plan);
    let mut peak = 0f64;
    let mut energy = 0.;
    let mut remaining = plan.performance.frames;
    let mut block = [[0.; 2]; 128];
    while remaining > 0 {
        let n = remaining.min(128) as usize;
        engine.process_raw(Layer::Final, &mut block[..n]);
        for &s in block[..n].iter().flatten() {
            peak = peak.max(s.abs() as f64);
            energy += (s as f64).powi(2);
        }
        remaining -= n as u64;
    }
    Levels {
        peak,
        rms: (energy / (plan.performance.frames as f64 * 2.)).sqrt(),
        counts: engine.counters,
    }
}

/// Normalized correlation of an actual dry sustained note, then a sub-sample
/// parabola around the maximum within a quarter octave of the expected period.
pub fn cents(rate: u32, p: PluckParams, pitch: u8) -> Option<f64> {
    let mut s = vec![0.; rate as usize / 2];
    single_note(rate, p, pitch, 42, &mut s);
    estimate_cents(&s, rate, pitch)
}

fn estimate_cents(samples: &[f32], rate: u32, pitch: u8) -> Option<f64> {
    let s = &samples[rate as usize / 10..];
    let target = rate as f64 / frequency(pitch);
    let lo = (target * 0.84) as usize;
    let hi = (target * 1.19).ceil() as usize;
    let corr = |lag: usize| {
        let (mut aa, mut bb, mut ab) = (0., 0., 0.);
        for (&x, &y) in s.iter().zip(&s[lag..]) {
            let (x, y) = (x as f64, y as f64);
            aa += x * x;
            bb += y * y;
            ab += x * y;
        }
        ab / (aa * bb).sqrt().max(1e-25)
    };
    let (i, c) = (lo..=hi)
        .map(|i| (i, corr(i)))
        .max_by(|a, b| a.1.total_cmp(&b.1))?;
    if c < 0.8 || i == lo || i == hi {
        return None;
    }
    let (l, r) = (corr(i - 1), corr(i + 1));
    let delta = 0.5 * (l - r) / (l - 2. * c + r);
    let error = 1200. * (target / (i as f64 + delta)).log2();
    error.is_finite().then_some(error)
}

fn probe(rate: u32, room: &Room, src: Vec3, recv: Vec3) -> Spatializer {
    let key = |pos| Key {
        frame: 0,
        pos,
        rot: [0.; 3],
    };
    let mic = Mic {
        id: String::new(),
        pattern: Pattern::Omni,
        keys: vec![key(recv)],
    };
    Spatializer::prepare(rate, room, &mic, [[key(src)].as_slice()])
}

pub struct Direct {
    pub distance: f64,
    pub arrival: usize,
    pub expected: f64,
    pub gain_db: f64,
}
/// On-axis omni calibration isolates geometric attenuation from the mic pattern.
pub fn direct(rate: u32, room: &Room, src: Vec3, recv: Vec3) -> Direct {
    let mut space = probe(rate, room, src, recv);
    let distance = distance(src, recv);
    let expected = distance * rate as f64 / SPEED;
    let (mut arrival, mut peak, mut sum) = (0, 0., 0.);
    for i in 0..expected.ceil() as usize + 512 {
        let x = space.step(&[if i == 0 { 1. } else { 0. }]).direct[0] as f64;
        if x.abs() > peak {
            arrival = i;
            peak = x.abs();
        }
        sum += x;
    }
    Direct {
        distance,
        arrival,
        expected,
        gain_db: db(sum.abs()),
    }
}

// 1 kHz octave. Butterworth HP and LP, six poles per edge. The steeper
// skirts isolate the mid decay even with a longer low-frequency tail.
struct Section {
    b: f64,
    sign: f64,
    a1: f64,
    a2: f64,
    state: [f64; 2],
}

impl Section {
    fn octave(rate: u32) -> [Self; 6] {
        std::array::from_fn(|i| {
            let (sign, hz) = if i < 3 {
                (-1., 1000. / 2f64.sqrt())
            } else {
                (1., 1000. * 2f64.sqrt())
            };
            let w = TAU * hz / rate as f64;
            let alpha = w.sin() * (TAU * ((2 * (i % 3) + 1) as f64) / 24.).cos();
            Self {
                b: (1. - sign * w.cos()) / (2. * (1. + alpha)),
                sign,
                a1: 2. * w.cos() / (1. + alpha),
                a2: (alpha - 1.) / (1. + alpha),
                state: [0.; 2],
            }
        })
    }
    fn step(&mut self, x: f64) -> f64 {
        let y = self.b * x + self.state[0];
        self.state[0] = self.a1 * y + 2. * self.sign * self.b * x + self.state[1];
        self.state[1] = self.a2 * y + self.b * x;
        y
    }
}

/// Unit impulse into the actual late return. The fixed delay and the six
/// discrete echoes are excluded from the fit of the diffuse-field decay.
pub fn mid_t20(rate: u32, room: &Room) -> Option<f64> {
    let [_, h, d] = room.size;
    let mut space = probe(rate, room, [0., h / 2., -d / 8.], [0., h / 2., 0.]);
    let seconds = (1.6 * room.decay().rt60[1] + 0.4).clamp(1., 12.);
    let mut energy = Vec::with_capacity((seconds * rate as f64) as usize);
    let mut filters = Section::octave(rate);
    for i in 0..(seconds * rate as f64) as usize {
        let mut x = space.step(&[if i == 0 { 1. } else { 0. }]).late[0] as f64;
        for filter in &mut filters {
            x = filter.step(x);
        }
        energy.push(x * x);
    }
    schroeder_t20(&mut energy, rate)
}

fn schroeder_t20(energy: &mut [f64], rate: u32) -> Option<f64> {
    let mut total = 0.;
    for e in energy.iter_mut().rev() {
        total += *e;
        *e = total;
    }
    if !total.is_finite() || total <= 0. {
        return None;
    }
    let (mut n, mut sx, mut sy, mut sxx, mut sxy) = (0., 0., 0., 0., 0.);
    for (i, &e) in energy.iter().enumerate() {
        let y = 10. * (e / total).log10();
        if y < -25. {
            break;
        }
        if y <= -5. {
            let x = i as f64 / rate as f64;
            n += 1.;
            sx += x;
            sy += y;
            sxx += x * x;
            sxy += x * y;
        }
    }
    let slope = (n * sxy - sx * sy) / (n * sxx - sx * sx);
    (n >= 20. && slope.is_finite() && slope < 0.).then_some(-60. / slope)
}

#[cfg(test)]
mod tests {
    use super::*;
    const M1: &str = include_str!("../../../examples/m1.ghall");

    #[test]
    fn a3_a4_a5_within_five_cents() {
        let p = ghall_dsl::compile(M1).unwrap();
        let params = p.plans[0].performance.instruments[0].params;
        for rate in [44100, 48000] {
            for midi in [57, 69, 81] {
                let err = cents(rate, params, midi).unwrap();
                assert!(err.abs() <= 5., "{midi} @ {rate} Hz, {err} cents");
            }
        }
    }
    #[test]
    fn live_stable_pitch_tracks_the_planned_deviation() {
        let source = include_str!("../../../examples/recital.ghall");
        let header = source.split_once("voice lead").unwrap().0;
        for (name, midi) in [("A3", 57), ("A4", 69), ("A5", 81)] {
            let text = format!(
                "{header}voice lead inst=harp vel=0.95\nbar lead 1 | {name}:w |\nbar lead 2 | R:w |\nbar lead 3 | R:w |\nbar lead 4 | R:w |\nbatch rooms=hall mics=near\n"
            );
            let project = ghall_dsl::compile(&text).unwrap();
            let plan = &project.plans[0];
            let touch = &plan.performance.expression.as_ref().unwrap().touches[0];
            let mut engine = Engine::prepare(plan);
            let mut buf = vec![[0.; 2]; 24000];
            engine.process(Layer::Dry, &mut buf);
            let mono = buf.into_iter().map(|s| s[0]).collect::<Vec<_>>();
            let measured = estimate_cents(&mono, 48000, midi).unwrap();
            println!(
                "{name} Live stable {measured:.3} cents, planned {:.3}",
                touch.cents
            );
            assert!(measured.abs() < 5. && (measured - f64::from(touch.cents)).abs() < 1.0);
        }
    }
    #[test]
    fn static_direct_arrival_and_distance_gain() {
        let p = ghall_dsl::compile(M1).unwrap();
        for group in p.plans.as_chunks::<3>().0 {
            let mut prev = None;
            for plan in group {
                let d = direct(
                    48000,
                    &plan.room,
                    plan.performance.instruments[0].keys[0].pos,
                    plan.mic.keys[0].pos,
                );
                assert!((d.expected - d.arrival as f64).abs() <= 1.);
                if let Some(gain) = prev {
                    let drop: f64 = d.gain_db - gain;
                    assert!((drop + 6.02).abs() <= 0.2);
                }
                prev = Some(d.gain_db);
            }
        }
    }
    #[test]
    fn hall_and_studio_impulse_t20() {
        let p = ghall_dsl::compile(M1).unwrap();
        for rate in [44100, 48000] {
            for plan in p.plans.iter().step_by(3) {
                let room = &plan.room;
                let measured = mid_t20(rate, room).unwrap();
                let predicted = room.decay().rt60[1];
                assert!(
                    (measured / predicted - 1.).abs() <= 0.15,
                    "{} @ {rate} Hz {measured} vs {predicted}",
                    room.id
                );
            }
        }
    }
    #[test]
    fn schroeder_recovers_known_exponential() {
        let mut e: Vec<f64> = (0..96000)
            .map(|i| 10f64.powf(-6. * i as f64 / 48000.))
            .collect();
        assert!((schroeder_t20(&mut e, 48000).unwrap() - 1.).abs() < 1e-5);
        assert_eq!(schroeder_t20(&mut [0.; 1024], 48000), None);
    }
}
