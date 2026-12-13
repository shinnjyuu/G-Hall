use crate::{PluckParams, voice::Attack};
use std::f64::consts::TAU;

pub fn frequency(midi: u8) -> f64 {
    440.0 * 2.0_f64.powf((midi as f64 - 69.0) / 12.0)
}

// 48 kHz / 27.5 Hz (A0) fits in 1746 samples.
const CAP: usize = 2048;
#[derive(Default)]
pub(crate) struct StringVoice {
    len: usize,
    idx: usize,
    age: u32,
    attack: f32,
    level: f32,
    frequency: f64,
    targets: [f32; 3],
    glide: u32,
    damp: f32,
    last: f32,
    allpass: f32,
    settling: u32,
    bend_target: f32,
    relax: f32,
    contact: Contact,
    prev_in: f32,
    prev_out: f32,
    gain: f32,
    release_gain: f32,
    released: bool,
}

impl StringVoice {
    pub fn start(&mut self, attack: Attack, buf: &mut [f32; CAP]) {
        let Attack {
            rate,
            params: mut p,
            pitch,
            velocity,
            seed,
            touch,
        } = attack;
        let mut f = frequency(pitch);
        self.contact = Contact::default();
        self.settling = 0;
        if let Some(t) = touch {
            p.pick = (p.pick + f64::from(t.pick_delta)).clamp(0.02, 0.98);
            f *= (f64::from(t.cents) / 1200.).exp2();
            self.contact = Contact::new(rate, seed);
        }
        self.frequency = f;
        self.glide = 0;
        let w = TAU * f / rate as f64;
        // H(z) = (1-d) + d z^-1. Compensate its phase at the fundamental.
        let re = 1.0 - p.damp + p.damp * w.cos();
        let im = p.damp * w.sin();
        let delay = rate as f64 / f - im.atan2(re) / w;
        // Choose the shortest integer path once. Relax the allpass phase
        // towards the steady pitch without ever moving the write head.
        let attack_delay = match touch {
            Some(t) => rate as f64 / (f * (f64::from(t.tension) / 1200.).exp2()) - im.atan2(re) / w,
            None => delay,
        };
        self.len = attack_delay.floor() as usize;
        let frac = attack_delay.fract();
        // First-order allpass, exact fractional phase at w, unity magnitude.
        let k = (0.5 * w * frac).tan() / (0.5 * w).tan();
        self.allpass = if frac < 1e-5 {
            1.
        } else {
            ((1. - k) / (1. + k)) as f32
        };
        if touch.is_some() {
            let target = (0.5 * w * (delay - self.len as f64)).tan() / (0.5 * w).tan();
            self.bend_target = ((1. - target) / (1. + target)) as f32;
            self.relax = 1. - (-1. / (0.018 * rate as f32)).exp();
            self.settling = rate / 6;
        }
        self.damp = p.damp as f32;
        self.gain = (10f64.powf(-3.0 / (p.decay_s * f)) / re.hypot(im)).min(0.99999) as f32;
        self.release_gain = 10f64.powf(-3.0 / (0.55 * f)) as f32;
        // The finger pad spreads a soft pluck over a longer contact time.
        let onset = if touch.is_some() {
            0.0038 - 0.0019 * velocity
        } else {
            0.0012
        };
        self.attack = 1.0 / (onset * rate as f32);
        self.level = velocity * p.gain;
        self.released = false;
        self.idx = 0;
        self.age = 0;

        // Displaced string plus a pick-position comb on a short, softened noise burst.
        let mut state = seed.max(1);
        let mut noise = [0f32; CAP];
        let mut low = 0.;
        for n in &mut noise[..self.len] {
            state ^= state << 13;
            state ^= state >> 17;
            state ^= state << 5;
            let white = state as i32 as f32 / 2147483648.;
            low += (0.26 + 0.4 * velocity) * (white - low);
            *n = low;
        }
        let offset = ((p.pick * self.len as f64).round() as usize).clamp(1, self.len - 1);
        let brightness = if touch.is_some() {
            0.135 + 0.32 * velocity * velocity
        } else {
            0.25 + 0.42 * velocity
        };
        for i in 0..self.len {
            let x = i as f64 / self.len as f64;
            let triangle = (x / p.pick).min((1. - x) / (1. - p.pick));
            let comb = noise[i] - noise[(i + self.len - offset) % self.len];
            buf[i] = (triangle * 2. - 1.) as f32 + brightness * comb;
        }
        self.last = buf[self.len - 1];
        self.prev_in = self.last;
        self.prev_out = self.last;
    }

    // Pick position belongs to the *next* excitation. Existing strings change
    // level and loss continuously without replacing their delay line.
    pub fn adjust(&mut self, rate: u32, old: PluckParams, new: PluckParams) {
        let f = self.frequency;
        let w = TAU * f / rate as f64;
        let mag = (1. - new.damp + new.damp * w.cos()).hypot(new.damp * w.sin());
        let mut g = (10f64.powf(-3. / (new.decay_s * f)) / mag).min(0.99999) as f32;
        if self.released {
            g = g.min(self.release_gain);
        }
        let level = if self.glide > 0 {
            self.targets[0]
        } else {
            self.level
        };
        self.targets = [level * (new.gain / old.gain), new.damp as f32, g];
        self.glide = rate / 50;
    }

    pub fn step(&mut self, buf: &mut [f32; CAP]) -> f32 {
        if self.glide > 0 {
            let step = 1. / self.glide as f32;
            self.level += (self.targets[0] - self.level) * step;
            self.damp += (self.targets[1] - self.damp) * step;
            self.gain += (self.targets[2] - self.gain) * step;
            self.glide -= 1;
        }
        if self.settling > 0 {
            self.allpass += (self.bend_target - self.allpass) * self.relax;
            self.settling -= 1;
        }
        let x = buf[self.idx];
        let y = x + self.damp * (self.last - x);
        self.last = x;
        let z = if self.allpass == 1. {
            y
        } else {
            self.allpass * (y - self.prev_out) + self.prev_in
        };
        self.prev_in = y;
        self.prev_out = z;
        buf[self.idx] = z * self.gain;
        self.idx += 1;
        if self.idx == self.len {
            self.idx = 0;
        }
        self.age += 1;
        let x = if self.contact.remaining > 0 {
            x + self.contact.tick()
        } else {
            x
        };
        x * self.level * (self.age as f32 * self.attack).min(1.)
    }

    pub fn release(&mut self) {
        self.released = true;
        self.gain = self.gain.min(self.release_gain);
        self.targets[2] = self.targets[2].min(self.release_gain);
    }
}

pub(crate) fn white(state: &mut u32) -> f32 {
    *state ^= *state << 13;
    *state ^= *state >> 17;
    *state ^= *state << 5;
    *state as i32 as f32 / 2147483648.
}

// A short, band-limited scrape at the string, before the body and room.
#[derive(Default)]
struct Contact {
    state: u32,
    remaining: u32,
    slow: f32,
    fast: f32,
    envelope: f32,
    decay: f32,
}
impl Contact {
    fn new(rate: u32, seed: u32) -> Self {
        Self {
            state: (seed ^ 0xfec1_1095).max(1),
            remaining: rate / 40,
            envelope: 0.021,
            decay: (-1. / (0.0032 * rate as f32)).exp(),
            ..Self::default()
        }
    }
    fn tick(&mut self) -> f32 {
        let w = white(&mut self.state);
        self.fast += 0.56 * (w - self.fast);
        self.slow += 0.14 * (w - self.slow);
        self.remaining -= 1;
        self.envelope *= self.decay;
        self.envelope * (self.fast - self.slow)
    }
}

// Parallel damped soundboard modes. Each section is a unity-peak bandpass.
#[derive(Clone, Copy)]
pub(crate) struct Mode {
    a1: f32,
    a2: f32,
    b: f32,
    s1: f32,
    s2: f32,
}
impl Mode {
    pub(crate) fn new(rate: u32, hz: f64, q: f64, level: f64) -> Self {
        let w = TAU * hz / rate as f64;
        let a = w.sin() / (2. * q);
        Self {
            a1: (2. * w.cos() / (1. + a)) as f32,
            a2: ((a - 1.) / (a + 1.)) as f32,
            b: (level * a / (1. + a)) as f32,
            s1: 0.,
            s2: 0.,
        }
    }
    pub(crate) fn step(&mut self, x: f32) -> f32 {
        if x == 0. && self.s1.abs() < 1e-23 && self.s2.abs() < 1e-23 {
            self.s1 = 0.;
            self.s2 = 0.;
            return 0.;
        }
        let y = self.b * x + self.s1;
        self.s1 = self.a1 * y + self.s2;
        self.s2 = self.a2 * y - self.b * x;
        y
    }
}
pub(crate) struct Body([Mode; 5]);
impl Body {
    pub fn new(rate: u32) -> Self {
        Self(
            [
                (108., 5., 0.36),
                (184., 6., 0.38),
                (295., 5., 0.30),
                (520., 4., 0.22),
                (1260., 3., 0.15),
            ]
            .map(|(hz, q, a)| Mode::new(rate, hz, q, a)),
        )
    }
    pub fn step(&mut self, x: f32) -> f32 {
        self.0.iter_mut().fold(x * 0.78, |sum, m| sum + m.step(x))
    }
}

/// An isolated sustained note with the same waveguide and body as the mixer.
pub fn single_note(rate: u32, params: PluckParams, pitch: u8, seed: u32, out: &mut [f32]) {
    let mut string = StringVoice::default();
    let mut body = Body::new(rate);
    let mut buf = [0.; CAP];
    string.start(
        Attack {
            rate,
            params,
            pitch,
            velocity: 1.,
            seed,
            touch: None,
        },
        &mut buf,
    );
    for s in out {
        *s = body.step(string.step(&mut buf));
    }
}

#[cfg(test)]
mod tests {
    use super::Contact;

    #[test]
    fn finger_noise_is_short_bounded_and_decays() {
        for rate in [44100, 48000, 96000] {
            let mut noise = Contact::new(rate, 42);
            let n = noise.remaining;
            let samples: Vec<_> = (0..n).map(|_| noise.tick().abs()).collect();
            let peak = samples.iter().copied().fold(0., f32::max);
            assert!((0.001..0.025).contains(&peak));
            assert!(
                samples[4 * samples.len() / 5..]
                    .iter()
                    .all(|&x| x < peak * 0.01)
            );
            assert_eq!((noise.remaining, n), (0, rate / 40));
        }
    }
}
