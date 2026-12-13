use crate::{
    Action, Counters, Event, Key, Layer, Mic, Performance, PluckParams, Room, Synth, Vec3,
    space::{Propagation, Receiver},
};
use std::sync::Arc;

#[derive(Clone, Copy, PartialEq)]
pub enum Transport {
    Pause,
    Play,
    Restart,
}

#[derive(Default)]
pub struct Telemetry {
    pub peak: [f32; 2],
    pub rms: [f32; 2],
    pub frame: u64,
    pub energy: [f32; 16],
    pub playing: bool,
}

/// One dry synthesis pass feeds the small, pre-warmed M1 room × receiver
/// matrix. Changing the listening position never restarts a note or a tail.
pub struct Live {
    synth: Synth,
    alternate: Option<Synth>,
    blend: f32,
    destination: f32,
    remaining: u32,
    propagation: Propagation,
    spaces: Vec<Receiver>,
    mics: Vec<Mic>,
    target: usize,
    started: bool,
    weights: Vec<f32>,
    fade: u32,
    playing: bool,
    looping: bool,
    manual: u32,
    pub counters: Counters,
}

impl Live {
    pub fn prepare(rooms: &[Room], mics: &[Mic], score: Arc<Performance>) -> Self {
        assert!(!rooms.is_empty() && !mics.is_empty() && score.instruments.len() <= 16);
        let mut spaces = Vec::new();
        for room in rooms {
            for mic in mics {
                spaces.push(Receiver::prepare(
                    score.rate,
                    room,
                    mic,
                    score.instruments.iter().map(|i| i.keys.as_slice()),
                ));
            }
        }
        let mut weights = vec![0.; spaces.len()];
        weights[0] = 1.;
        Self {
            propagation: Propagation::new(score.rate, rooms, score.instruments.len()),
            synth: Synth::new(score),
            alternate: None,
            blend: 0.,
            destination: 0.,
            remaining: 0,
            spaces,
            mics: mics.to_vec(),
            target: 0,
            started: false,
            weights,
            fade: 0,
            playing: false,
            looping: false,
            manual: 0,
            counters: Counters::default(),
        }
    }
    /// Prepare both dry performances off the mixer thread. Reverb and
    /// propagation history stay singular, so the room never cuts or restarts.
    pub fn prepare_alternate(&mut self, score: Arc<Performance>) {
        assert_eq!(self.synth.score.score_frames, score.score_frames);
        assert_eq!(self.synth.score.rate, score.rate);
        assert_eq!(self.synth.mix.len(), score.instruments.len());
        self.alternate = Some(Synth::new(score));
    }
    pub fn set_live(&mut self, live: bool) {
        if self.alternate.is_none() {
            return;
        }
        let target = if self.synth.score.expression.is_some() == live {
            0.
        } else {
            1.
        };
        if target == self.destination {
            return;
        }
        self.destination = target;
        if self.started {
            self.remaining = self.synth.score.rate / 25;
        } else {
            self.blend = target;
        }
    }

    pub fn select(&mut self, room: usize, mic: usize) -> bool {
        if mic >= self.mics.len() || room >= self.spaces.len() / self.mics.len() {
            return false;
        }
        let target = room * self.mics.len() + mic;
        if self.target != target {
            self.target = target;
            self.fade = self.synth.score.rate / 40;
        }
        true
    }
    pub fn set_pose(&mut self, is_mic: bool, index: usize, pos: Vec3, rot: Vec3) -> bool {
        if !pos.into_iter().chain(rot).all(f64::is_finite) {
            return false;
        }
        self.edit(is_mic, index, Some(Key { frame: 0, pos, rot }))
    }
    pub fn restore_pose(&mut self, is_mic: bool, index: usize) -> bool {
        self.edit(is_mic, index, None)
    }
    /// An auxiliary receiver may use the whole active room. Preset edits,
    /// in contrast, are shared by all rooms in a batch.
    pub fn listen_in_room(&mut self, room: usize, mic: usize, pos: Vec3, rot: Vec3) -> bool {
        if mic >= self.mics.len() || room >= self.spaces.len() / self.mics.len() {
            return false;
        }
        let space = &mut self.spaces[room * self.mics.len() + mic];
        if !space.receiver_pose(pos, rot) {
            return false;
        }
        self.select(room, mic)
    }
    fn edit(&mut self, is_mic: bool, index: usize, key: Option<Key>) -> bool {
        if is_mic && index < self.mics.len() {
            let keys = key
                .as_ref()
                .map_or(self.mics[index].keys.as_slice(), std::slice::from_ref);
            for space in self.spaces.iter_mut().skip(index).step_by(self.mics.len()) {
                space.edit(None, keys);
            }
        } else if !is_mic && index < self.synth.params.len() {
            let keys = key.as_ref().map_or(
                self.synth.score.instruments[index].keys.as_slice(),
                std::slice::from_ref,
            );
            for space in &mut self.spaces {
                space.edit(Some(index), keys);
            }
        } else {
            return false;
        }
        true
    }
    pub fn set_pluck(&mut self, index: usize, p: PluckParams) -> bool {
        if !matches!(
            self.synth.score.instruments.get(index).map(|v| v.model),
            Some(crate::Model::Pluck)
        ) {
            return false;
        }
        let Some(prev) = self.synth.params.get_mut(index) else {
            return false;
        };
        if !(0.02..=0.98).contains(&p.pick)
            || !(0.05..=20.).contains(&p.decay_s)
            || !(0.0..=0.49).contains(&p.damp)
            || !(0.001..=2.).contains(&p.gain)
        {
            return false;
        }
        for v in &mut self.synth.voices {
            if v.note.is_some() && v.source == index {
                v.adjust(self.synth.score.rate, *prev, p);
            }
        }
        if let Some(other) = &mut self.alternate {
            for v in &mut other.voices {
                if v.note.is_some() && v.source == index {
                    v.adjust(other.score.rate, *prev, p);
                }
            }
            other.params[index] = p;
        }
        *prev = p;
        true
    }
    pub fn trigger(&mut self, source: usize, pitch: u8, velocity: f32) -> bool {
        if source >= self.synth.params.len()
            || !(21..=108).contains(&pitch)
            || !(0.0..=1.).contains(&velocity)
        {
            return false;
        }
        self.manual = self.manual.wrapping_add(1);
        let seed = self.manual.wrapping_mul(0x9e3779b9);
        let event = Event {
            frame: self.synth.frame,
            note: 0x80000000 | self.manual,
            source,
            action: Action::On {
                pitch,
                velocity,
                seed,
            },
        };
        self.synth.dispatch(event, &mut self.counters);
        if let Some(other) = &mut self.alternate {
            other.dispatch(event, &mut self.counters);
        }
        true
    }
    fn rewind(&mut self) {
        for synth in std::iter::once(&mut self.synth).chain(self.alternate.iter_mut()) {
            for v in &mut synth.voices {
                v.release();
            }
            synth.frame = 0;
            synth.event = 0;
        }
        for space in &mut self.spaces {
            space.rewind();
        }
    }
    pub fn transport(&mut self, cmd: Transport, looping: bool) {
        self.looping = looping;
        if cmd == Transport::Restart
            || (cmd == Transport::Play && self.synth.frame >= self.synth.score.frames)
        {
            self.rewind();
        }
        if self.playing && cmd == Transport::Pause {
            for voice in self
                .synth
                .voices
                .iter_mut()
                .chain(self.alternate.iter_mut().flat_map(|s| &mut s.voices))
            {
                voice.release();
            }
        }
        self.playing = cmd != Transport::Pause;
    }
    pub fn rays(&self, i: usize) -> Option<[Vec3; 8]> {
        (i < self.synth.params.len()).then(|| self.spaces[self.target].rays(i))
    }
    pub fn source_count(&self) -> usize {
        self.synth.params.len()
    }
    pub fn process(&mut self, out: &mut [[f32; 2]]) -> Telemetry {
        let mut meters = Telemetry::default();
        // The very first attack must start at the chosen mic, even if the
        // host already requested silent quanta while the controls loaded.
        if !self.started {
            if !self.playing && self.manual == 0 {
                out.fill([0.; 2]);
                return meters;
            }
            self.weights.fill(0.);
            self.weights[self.target] = 1.;
            self.fade = 0;
            for space in &mut self.spaces {
                space.prime();
            }
            self.started = true;
        }
        for pair in out.iter_mut() {
            if self.playing && self.looping && self.synth.frame >= self.synth.score.score_frames {
                self.rewind();
            }
            self.synth.step(self.playing, &mut self.counters);
            if let Some(other) = &mut self.alternate {
                other.step(self.playing, &mut self.counters);
                if self.remaining > 0 {
                    self.blend += (self.destination - self.blend) / self.remaining as f32;
                    self.remaining -= 1;
                }
                if self.blend == 1. {
                    self.synth.mix.copy_from_slice(&other.mix);
                } else if self.blend > 0. {
                    let t = self.blend * self.blend * (3. - 2. * self.blend);
                    for (a, b) in self.synth.mix.iter_mut().zip(&other.mix) {
                        *a += (*b - *a) * t;
                    }
                }
            }
            self.propagation.push(&self.synth.mix);
            *pair = [0.; 2];
            for (i, (space, weight)) in self.spaces.iter_mut().zip(&mut self.weights).enumerate() {
                let field = space.tick(
                    &self.propagation,
                    self.playing,
                    *weight != 0. || i == self.target,
                );
                if self.fade > 0 {
                    let goal = if i == self.target { 1. } else { 0. };
                    *weight += (goal - *weight) / self.fade as f32;
                }
                if *weight != 0. {
                    let stereo = field.select(Layer::Final, 0.);
                    for ch in 0..2 {
                        pair[ch] += stereo[ch] * *weight;
                    }
                }
            }
            self.fade = self.fade.saturating_sub(1);
            if self.playing && !self.looping && self.synth.frame >= self.synth.score.frames {
                self.playing = false;
            }
            self.counters.guard(pair);
            for (ch, x) in pair.iter_mut().enumerate() {
                *x = x.clamp(-1., 1.);
                meters.peak[ch] = meters.peak[ch].max(x.abs());
                meters.rms[ch] += *x * *x;
            }
        }
        for v in &self.synth.voices {
            if v.note.is_some() {
                meters.energy[v.source] += v.energy;
            }
        }
        meters.rms = meters.rms.map(|v| (v / out.len().max(1) as f32).sqrt());
        meters.frame = self.synth.frame;
        meters.playing = self.playing;
        meters
    }
}
