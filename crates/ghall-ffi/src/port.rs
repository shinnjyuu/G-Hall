//! A single control producer and one mixer. No waiting on either side.
use crate::{Command, Meter};
use std::cell::UnsafeCell;
use std::sync::atomic::{
    AtomicUsize,
    Ordering::{AcqRel, Acquire, Relaxed, Release},
};

const SLOTS: usize = 128;
pub struct Commands {
    read: AtomicUsize,
    write: AtomicUsize,
    slots: [UnsafeCell<Command>; SLOTS],
}

impl Default for Commands {
    fn default() -> Self {
        Self {
            read: 0.into(),
            write: 0.into(),
            slots: std::array::from_fn(|_| UnsafeCell::default()),
        }
    }
}

impl Commands {
    // SAFETY: gh_enqueue is the sole producer. The write index publishes the
    // slot only after it is filled. Never reuse a slot until the reader releases it.
    pub fn push(&self, value: Command) -> bool {
        let index = self.write.load(Relaxed);
        let next = (index + 1) % SLOTS;
        if next == self.read.load(Acquire) {
            return false;
        }
        unsafe {
            self.slots[index].get().write(value);
        }
        self.write.store(next, Release);
        true
    }

    pub fn drain(&self, mut apply: impl FnMut(Command)) {
        // Snapshot the tail so even a busy producer cannot prolong this block.
        let mut i = self.read.load(Relaxed);
        let end = self.write.load(Acquire);
        while i != end {
            // SAFETY: gh_mix is the only consumer, all these slots are published.
            apply(unsafe { self.slots[i].get().read() });
            i = (i + 1) % SLOTS;
        }
        self.read.store(end, Release);
    }
}

// One writer, one reader, one exchange slot. A slow HUD can miss intermediate
// readings without blocking the mixer or reading a torn pair of coordinates.
pub struct Monitor {
    front: AtomicUsize,
    middle: AtomicUsize,
    back: AtomicUsize,
    slots: [UnsafeCell<Meter>; 3],
}

const NEW: usize = 4;
impl Default for Monitor {
    fn default() -> Self {
        Self {
            front: 0.into(),
            middle: 1.into(),
            back: 2.into(),
            slots: Default::default(),
        }
    }
}
impl Monitor {
    pub fn publish(&self, value: Meter) {
        let i = self.back.load(Relaxed);
        // SAFETY: the producer exclusively owns back until the exchange.
        unsafe {
            self.slots[i].get().write(value);
        }
        self.back
            .store(self.middle.swap(i | NEW, AcqRel) & !NEW, Relaxed);
    }
    pub fn read(&self) -> Meter {
        let mut i = self.front.load(Relaxed);
        if self.middle.load(Acquire) & NEW != 0 {
            i = self.middle.swap(i, AcqRel) & !NEW;
            self.front.store(i, Relaxed);
        }
        // SAFETY: only the control thread reads front and can release it.
        unsafe { self.slots[i].get().read() }
    }
}
