//! Modal bronze, a two-segment bowed string and a jet-driven open tube.
//! All tuning and filter coefficients are determined at the attack.
use crate::{
    pluck::{Mode, white},
    voice::{Attack, Lines},
};
use std::f64::consts::TAU;

// Relative to the prime. The nearly degenerate pairs describe slight
// asymmetry of the casting. Each pair beats at a different rate.
const BRONZE: [(f64, f64, f64); 20] = [
    (0.5, 0.44, 1.00),      // hum
    (1., 0.56, 0.94),       // prime
    (1.189207, 0.44, 0.89), // tierce
    (1.4983, 0.21, 0.65),   // quint
    (2., 0.62, 0.85),       // nominal
    (2.39, 0.16, 0.62),
    (2.74, 0.22, 0.57),
    (3.006, 0.29, 0.72),
    (3.76, 0.26, 0.61),
    (4.075, 0.32, 0.62),
    (4.93, 0.31, 0.53),
    (5.61, 0.28, 0.52),
    (6.84, 0.37, 0.45),
    (8.13, 0.28, 0.38),
    (1.0027, 0.20, 0.83),
    (2.0064, 0.22, 0.75),
    (4.103, 0.22, 0.48),
    (10.21, 0.28, 0.31),
    (12.77, 0.31, 0.21),
    (15.78, 0.35, 0.16),
];

// Coupled-form second-order resonators: no loss of pitch resolution at
// the bottom of the bell. Pole magnitudes are strictly less than one.
pub type Bell = Modes<20>;
pub struct Gamelan {
    bars: Modes<12>,
    mute: f32,
}

pub struct Modes<const N: usize> {
    x: [f32; N],
    y: [f32; N],
    re: [f32; N],
    im: [f32; N],
    hammer: f32,
    rise: f32,
}
impl<const N: usize> Modes<N> {
    fn silent(rise: f32) -> Self {
        Self {
            x: [0.; N],
            y: [0.; N],
            re: [0.; N],
            im: [0.; N],
            hammer: 0.,
            rise,
        }
    }
    fn set(&mut self, i: usize, hz: f64, rate: f64, decay: f64, level: f32) {
        if hz >= rate * 0.45 {
            return;
        }
        let radius = 10_f64.powf(-3. / (rate * decay));
        let (s, c) = (TAU * hz / rate).sin_cos();
        self.re[i] = (radius * c) as f32;
        self.im[i] = (radius * s) as f32;
        self.y[i] = level;
    }
}
impl Bell {
    pub fn strike(a: Attack, mallet: f32, inharm: f32) -> Self {
        let mut bell = Self::silent(1. / (a.rate as f32 * (0.0028 - 0.0023 * mallet)));
        let stiffness = inharm as f64;
        let hardness = mallet as f64 * (0.55 + 0.45 * a.velocity as f64);
        let rate = a.rate as f64;
        for (i, (ratio, gain, life)) in BRONZE.into_iter().enumerate() {
            let warp = match i {
                0 | 1 | 4 => 0.,
                14 | 15 => 0.003 * stiffness,
                _ => stiffness * (ratio - 1.) * 0.006,
            };
            let freq = a.hz() * ratio * (1. + warp);
            if freq > rate * 0.45 {
                continue;
            }
            let radius = 10f64
                .powf(-3. * (1. + a.params.damp * ratio * 0.19) / (rate * a.params.decay_s * life));
            let (s, c) = (TAU * freq / rate).sin_cos();
            bell.re[i] = (radius * c) as f32;
            bell.im[i] = (radius * s) as f32;
            let weight = 1. / (1. + (ratio / (3.4 + 12. * hardness)).powi(2));
            bell.y[i] = (gain * weight) as f32 * a.velocity * a.params.gain;
        }
        bell
    }
}
impl<const N: usize> Modes<N> {
    pub fn step(&mut self, age: u32) -> f32 {
        // High modes can die seconds before the hum. Silence both states
        // far below the noise floor before subnormal arithmetic slows a block.
        if age & 127 == 0 {
            for i in 0..N {
                if self.x[i].abs() + self.y[i].abs() < 1e-23 {
                    self.x[i] = 0.;
                    self.y[i] = 0.;
                }
            }
        }
        let mut sum = 0.;
        for i in 0..N {
            let (x, y) = (self.x[i], self.y[i]);
            self.x[i] = x * self.re[i] + y * self.im[i];
            self.y[i] = y * self.re[i] - x * self.im[i];
            sum += self.x[i];
        }
        self.hammer = (self.hammer + self.rise).min(1.);
        sum * self.hammer
    }
}

#[inline]
fn tap(line: &[f32; 2048], cursor: usize, delay: f32) -> f32 {
    let whole = delay as usize;
    let offset = cursor.wrapping_sub(whole);
    let a = line[offset & 2047];
    a + (delay - whole as f32) * (line[offset.wrapping_sub(1) & 2047] - a)
}

struct Gate {
    attack: f32,
    release: f32,
    level: f32,
    position: f32,
}
impl Gate {
    fn new(a: Attack, attack_s: f32) -> Self {
        let release = 10f64.powf(-3. / (a.rate as f64 * a.params.decay_s.min(3.))) as f32;
        Self {
            attack: 1. / (a.rate as f32 * attack_s),
            release,
            level: a.velocity * a.params.gain,
            position: 0.,
        }
    }
    #[inline]
    fn tick(&mut self, off: bool) -> f32 {
        if off {
            self.level *= self.release;
        } else {
            self.position = (self.position + self.attack).min(1.);
        }
        self.level * self.position * self.position * (3. - 2. * self.position)
    }
}

pub struct Bow {
    gate: Gate,
    period: f32,
    fraction: f32,
    pressure: f32,
    cursor: usize,
    phase: f32,
    slip: f32,
    seed: u32,
    rosin: f32,
    drift: f32,
    vibrato: f32,
    bow_phase: f32,
    bow_speed: f32,
    rate: f32,
    depth: f32,
    swell: f32,
    bridge: f32,
    bridge_loss: f32,
    radiation: f32,
    tone: f32,
    wood: [Mode; 5],
}
impl Bow {
    pub fn new(a: Attack, pressure: f32, position: f32) -> Self {
        let hz = a.hz();
        let size = (hz / 200.).powf(0.28).clamp(0.66, 1.43);
        let mut seed = a.seed.max(1);
        let fraction = (position + a.touch.map_or(0., |t| t.pick_delta * 0.25)).clamp(0.06, 0.34);
        let soft = a.params.damp as f32;
        let live = a.touch.is_some();
        let mut motion = seed ^ 0x683a_b115;
        Self {
            gate: Gate::new(a, 0.055 + 0.075 * (1. - a.velocity) + 0.032 / size as f32),
            period: a.rate as f32 / hz as f32,
            fraction,
            pressure,
            cursor: 0,
            phase: if live { white(&mut motion).abs() } else { 0. },
            // Each stand takes a slightly different length of bow. Keep the
            // pressure envelope free of discontinuities at the change of bow.
            bow_phase: 0.055 * white(&mut motion).abs(),
            bow_speed: (0.335 + 0.09 * white(&mut motion)) / a.rate as f32,
            slip: 0.,
            rosin: 0.,
            drift: 0.,
            vibrato: white(&mut seed).abs(),
            rate: (5.05 + 0.61 * white(&mut seed)) / a.rate as f32,
            depth: if a.touch.is_some() {
                (0.0051 + 0.0016 * white(&mut seed)) * size as f32
            } else {
                0.
            },
            swell: 0.,
            seed,
            bridge: 0.,
            bridge_loss: 0.21 + soft * 0.33,
            radiation: 0.,
            tone: (1. - (-TAU * (2600. + 1900. * pressure as f64) * size / a.rate as f64).exp())
                as f32,
            wood: [
                (216., 4.3, 0.52),
                (443., 4.8, 0.41),
                (681., 4.8, 0.23),
                (1280., 3.2, 0.19),
                (2480., 2.8, 0.29),
            ]
            .map(|(f, q, g)| Mode::new(a.rate, f * size, q, g)),
        }
    }
    pub fn step(&mut self, lines: &mut Lines, off: bool) -> f32 {
        // Slowly vary the propagation time of both segments together. The
        // smooth bipolar LFO has zero mean and only enters after the attack.
        self.vibrato += self.rate;
        if self.vibrato >= 1. {
            self.vibrato -= 1.;
        }
        self.swell += (1. - self.swell) * 0.000102;
        let v = 4. * (self.vibrato - 0.5);
        let period = self.period * (1. + self.depth * self.swell * v * (2. - v.abs()));
        let grain = white(&mut self.seed);
        self.drift += 0.00045 * (grain - self.drift);
        let point =
            (self.fraction + 0.085 * self.drift + 0.018 * (1. - self.swell)).clamp(0.05, 0.37);
        let short = period * point;
        let nut = -0.966 * tap(&lines[0], self.cursor, period - short);
        let from_bridge = tap(&lines[1], self.cursor, (short - self.bridge_loss).max(1.));
        let bridge = -0.935 * (from_bridge + self.bridge_loss * (self.bridge - from_bridge));
        self.bridge = from_bridge;
        // Helmholtz corner: the return slip occupies the bow-to-bridge
        // fraction of each cycle. Velocity difference determines how much
        // force the hairs transmit. Above breakaway friction falls off.
        self.phase += 1. / period;
        if self.phase >= 1. {
            self.phase -= 1.;
        }
        let slipping = if self.phase < point {
            -1.
        } else {
            point / (1. - point)
        };
        self.slip += self.tone * (slipping - self.slip);
        self.rosin += 0.37 * (grain - self.rosin);
        let delta =
            self.slip + (0.035 + 0.043 * (1. - self.swell)) * self.rosin - 0.41 * (nut + bridge);
        let friction = 1. / (1. + (1.85 - 1.2 * self.pressure) * delta * delta);
        let force = delta * (0.28 + 0.56 * friction);
        // Passive end losses, bounded contact velocity and a stop on both
        // outgoing waves make the feedback safe even at maximum pressure.
        lines[0][self.cursor] = (bridge + force).clamp(-1.4, 1.4);
        lines[1][self.cursor] = (nut + force).clamp(-1.4, 1.4);
        self.cursor = (self.cursor + 1) & 2047;
        let input = from_bridge - bridge;
        self.radiation += self.tone * (input - self.radiation);
        let x = self.radiation;
        let body = self.wood.iter_mut().fold(0.45 * x, |y, m| y + m.step(x));
        let mut phrasing = 1.;
        if self.depth != 0. {
            self.bow_phase += self.bow_speed;
            if self.bow_phase >= 1. {
                self.bow_phase -= 1.;
            }
            let u = self.bow_phase;
            phrasing = 0.85 + 0.84 * u * (1. - u);
        }
        self.gate.tick(off)
            * phrasing
            * body
            * (0.76 + 0.12 * self.swell + self.drift * 1.65 + self.depth * 7. * v * (2. - v.abs()))
    }
}

pub struct Flute {
    gate: Gate,
    cursor: usize,
    seed: u32,
    jet: f32,
    bore: f32,
    pressure: f32,
    edge: f32,
    noise: f32,
    turbulence: f32,
    breath_phase: f32,
    breath_rate: f32,
    flutter: f32,
    air_lp: f32,
    resonance: Mode,
    colour: f32,
}
impl Flute {
    pub fn new(a: Attack, breath: f32, jet: f32) -> Self {
        let hz = a.hz();
        let period = a.rate as f32 / hz as f32;
        // The linear jet and bore transit times sum to one period. A
        // unity-gain, zero-phase peak at the fundamental rejects overblowing.
        Self {
            gate: Gate::new(a, 0.038 + 0.051 * (1. - a.velocity)),
            cursor: 0,
            seed: a.seed.max(1),
            jet: period * jet,
            bore: period * (1. - jet),
            pressure: 0.,
            edge: 0.,
            noise: 0.,
            turbulence: 0.0046 + 0.0042 * breath,
            breath_phase: 0.,
            breath_rate: 4.45 / a.rate as f32,
            flutter: if a.touch.is_some() { 0.085 } else { 0. },
            air_lp: 0.,
            resonance: Mode::new(a.rate, hz, 2.7 + 1.2 * a.params.damp, 1.),
            colour: 0.085 + 0.15 * breath,
        }
    }
    pub fn step(&mut self, lines: &mut Lines, off: bool) -> f32 {
        let air = white(&mut self.seed);
        self.noise += 0.32 * (air - self.noise);
        self.air_lp += 0.065 * (self.noise - self.air_lp);
        let hiss = (self.noise - self.air_lp) * self.turbulence;
        self.breath_phase += self.breath_rate;
        if self.breath_phase >= 1. {
            self.breath_phase -= 1.;
        }
        let v = 4. * (self.breath_phase - 0.5);
        let pulse = 1. + self.flutter * v * (2. - v.abs());
        let reflected = tap(&lines[0], self.cursor, self.bore);
        let stream = tap(&lines[1], self.cursor, self.jet);
        self.pressure += 0.0017 * (1. - self.pressure);
        lines[1][self.cursor] = (reflected + 0.19 * self.pressure + hiss).clamp(-1., 1.);
        let u = stream - 0.19 * self.pressure;
        // Nonlinear jet deflection at the lip. Saturating cubic drives the
        // fundamental, the off-axis edge adds a soft second harmonic.
        let jet = (1.23 + self.colour) * u * (1. - u * u);
        let x = self.resonance.step(jet).clamp(-0.95, 0.95);
        lines[0][self.cursor] = x;
        self.cursor = (self.cursor + 1) & 2047;
        let edge = x + self.colour * (x * x - 0.15) + 0.035 * jet;
        self.edge += 0.001 * (edge - self.edge);
        self.gate.tick(off)
            * (pulse * (edge - self.edge) + (4.5 + 12. * (1. - self.pressure)) * hiss)
    }
}

impl Gamelan {
    // Two suspended bars straddle the written pitch. The separation is
    // absolute Hz at the fundamental, not the same cent offset in each octave.
    pub fn strike(a: Attack, mallet: f32, ombak_hz: f32) -> Self {
        let rate = a.rate as f64;
        let mut pair = Modes::silent(1. / (a.rate as f32 * (0.0024 - 0.002 * mallet)));
        let brightness = (mallet * (0.6 + 0.4 * a.velocity)) as f64;
        let fundamental = a.hz();
        // Flexural modes of a shaped key. Upper modes lose energy rapidly
        // to the suspension and contribute mainly to the mallet transient.
        let bars = [
            (1., 1., 1.),
            (2.69, 0.46, 0.59),
            (4.07, 0.23, 0.48),
            (5.43, 0.32, 0.36),
            (8.91, 0.22, 0.23),
            (12.86, 0.15, 0.15),
        ];
        for (k, (ratio, gain, life)) in bars.into_iter().enumerate() {
            let high = 1. / (1. + (ratio / (1.9 + 9. * brightness)).powi(2));
            let decay = a.params.decay_s * life / (1. + a.params.damp * (ratio - 1.) * 0.45);
            for j in 0..2 {
                let detune = (j as f64 - 0.5) * ombak_hz as f64;
                let level = (gain * high) as f32 * a.velocity * a.params.gain;
                pair.set(
                    k * 2 + j,
                    (fundamental + detune) * ratio,
                    rate,
                    decay,
                    level * if j == 0 { 0.65 } else { 0.51 },
                );
            }
        }
        Self {
            bars: pair,
            mute: 10_f64.powf(-3. / (rate * 0.29)) as f32,
        }
    }

    // On note-off the free hand touches the bronze. Add loss to each
    // resonator without changing its phase or truncating the room return.
    pub fn release(&mut self) {
        for i in 0..12 {
            self.bars.re[i] *= self.mute;
            self.bars.im[i] *= self.mute;
        }
    }

    pub fn step(&mut self, age: u32) -> f32 {
        self.bars.step(age)
    }
}

// A stopped bamboo air column coupled to a vibrating tongue. The pressure
// reflection at the open end reverses sign once per half-period. The initial
// standing wave is written only over the reachable portion of the delay.
pub struct Jegog {
    modes: Modes<4>,
    cursor: usize,
    delay: f32,
    loss: f32,
    feedback: f32,
    last: f32,
    seed: u32,
    impact: f32,
    fall: f32,
    low: f32,
    rise: f32,
}

impl Jegog {
    pub fn strike(a: Attack, mallet: f32, line: &mut [f32; 2048]) -> Self {
        let rate = a.rate as f64;
        let hz = a.hz();
        let half = rate / (2. * hz);
        let loss = 0.16 + 0.32 * a.params.damp;
        // Two-tap low pass contributes approximately 'loss' samples.
        let delay = half - loss;
        let level = a.params.gain * a.velocity;
        let hardness = mallet as f64;
        let (s, c) = (TAU * hz / rate).sin_cos();
        let (mut x, mut y) = (0., 1.);
        for i in 1..=delay.ceil() as usize {
            (x, y) = (x * c + y * s, y * c - x * s);
            let third = x * (3. - 4. * x * x);
            line[2048 - i] = -(x + third * (0.11 + 0.17 * hardness)) as f32 * level * 1.24;
        }
        let rise = 1. / (a.rate as f32 * (0.0045 - 0.0029 * mallet));
        let mut modes = Modes::silent(rise);
        for (i, (ratio, gain, life)) in [
            (2.03, 0.44, 0.62),
            (3.76, 0.35, 0.32),
            (6.31, 0.3, 0.18),
            (10.67, 0.23, 0.12),
        ]
        .into_iter()
        .enumerate()
        {
            let amp = gain * (0.33 + hardness) / (1. + ratio * a.params.damp * 0.14);
            modes.set(
                i,
                hz * ratio,
                rate,
                a.params.decay_s * life,
                level * amp as f32,
            );
        }
        Self {
            modes,
            cursor: 0,
            delay: delay as f32,
            loss: loss as f32,
            feedback: 10_f64.powf(-3. * half / (a.params.decay_s * rate)) as f32,
            last: 0.,
            seed: a.seed,
            impact: level * (0.09 + mallet * 0.29),
            fall: (-1. / (rate * 0.009)).exp() as f32,
            low: 0.,
            rise,
        }
    }
    pub fn step(&mut self, line: &mut [f32; 2048], age: u32) -> f32 {
        let incident = -tap(line, self.cursor, self.delay);
        let wave = incident + self.loss * (self.last - incident);
        self.last = incident;
        line[self.cursor] = self.feedback * wave;
        self.cursor = (self.cursor + 1) & 2047;
        let mut hit = 0.;
        if self.impact > 1e-8 {
            self.low += 0.18 * (white(&mut self.seed) - self.low);
            hit = self.low * self.impact;
            self.impact *= self.fall;
        }
        (wave + hit) * (age as f32 * self.rise).min(1.) + self.modes.step(age)
    }
}

// The lowest membrane mode is a damped, staggered-velocity oscillator.
// Its tension relaxes over the first few cycles. k = 2 sin(pi f / fs),
// bounded below the stability limit (2) even at C8 and maximum velocity.
pub struct Taiko {
    shell: Modes<10>,
    displacement: f32,
    velocity: f32,
    k: f32,
    excess: f32,
    relax: f32,
    loss: f32,
    seed: u32,
    contact: f32,
    filter: f32,
    impact: f32,
    impact_loss: f32,
}

impl Taiko {
    pub fn strike(a: Attack, mallet: f32, rim: f32) -> Self {
        let rate = f64::from(a.rate);
        let hz = a.hz();
        let level = a.params.gain * a.velocity;
        let hard = mallet * (0.62 + 0.38 * a.velocity);
        let mut shell = Modes::silent(1. / (rate as f32 * (0.0018 - 0.0014 * hard)));
        // Air load, head modes excited off-centre, then short wooden rim modes.
        for (i, (ratio, amp, life)) in [
            (0.736, 0.49 - 0.26 * rim, 0.83),
            (1.594, 0.13 + 0.41 * rim, 0.70),
            (2.136, 0.08 + 0.39 * rim, 0.46),
            (2.296, 0.29 - 0.13 * rim, 0.55),
            (2.918, 0.13 + 0.22 * rim, 0.39),
            (3.598, 0.16 + 0.14 * rim, 0.30),
            (5.74, 0.10 + 0.23 * rim, 0.19),
            (10.67, 0.19 + 0.42 * rim, 0.14),
            (15.42, 0.24 + 0.39 * rim, 0.13),
            (22.08, 0.19 + 0.31 * rim, 0.11),
        ]
        .into_iter()
        .enumerate()
        {
            let life = life * a.params.decay_s / (1. + 0.26 * a.params.damp * ratio);
            let tilt = if i < 2 { 1. } else { 0.30 + 0.83 * hard };
            shell.set(i, hz * ratio, rate, life, level * amp * tilt);
        }
        let k = (2. * (0.5 * TAU * hz / rate).sin()) as f32;
        Self {
            shell,
            displacement: 0.,
            velocity: level * (1.45 - 0.93 * rim),
            k,
            excess: k * a.velocity.powi(2) * (0.34 - 0.16 * rim),
            relax: (-1. / (rate * 0.053)).exp() as f32,
            loss: 10f64.powf(-3. / (rate * a.params.decay_s)) as f32,
            seed: a.seed,
            contact: 0.,
            filter: 0.18 + 0.39 * hard,
            impact: level * (0.47 + 0.78 * rim) * (0.4 + hard),
            impact_loss: (-1. / (rate * 0.008)).exp() as f32,
        }
    }

    pub fn step(&mut self, age: u32) -> f32 {
        let k = self.k + self.excess;
        if self.excess > 1e-9 {
            self.excess *= self.relax;
        }
        self.velocity = (self.velocity - k * self.displacement) * self.loss;
        self.displacement = self.displacement * self.loss + k * self.velocity;
        let mut hit = 0.;
        if self.impact > 1e-8 {
            self.contact += self.filter * (white(&mut self.seed) - self.contact);
            hit = self.contact * self.impact;
            self.impact *= self.impact_loss;
        }
        self.shell.step(age) + (self.displacement + hit) * self.shell.hammer
    }
}

// Boss and rim respond on different time scales. The close satellites of
// the octave beat over the long fundamental, without modulating the whole bus.
pub struct Gong {
    boss: Modes<4>,
    rim: Modes<16>,
}

impl Gong {
    pub fn strike(a: Attack, mallet: f32) -> Self {
        let rate = f64::from(a.rate);
        let hz = a.hz();
        let level = a.params.gain * a.velocity;
        let life = a.params.decay_s;
        let mut boss = Modes::silent(1. / (rate as f32 * (0.047 - 0.03 * mallet)));
        let mut rim =
            Modes::silent(1. / (rate * (0.41 - 0.17 * f64::from(mallet)).min(0.19 * life)) as f32);
        for (i, (ratio, amp, decay)) in [
            (1., 1.23, 1.),
            (1.524, 0.18, 0.50),
            (3.17, 0.21, 0.14),
            (5.69, 0.09 + 0.21 * mallet, 0.059),
        ]
        .into_iter()
        .enumerate()
        {
            boss.set(i, hz * ratio, rate, life * decay, level * amp);
        }
        for (i, (ratio, offset, amp, decay)) in [
            (1., 0.63, 0.37, 0.94),
            (2., 0., 0.56, 0.85),
            (2., -2.45, 0.34, 0.81),
            (2., 2.45, 0.17, 0.72),
            (2.74, 0., 0.27, 0.77),
            (3.82, 0., 0.22, 0.65),
            (4.27, 0., 0.30, 0.64),
            (4.27, 1.36, 0.17, 0.58),
            (5.62, 0., 0.22, 0.56),
            (7.31, 0., 0.21, 0.52),
            (9.06, 0., 0.21, 0.41),
            (13.4, 0., 0.22, 0.39),
            (14.78, 0., 0.16, 0.52),
            (14.78, -2.81, 0.12, 0.46),
            (18.59, 0., 0.17, 0.42),
            (24.3, 0., 0.15, 0.37),
        ]
        .into_iter()
        .enumerate()
        {
            let tilt = if i < 4 { 1. } else { 0.85 + 1.32 * mallet };
            let t = life * decay / (1. + 0.21 * a.params.damp * ratio);
            rim.set(i, hz * ratio + offset, rate, t, level * amp * tilt);
        }
        Self { boss, rim }
    }

    pub fn step(&mut self, age: u32) -> f32 {
        let bloom = self.rim.step(age);
        let u = self.rim.hammer;
        self.boss.step(age) + bloom * u * (3. - 2. * u)
    }
}
