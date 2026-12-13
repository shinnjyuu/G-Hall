//! G-Hall WebAssembly host.
use codec::{ABI, Bank, CAP};
use ghall_dsl::bank as codec;
use ghall_dsp::{Live, PluckParams, Transport};
use std::cell::RefCell;

const BLOCK: usize = 2048;
struct Host {
    input: Vec<u8>,
    output: Vec<u8>,
    visuals: Vec<u8>,
    camera: usize,
    live: Option<Live>,
    left: [f32; BLOCK],
    right: [f32; BLOCK],
    scratch: [[f32; 2]; BLOCK],
    meters: [f32; 24],
    rays: [f32; 24 * 16],
    bounds: [f64; 3],
    ray_countdown: usize,
}
impl Host {
    fn new() -> Self {
        Self {
            input: vec![0; CAP],
            output: vec![],
            visuals: vec![],
            camera: 0,
            live: None,
            left: [0.; BLOCK],
            right: [0.; BLOCK],
            scratch: [[0.; 2]; BLOCK],
            meters: [0.; 24],
            rays: [0.; 24 * 16],
            bounds: [0.; 3],
            ray_countdown: 0,
        }
    }
    fn compile(&mut self, n: usize) -> usize {
        self.visuals.clear();
        let result = self
            .input
            .get(..n)
            .and_then(|s| std::str::from_utf8(s).ok());
        let Some(source) = result else {
            self.output = b"1:1 [E_FIELD] invalid UTF-8".to_vec();
            return 0;
        };
        match ghall_dsl::compile_with_plan_limit(source, codec::MAX_PLANS as usize) {
            Err(d) => {
                self.output = d.to_string().into_bytes();
                0
            }
            Ok(p) => {
                // DSL identifiers contain no whitespace. This side channel
                // stays outside GHP1 and is only read in the compiler Worker.
                for (key, value) in &p.visuals {
                    self.visuals.extend(key.as_bytes());
                    self.visuals.push(b' ');
                    self.visuals.extend(value.as_bytes());
                    self.visuals.push(b'\n');
                }
                let bytes = Bank::from_project(p).encode();
                if Bank::decode(&bytes).is_none() {
                    self.output = "1:1 [E_RANGE] GHP1 计划或传播缓冲超过实时容量"
                        .as_bytes()
                        .to_vec();
                    return 0;
                }
                self.output = bytes;
                self.output.len()
            }
        }
    }
    fn prepare(&mut self, n: usize) -> bool {
        let Some(bank) = (if n == 0 {
            Bank::decode(&self.output)
        } else {
            self.input.get(..n).and_then(Bank::decode)
        }) else {
            return false;
        };
        let Some((live, camera, bounds)) = bank.into_live() else {
            return false;
        };
        self.bounds = bounds;
        self.camera = camera;
        self.live = Some(live);
        self.meters.fill(0.);
        self.ray_countdown = 0;
        true
    }
    fn render(&mut self, n: usize) -> bool {
        let Some(live) = &mut self.live else {
            return false;
        };
        if n == 0 || n > BLOCK {
            return false;
        }
        let t = live.process(&mut self.scratch[..n]);
        for (i, x) in self.scratch[..n].iter().enumerate() {
            self.left[i] = x[0];
            self.right[i] = x[1];
        }
        self.meters[..8].copy_from_slice(&[
            t.peak[0],
            t.peak[1],
            t.rms[0],
            t.rms[1],
            t.frame as f32,
            t.playing as u8 as f32,
            live.counters.non_finite as f32,
            live.counters.clipping as f32,
        ]);
        self.meters[8..].copy_from_slice(&t.energy);
        if self.ray_countdown == 0 {
            for i in 0..live.source_count() {
                let rays = live.rays(i).unwrap();
                for (out, &v) in self.rays[i * 24..].iter_mut().zip(rays.iter().flatten()) {
                    *out = v as f32;
                }
            }
            self.ray_countdown = 1024;
        }
        self.ray_countdown = self.ray_countdown.saturating_sub(n);
        true
    }
}

// Per-WebAssembly-instance storage. Only initialization and compilation allocate.
// JS acquires views once after prepare(), before connecting the node.
thread_local! {static HOST:RefCell<Host>=RefCell::new(Host::new());}
fn host<T>(f: impl FnOnce(&mut Host) -> T) -> T {
    HOST.with_borrow_mut(f)
}
fn live(f: impl FnOnce(&mut Live) -> bool) -> u32 {
    host(|h| h.live.as_mut().is_some_and(f)) as u32
}
#[unsafe(no_mangle)]
pub extern "C" fn abi_version() -> u32 {
    ABI
}
#[unsafe(no_mangle)]
pub extern "C" fn input_capacity() -> usize {
    CAP
}
#[unsafe(no_mangle)]
pub extern "C" fn block_capacity() -> usize {
    BLOCK
}
#[unsafe(no_mangle)]
pub extern "C" fn input_ptr() -> *mut u8 {
    host(|h| h.input.as_mut_ptr())
}
#[unsafe(no_mangle)]
pub extern "C" fn compile_project(n: usize) -> usize {
    host(|h| h.compile(n))
}
#[unsafe(no_mangle)]
pub extern "C" fn plan_ptr() -> *const u8 {
    host(|h| h.output.as_ptr())
}
#[unsafe(no_mangle)]
pub extern "C" fn plan_len() -> usize {
    host(|h| h.output.len())
}
#[unsafe(no_mangle)]
pub extern "C" fn visual_ptr() -> *const u8 {
    host(|h| h.visuals.as_ptr())
}
#[unsafe(no_mangle)]
pub extern "C" fn visual_len() -> usize {
    host(|h| h.visuals.len())
}
#[unsafe(no_mangle)]
pub extern "C" fn follow_camera(room: usize, x: f64, y: f64, z: f64, yaw: f64, pitch: f64) -> u32 {
    host(|h| {
        h.ray_countdown = 0;
        h.live
            .as_mut()
            .is_some_and(|l| l.listen_in_room(room, h.camera, [x, y, z], [yaw, pitch, 0.]))
    }) as u32
}
#[unsafe(no_mangle)]
pub extern "C" fn prepare(n: usize) -> u32 {
    host(|h| h.prepare(n)) as u32
}
#[unsafe(no_mangle)]
pub extern "C" fn set_pose(
    kind: u32,
    i: usize,
    x: f64,
    y: f64,
    z: f64,
    yaw: f64,
    pitch: f64,
    roll: f64,
) -> u32 {
    host(|h| {
        let [w, height, d] = h.bounds;
        if kind > 1
            || (kind == 1 && i >= h.camera)
            || x.abs() >= w / 2.
            || z.abs() >= d / 2.
            || y <= 0.
            || y >= height
            || [yaw, pitch, roll].iter().any(|a| a.abs() > 360.)
        {
            return false;
        }
        h.ray_countdown = 0;
        h.live
            .as_mut()
            .is_some_and(|l| l.set_pose(kind == 1, i, [x, y, z], [yaw, pitch, roll]))
    }) as u32
}
#[unsafe(no_mangle)]
pub extern "C" fn restore_pose(kind: u32, i: usize) -> u32 {
    host(|h| {
        h.ray_countdown = 0;
        kind <= 1
            && (kind == 0 || i < h.camera)
            && h.live
                .as_mut()
                .is_some_and(|l| l.restore_pose(kind == 1, i))
    }) as u32
}
#[unsafe(no_mangle)]
pub extern "C" fn set_pluck_params(
    i: usize,
    pick: f64,
    decay_s: f64,
    damp: f64,
    gain_db: f64,
) -> u32 {
    if !(-60.0..=6.).contains(&gain_db) {
        return 0;
    }
    live(|l| {
        l.set_pluck(
            i,
            PluckParams {
                pick,
                decay_s,
                damp,
                gain: 10f64.powf(gain_db / 20.) as f32,
            },
        )
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn trigger_note(i: usize, pitch: u32, velocity: f32) -> u32 {
    live(|l| pitch <= 108 && l.trigger(i, pitch as u8, velocity))
}
#[unsafe(no_mangle)]
pub extern "C" fn set_transport(command: u32, looping: u32) -> u32 {
    live(|l| {
        let cmd = match command {
            0 => Transport::Pause,
            1 => Transport::Play,
            2 => Transport::Restart,
            _ => return false,
        };
        l.transport(cmd, looping != 0);
        true
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn select_room_mic(room: usize, mic: usize) -> u32 {
    host(|h| {
        h.ray_countdown = 0;
        mic < h.camera && h.live.as_mut().is_some_and(|l| l.select(room, mic))
    }) as u32
}
#[unsafe(no_mangle)]
pub extern "C" fn process(n: usize) -> u32 {
    host(|h| h.render(n)) as u32
}
#[unsafe(no_mangle)]
pub extern "C" fn left_ptr() -> *const f32 {
    host(|h| h.left.as_ptr())
}
#[unsafe(no_mangle)]
pub extern "C" fn right_ptr() -> *const f32 {
    host(|h| h.right.as_ptr())
}
#[unsafe(no_mangle)]
pub extern "C" fn meter_ptr() -> *const f32 {
    host(|h| h.meters.as_ptr())
}
#[unsafe(no_mangle)]
pub extern "C" fn rays_ptr() -> *const f32 {
    host(|h| h.rays.as_ptr())
}

#[cfg(test)]
mod tests;
