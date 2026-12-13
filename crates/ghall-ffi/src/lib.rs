//! Native C ABI. See native/ghall-gd/ghall.h for the threading contract.
//! The caller owns the sample buffers. Rust owns all session allocations.
mod port;
mod rate;
use ghall_dsl::bank::{Bank, CAP, MAX_PLANS};
use ghall_dsp::{Live, Transport, Vec3};
use port::{Commands, Monitor};
use rate::Converter;
use std::cell::UnsafeCell;
use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct Command {
    pub kind: u32,
    pub index: u32,
    pub value: u32,
    pub reserved: u32,
    pub pos: Vec3,
    pub rot: Vec3,
}

#[repr(C)]
#[derive(Clone, Copy, Default, Debug)]
pub struct Meter {
    pub frame: u64,
    pub elapsed: u64,
    pub non_finite: u64,
    pub clipped: u64,
    pub listener: Vec3,
    pub rotation: Vec3,
    pub peak: [f32; 2],
    pub rms: [f32; 2],
    pub rate: u32,
    pub room: u32,
    pub mic: i32,
    pub playing: u32,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Item {
    pub pos: Vec3,
    pub rot: Vec3,
    pub id: [u8; 33],
    pub visual: [u8; 33],
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Player {
    pub source: u32,
    pub id: [u8; 33],
    pub visual: [u8; 33],
}

/// Source-rate samples, not device-rate samples. Nominal groups a chord even
/// when Live rolls its notes onto different attack frames.
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct Cue {
    pub frame: u64,
    pub nominal: u64,
    pub source: u32,
    pub pitch: u32,
    pub velocity: f32,
    pub note: u32,
}

fn cues(score: &ghall_dsp::Performance) -> Vec<Cue> {
    score
        .events
        .iter()
        .filter_map(|e| {
            let ghall_dsp::Action::On {
                pitch, velocity, ..
            } = e.action
            else {
                return None;
            };
            Some(Cue {
                frame: e.frame,
                nominal: e.frame,
                source: e.source as u32,
                pitch: pitch as u32,
                velocity,
                note: e.note,
            })
        })
        .collect()
}

fn label(s: &str) -> [u8; 33] {
    let mut bytes = [0; 33];
    let n = s.len().min(32);
    bytes[..n].copy_from_slice(&s.as_bytes()[..n]);
    bytes
}

struct Mixer {
    live: Live,
    expressive: u32,
    preset_rot: Vec<Vec3>,
    rate: Converter,
    camera: usize,
    meter: Meter,
    playing: bool,
    overs: u64,
    invalid: u64,
}
struct Session {
    items: [Vec<Item>; 4],
    models: Vec<[u8; 33]>,
    players: Vec<Player>,
    cues: [Vec<Cue>; 2],
    releases: [Vec<u64>; 2],
    mode: AtomicU32,
    energy: AtomicU32,
    bounds: Vec3,
    mixer: UnsafeCell<Mixer>,
    commands: Commands,
    monitor: Monitor,
    position: AtomicU64,
}

#[derive(Default)]
pub struct Handle {
    current: Option<Session>,
    error: std::ffi::CString,
}

fn inside(size: Vec3, pos: Vec3) -> bool {
    pos[0].abs() < size[0] * 0.5 && pos[2].abs() < size[2] * 0.5 && pos[1] > 0. && pos[1] < size[1]
}

impl Session {
    fn new(text: &[u8], output: u32) -> Result<Self, String> {
        if !(8000..=192000).contains(&output) {
            return Err("E_RANGE output rate".into());
        }
        let src = std::str::from_utf8(text).map_err(|_| "E_FIELD invalid UTF-8")?;
        let mut p = ghall_dsl::compile_with_plan_limit(src, MAX_PLANS as usize)
            .map_err(|e| e.to_string())?;
        let visuals = std::mem::take(&mut p.visuals);
        let players = p
            .players
            .iter()
            .map(|pl| Player {
                source: pl.source as u32,
                id: label(&pl.id),
                visual: label(visuals.get(&pl.id).map_or("", String::as_str)),
            })
            .collect();
        let expressive = u32::from(p.is_live());
        let alternate = p.alternate.clone();
        let conductor = p.conductor.take();
        let bank = Bank::from_project(p);
        // Visual-only lookup, built before the session reaches the mixer.
        // Live roll offsets can change attack order, so pair by stable note ID.
        let plans = if expressive == 1 {
            [&*alternate, &*bank.score]
        } else {
            [&*bank.score, &*alternate]
        };
        let releases = plans.map(|plan| {
            let mut ends = vec![0; plan.events.len() / 2];
            for e in &plan.events {
                if matches!(e.action, ghall_dsp::Action::Off) {
                    ends[e.note as usize] = e.frame;
                }
            }
            ends
        });
        let [lab, mut live_notes] = plans.map(cues);
        let mut nominal = vec![0; lab.len()];
        for note in &lab {
            nominal[note.note as usize] = note.frame;
        }
        for note in &mut live_notes {
            note.nominal = nominal[note.note as usize];
        }
        let item = |id: &str, pos, rot| Item {
            pos,
            rot,
            id: label(id),
            visual: label(visuals.get(id).map_or("", String::as_str)),
        };
        let items = [
            bank.rooms
                .iter()
                .map(|r| item(&r.id, r.size, [0.; 3]))
                .collect(),
            bank.score
                .instruments
                .iter()
                .map(|a| item(&a.id, a.keys[0].pos, a.keys[0].rot))
                .collect(),
            bank.mics
                .iter()
                .map(|a| item(&a.id, a.keys[0].pos, a.keys[0].rot))
                .collect(),
            // Kind 3 is a visual-only podium, never an acoustic source.
            conductor
                .into_iter()
                .map(|c| item(&c.id, c.pose.pos, c.pose.rot))
                .collect(),
        ];
        let models = bank
            .score
            .instruments
            .iter()
            .map(|i| label(i.model.name()))
            .collect();
        let rate = bank.score.rate;
        let preset_rot = bank.mics.iter().map(|m| m.keys[0].rot).collect();
        let meter = Meter {
            rate,
            listener: bank.mics[0].keys[0].pos,
            rotation: bank.mics[0].keys[0].rot,
            ..Meter::default()
        };
        let (mut live, camera, bounds) = bank
            .into_live()
            .ok_or("E_RANGE spatial history exceeds capacity")?;
        live.prepare_alternate(alternate);
        let monitor = Monitor::default();
        monitor.publish(meter);
        Ok(Self {
            items,
            models,
            players,
            cues: [lab, live_notes],
            releases,
            mode: expressive.into(),
            energy: 0.into(),
            bounds,
            commands: Commands::default(),
            monitor,
            position: 0.into(),
            mixer: UnsafeCell::new(Mixer {
                live,
                expressive,
                preset_rot,
                camera,
                meter,
                playing: false,
                rate: Converter::new(rate, output),
                overs: 0,
                invalid: 0,
            }),
        })
    }

    fn valid(&self, c: Command) -> bool {
        let i = c.index as usize;
        if c.reserved != 0
            || !c.rot.iter().all(|x| x.abs() <= 360.)
            || !c.pos.iter().all(|x| x.is_finite())
        {
            return false;
        }
        match c.kind {
            0 => i <= 2 && c.value <= 1,
            1 => i < self.items[0].len() && (c.value as usize) < self.items[2].len(),
            2 => self.items[0].get(i).is_some_and(|r| inside(r.pos, c.pos)),
            3 | 4 => i < self.items[c.kind as usize - 2].len() && inside(self.bounds, c.pos),
            5 => c.index <= 1 && c.value == 0,
            _ => false,
        }
    }
}

impl Mixer {
    fn control(&mut self, c: Command) {
        let i = c.index as usize;
        match c.kind {
            0 => {
                let action = [Transport::Pause, Transport::Play, Transport::Restart][i];
                if action == Transport::Restart {
                    self.meter.elapsed = 0;
                }
                self.live.transport(action, c.value != 0);
                self.playing = action != Transport::Pause;
            }
            1 => {
                self.live.select(i, c.value as usize);
                self.meter.room = c.index;
                self.meter.mic = c.value as i32;
                self.meter.rotation = self.preset_rot[c.value as usize];
            }
            2 => {
                self.live.listen_in_room(i, self.camera, c.pos, c.rot);
                self.meter.room = c.index;
                self.meter.mic = -1;
                self.meter.rotation = c.rot;
            }
            3 | 4 => {
                self.live.set_pose(c.kind == 4, i, c.pos, c.rot);
                if c.kind == 4 {
                    self.preset_rot[i] = c.rot;
                    if self.meter.mic == i as i32 {
                        self.meter.rotation = c.rot;
                    }
                }
            }
            5 => {
                self.live.set_live(c.index == 1);
                self.expressive = c.index;
            }
            _ => {}
        }
    }
    fn render(&mut self, out: &mut [[f32; 2]]) {
        let m = &mut self.meter;
        let running = self.playing;
        let n = self
            .rate
            .render(&mut self.live, out, &mut m.frame, &mut self.playing);
        if running {
            m.elapsed = m.elapsed.wrapping_add(n);
        }
        m.playing = u32::from(self.playing);
        if let Some(rays) = self.live.rays(0) {
            m.listener = rays[1];
        }
        m.peak = [0.; 2];
        m.rms = [0.; 2];
        for pair in &mut *out {
            for (ch, x) in pair.iter_mut().enumerate() {
                if !x.is_finite() {
                    *x = 0.;
                    self.invalid += 1;
                }
                if x.abs() > 1. {
                    *x = x.clamp(-1., 1.);
                    self.overs += 1;
                }
                m.peak[ch] = m.peak[ch].max(x.abs());
                m.rms[ch] += *x * *x;
            }
        }
        m.rms = m.rms.map(|v| (v / out.len() as f32).sqrt());
        m.non_finite = self.live.counters.non_finite + self.invalid;
        m.clipped = self.live.counters.clipping + self.overs;
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn gh_abi_version() -> u32 {
    1
}
#[unsafe(no_mangle)]
pub extern "C" fn gh_create() -> *mut Handle {
    Box::into_raw(Box::default())
}

/// # Safety
/// Exclusive, quiescent handle and at least len readable UTF-8 bytes. A failed
/// replacement leaves the old session available. The input is never retained.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gh_prepare(h: *mut Handle, data: *const u8, len: u32, rate: u32) -> u32 {
    let Some(h) = (unsafe { h.as_mut() }) else {
        return 0;
    };
    let result = if data.is_null() || len == 0 || len as usize > CAP {
        Err("E_RANGE project length".into())
    } else {
        Session::new(
            unsafe { std::slice::from_raw_parts(data, len as usize) },
            rate,
        )
    };
    match result {
        Ok(s) => {
            h.current = Some(s);
            h.error = Default::default();
            1
        }
        Err(e) => {
            h.error = std::ffi::CString::new(e.replace('\0', "?")).unwrap_or_default();
            0
        }
    }
}

/// # Safety
/// A live handle. The borrowed NUL-terminated message expires at prepare/destroy.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gh_error(h: *const Handle) -> *const std::ffi::c_char {
    let Some(h) = (unsafe { h.as_ref() }) else {
        return c"null handle".as_ptr();
    };
    h.error.as_ptr()
}

/// Family of an acoustic source, independent of its visual pack. A separate
/// accessor preserves the size and layout of the original GhItem structure.
/// # Safety
/// Live handle without concurrent prepare/destroy. The borrowed string is
/// valid until the next prepare/destroy. Out-of-range indices return null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gh_model(h: *const Handle, index: u32) -> *const std::ffi::c_char {
    (unsafe { h.as_ref() })
        .and_then(|h| h.current.as_ref())
        .and_then(|s| s.models.get(index as usize))
        .map_or(std::ptr::null(), |name| name.as_ptr().cast())
}

/// # Safety
/// A live handle, no concurrent prepare/destroy. out must be writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gh_item(h: *const Handle, kind: u32, index: u32, out: *mut Item) -> u32 {
    let Some(s) = (unsafe { h.as_ref() }).and_then(|h| h.current.as_ref()) else {
        return 0;
    };
    if !out.is_null()
        && let Some(a) = s
            .items
            .get(kind as usize)
            .and_then(|v| v.get(index as usize))
    {
        unsafe { out.write(*a) };
        return 1;
    }
    0
}

/// # Safety
/// Immutable plan data. Handle and output must be valid, no prepare/destroy.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gh_player(h: *const Handle, index: u32, out: *mut Player) -> u32 {
    let Some(item) = (unsafe { h.as_ref() })
        .and_then(|h| h.current.as_ref())
        .and_then(|s| s.players.get(index as usize))
    else {
        return 0;
    };
    if out.is_null() {
        return 0;
    }
    unsafe { out.write(*item) };
    1
}

/// # Safety
/// As gh_player. mode 0 = Lab, 1 = Live. Returns 0 past the final attack.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gh_cue(h: *const Handle, mode: u32, index: u32, out: *mut Cue) -> u32 {
    let Some(item) = (unsafe { h.as_ref() })
        .and_then(|h| h.current.as_ref())
        .and_then(|s| s.cues.get(mode as usize))
        .and_then(|seq| seq.get(index as usize))
    else {
        return 0;
    };
    if out.is_null() {
        return 0;
    }
    unsafe { out.write(*item) };
    1
}

/// # Safety
/// Immutable score data, with the same lifetime as gh_cue. Pass cue.note, not
/// the sorted cue index. A missing note has no release and returns zero.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gh_release_frame(h: *const Handle, mode: u32, note: u32) -> u64 {
    (unsafe { h.as_ref() })
        .and_then(|h| h.current.as_ref())
        .and_then(|s| s.releases.get(mode as usize))
        .and_then(|ends| ends.get(note as usize))
        .copied()
        .unwrap_or(0)
}

/// # Safety
/// Live handle, no prepare or destroy. Applied mode at the last mix boundary.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gh_mode(h: *const Handle) -> u32 {
    (unsafe { h.as_ref() })
        .and_then(|h| h.current.as_ref())
        .map_or(0, |s| s.mode.load(Ordering::Acquire))
}

/// # Safety
/// Exactly one control producer per live handle. cmd must be readable.
/// No concurrent prepare/destroy. Returns zero for invalid input or a full queue.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gh_enqueue(h: *const Handle, cmd: *const Command) -> u32 {
    let Some(s) = (unsafe { h.as_ref() }).and_then(|h| h.current.as_ref()) else {
        return 0;
    };
    let Some(&c) = (unsafe { cmd.as_ref() }) else {
        return 0;
    };
    u32::from(s.valid(c) && s.commands.push(c))
}

/// # Safety
/// Exactly one audio consumer per live handle. stereo must hold frames
/// contiguous, aligned, writable pairs of f32. No concurrent prepare/destroy.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gh_mix(h: *const Handle, stereo: *mut [f32; 2], frames: u32) -> u32 {
    if frames == 0 || stereo.is_null() {
        return 0;
    }
    // The engine can supply uninitialised storage. Initialise before borrowing.
    unsafe { stereo.write_bytes(0, frames as usize) };
    let Some(s) = (unsafe { h.as_ref() }).and_then(|h| h.current.as_ref()) else {
        return 0;
    };
    let mixer = unsafe { &mut *s.mixer.get() };
    s.commands.drain(|c| mixer.control(c));
    mixer.render(unsafe { std::slice::from_raw_parts_mut(stereo, frames as usize) });
    s.position.store(mixer.meter.frame, Ordering::Relaxed);
    s.energy
        .store(mixer.rate.energy.to_bits(), Ordering::Relaxed);
    s.monitor.publish(mixer.meter);
    s.mode.store(mixer.expressive, Ordering::Release);
    frames
}

/// # Safety
/// Single control reader, valid output record. No concurrent prepare/destroy.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gh_read_meter(h: *const Handle, out: *mut Meter) -> u32 {
    let Some(s) = (unsafe { h.as_ref() }).and_then(|h| h.current.as_ref()) else {
        return 0;
    };
    if out.is_null() {
        return 0;
    }
    unsafe { out.write(s.monitor.read()) };
    1
}

/// # Safety
/// A live handle. No concurrent prepare/destroy.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gh_frame(h: *const Handle) -> u64 {
    (unsafe { h.as_ref() })
        .and_then(|h| h.current.as_ref())
        .map_or(0, |s| s.position.load(Ordering::Relaxed))
}

/// # Safety
/// Stop all users first. Destroy each handle created by gh_create exactly once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gh_destroy(h: *mut Handle) {
    if !h.is_null() {
        drop(unsafe { Box::from_raw(h) })
    }
}

#[cfg(test)]
mod tests;

/// Sum of source powers before propagation. Camera movement must not
/// influence the conductor. Does not extend the public GhMeter layout.
/// # Safety
/// A live handle without concurrent prepare/destroy.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gh_energy(h: *const Handle) -> f32 {
    unsafe { h.as_ref() }
        .and_then(|h| h.current.as_ref())
        .map_or(0., |s| f32::from_bits(s.energy.load(Ordering::Relaxed)))
}
