//! A fixed slot owns two delay lines. They can change function on a note-on,
//! but neither changing model nor stealing a voice ever touches the allocator.
use crate::{
    Model, PluckParams, Touch, frequency,
    orchestra::{Bell, Bow, Flute, Gamelan, Gong, Jegog, Taiko},
    pluck::StringVoice,
};

pub type Lines = [[f32; 2048]; 2];

#[derive(Clone, Copy)]
pub struct Attack {
    pub rate: u32,
    pub params: PluckParams,
    pub pitch: u8,
    pub velocity: f32,
    pub seed: u32,
    pub touch: Option<Touch>,
}
impl Attack {
    pub fn hz(self) -> f64 {
        frequency(self.pitch) * (self.touch.map_or(0., |x| f64::from(x.cents)) / 1200.).exp2()
    }
}
enum Driver {
    Pluck(StringVoice),
    Bell(Bell),
    Bowed(Bow),
    Flute(Flute),
    Gamelan(Gamelan),
    Jegog(Jegog),
    Taiko(Taiko),
    Gong(Gong),
}
pub struct Voice {
    pub source: usize,
    pub note: Option<u32>,
    pub released: bool,
    pub energy: f32,
    driver: Driver,
    lines: Box<Lines>,
    age: u32,
    audition_end: u32,
}

impl Voice {
    pub fn new() -> Self {
        Self {
            source: 0,
            note: None,
            released: false,
            energy: 0.,
            driver: Driver::Pluck(StringVoice::default()),
            lines: Box::new([[0.; 2048]; 2]),
            age: 0,
            audition_end: u32::MAX,
        }
    }
    pub fn start(&mut self, model: Model, a: Attack) {
        self.released = false;
        self.age = 0;
        // A one-shot manual audition has no score note-off. Bound sustained
        // airflow and bow motion without shortening pluck or bell tails.
        self.audition_end = if matches!(model, Model::Bowed { .. } | Model::Flute { .. })
            && self.note.is_some_and(|id| id & 0x8000_0000 != 0)
        {
            a.rate
        } else {
            u32::MAX
        };
        self.energy = (a.velocity * a.params.gain).powi(2);
        self.driver = match model {
            Model::Pluck => {
                let mut string = StringVoice::default();
                string.start(a, &mut self.lines[0]);
                Driver::Pluck(string)
            }
            Model::Bell { mallet, inharm } => Driver::Bell(Bell::strike(a, mallet, inharm)),
            Model::Gamelan { mallet, ombak_hz } => {
                Driver::Gamelan(Gamelan::strike(a, mallet, ombak_hz))
            }
            Model::Jegog { mallet } => Driver::Jegog(Jegog::strike(a, mallet, &mut self.lines[0])),
            Model::Taiko { mallet, rim } => Driver::Taiko(Taiko::strike(a, mallet, rim)),
            Model::Gong { mallet } => Driver::Gong(Gong::strike(a, mallet)),
            Model::Bowed { pressure, bow } => {
                self.lines.iter_mut().for_each(|b| b.fill(0.));
                Driver::Bowed(Bow::new(a, pressure, bow))
            }
            Model::Flute { breath, jet } => {
                self.lines.iter_mut().for_each(|b| b.fill(0.));
                Driver::Flute(Flute::new(a, breath, jet))
            }
        };
    }
    pub fn adjust(&mut self, rate: u32, old: PluckParams, new: PluckParams) {
        if let Driver::Pluck(s) = &mut self.driver {
            s.adjust(rate, old, new);
        }
    }
    pub fn release(&mut self) {
        if self.released {
            return;
        }
        self.released = true;
        match &mut self.driver {
            Driver::Pluck(s) => s.release(),
            Driver::Gamelan(g) => g.release(),
            _ => {}
        }
    }
    pub fn step(&mut self) -> f32 {
        let value = match &mut self.driver {
            Driver::Pluck(s) => s.step(&mut self.lines[0]),
            Driver::Bell(b) => b.step(self.age),
            Driver::Gamelan(g) => g.step(self.age),
            Driver::Jegog(j) => j.step(&mut self.lines[0], self.age),
            Driver::Taiko(d) => d.step(self.age),
            Driver::Gong(g) => g.step(self.age),
            Driver::Bowed(b) => b.step(&mut self.lines, self.released),
            Driver::Flute(f) => f.step(&mut self.lines, self.released),
        };
        self.age += 1;
        if self.age == self.audition_end {
            self.released = true;
        }
        self.energy += 0.002 * (value * value - self.energy);
        if self.age > 4000 && self.energy < 1e-12 {
            self.note = None;
        }
        value
    }
}
