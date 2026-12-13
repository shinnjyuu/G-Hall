use crate::syntax::{Document, Result, Tok};
use std::collections::BTreeMap;

pub const PPQ: u64 = 960;

#[derive(Debug, Clone, Copy)]
pub struct Clock {
    pub bpm: u32,
    pub bars: u32,
    pub bar_ticks: u32,
    pub rate: u32,
    pub seed: u32,
    pub tail_ms: u32,
}
impl Clock {
    pub fn read(doc: &Document) -> Result<Self> {
        let audio = doc.one("audio")?;
        let score = doc.one("score")?;
        let rate = audio.get("rate")?;
        let sample_rate = rate.uint(44100, 48000)?;
        if !matches!(sample_rate, 44100 | 48000) {
            return Err(rate.error("E_RANGE", "仅支持 44100 或 48000 Hz"));
        }
        let meter = score.get("meter")?;
        let parts = meter.split('/');
        let [a, b] = parts.as_slice() else {
            return Err(meter.error("E_RANGE", "拍号格式为 n/d"));
        };
        let den = b.uint(2, 16)?;
        if !den.is_power_of_two() {
            return Err(b.error("E_RANGE", "拍号分母应为 2、4、8 或 16"));
        }
        Ok(Self {
            rate: sample_rate,
            bars: score.get("bars")?.uint(1, 128)?,
            bpm: score.get("bpm")?.uint(30, 300)?,
            bar_ticks: a.uint(1, 12)? * 3840 / den,
            seed: audio.get("seed")?.uint(0, u32::MAX)?,
            tail_ms: audio.get("tail_ms")?.uint(0, 10000)?,
        })
    }
    pub fn ticks(&self) -> u64 {
        self.bars as u64 * self.bar_ticks as u64
    }
    pub fn frame(&self, tick: u64) -> u64 {
        let n = self.bpm as u64 * PPQ;
        (tick * self.rate as u64 * 60 + n / 2) / n
    }
    pub fn key_time(&self, at: Tok) -> Result<u64> {
        let parts = at.split(':');
        let err = || at.error("E_KEY", "时间应为 小节:tick，且在乐谱范围内");
        let [bar, tick] = parts.as_slice() else {
            return Err(err());
        };
        let b = bar.uint(1, self.bars + 1).map_err(|_| err())?;
        let t = tick.uint(0, self.bar_ticks - 1).map_err(|_| err())?;
        let time = ((b - 1) * self.bar_ticks + t) as u64;
        if time > self.ticks() {
            return Err(err());
        }
        Ok(self.frame(time))
    }
}

pub struct Note<'a> {
    pub voice: &'a str,
    pub index: u32,
    pub source: usize,
    pub pitch: u8,
    pub velocity: f32,
    pub tick: u64,
    pub duration: u32,
}

fn pitch(tok: Tok) -> Result<u8> {
    let err = || tok.error("E_NOTE", format!("非法音名 {}", tok.text));
    let s = tok.text.as_bytes();
    if !(2..=3).contains(&s.len()) || !(b'0'..=b'8').contains(s.last().unwrap()) {
        return Err(err());
    }
    let p = match s[0] {
        b'C' => 0,
        b'D' => 2,
        b'E' => 4,
        b'F' => 5,
        b'G' => 7,
        b'A' => 9,
        b'B' => 11,
        _ => return Err(err()),
    };
    let alter = if s.len() == 2 {
        0
    } else {
        match s[1] {
            b'#' => 1,
            b'b' => -1,
            _ => return Err(err()),
        }
    };
    let midi = 12 * ((s[s.len() - 1] - b'0') as i32 + 1) + p + alter;
    if !(21..=108).contains(&midi) {
        return Err(tok.error("E_RANGE", "音高应在 A0 至 C8 之间"));
    }
    Ok(midi as u8)
}
fn velocity(tok: Tok) -> Result<f32> {
    let v = tok.number(0., 1.)? as f32;
    if v == 0. {
        return Err(tok.error("E_RANGE", "力度必须大于 0"));
    }
    Ok(v)
}

fn symbol(tok: Tok, default: f32) -> Result<(Vec<u8>, u32, f32)> {
    let err = || tok.error("E_NOTE", format!("非法音符 {}", tok.text));
    let Some(i) = tok.text.find(':') else {
        return Err(err());
    };
    let name = tok.part(0, i);
    let rest = matches!(name.text, "R" | "~");
    let (end, v) = match tok.text.find('@') {
        Some(j) if j <= i || rest => return Err(err()),
        Some(j) => (j, velocity(tok.part(j + 1, tok.text.len()))?),
        None => (tok.text.len(), default),
    };
    let len = &tok.text[i + 1..end];
    let mut d = match len.strip_suffix('.').unwrap_or(len) {
        "w" => 3840,
        "h" => 1920,
        "q" => 960,
        "e" => 480,
        "s" => 240,
        "t" => 120,
        _ => return Err(err()),
    };
    if len.ends_with('.') {
        d += d / 2;
    }
    let mut pitches = vec![];
    if !rest {
        if name.text.starts_with('[') && name.text.ends_with(']') {
            for p in name.part(1, i - 1).split(',') {
                let midi = pitch(p)?;
                if pitches.contains(&midi) {
                    return Err(p.error("E_NOTE", "和弦内音高重复"));
                }
                pitches.push(midi);
            }
            if pitches.len() < 2 {
                return Err(err());
            }
        } else {
            pitches.push(pitch(name)?);
        }
    }
    Ok((pitches, d, v))
}

pub fn notes<'a>(
    doc: &Document<'a>,
    clock: Clock,
    ids: &BTreeMap<&str, usize>,
) -> Result<Vec<Note<'a>>> {
    doc.one("voice")?;
    let mut voices = BTreeMap::new();
    for row in doc.rows("voice") {
        let id = row.get("inst")?;
        let src = *ids
            .get(id.text)
            .ok_or_else(|| id.error("E_REF", "找不到乐器"))?;
        voices.insert(row.id.text, (src, velocity(row.get("vel")?)?, row.id));
    }
    // Canonical bar order also makes the excitation independent of declaration order.
    let mut bars = BTreeMap::new();
    for row in doc.rows("bar") {
        if !voices.contains_key(row.id.text) {
            return Err(row.id.error("E_REF", "找不到声部"));
        }
        let n = row.music[0].uint(1, clock.bars)?;
        if bars.insert((row.id.text, n), row).is_some() {
            return Err(row.music[0].error("E_DUP", "小节重复"));
        }
    }
    let mut notes: Vec<Note<'a>> = vec![];
    let mut boundaries: Vec<(u64, i32, Tok)> = Vec::new();
    for (voice, (source, vel, id)) in voices {
        let mut index = 0;
        // Keep the note and its pending release together until the next attack.
        let mut sustain: Option<(usize, usize)> = None;
        for n in 1..=clock.bars {
            let row = bars.get(&(voice, n)).ok_or_else(|| {
                id.error("E_MISSING_BAR", format!("声部 {voice} 缺少第 {n} 小节"))
            })?;
            let mut ticks = 0u64;
            for &word in &row.music[1..] {
                if word.text.starts_with("~:") {
                    let Some((note, release)) = sustain else {
                        return Err(word.error("E_NOTE", "延音必须紧接同一声部的单音"));
                    };
                    let (_, extra, _) = symbol(word, vel)?;
                    notes[note].duration += extra;
                    boundaries[release].0 += u64::from(extra);
                    ticks += u64::from(extra);
                    continue;
                }
                let (pitches, duration, velocity) = symbol(word, vel)?;
                sustain = (pitches.len() == 1).then_some((notes.len(), boundaries.len() + 1));
                let tick = (n - 1) as u64 * clock.bar_ticks as u64 + ticks;
                for pitch in pitches {
                    notes.push(Note {
                        voice,
                        index,
                        source,
                        pitch,
                        velocity,
                        tick,
                        duration,
                    });
                    boundaries.push((tick, 1i32, word));
                    boundaries.push((tick + duration as u64, -1, word));
                    index += 1;
                }
                ticks += duration as u64;
            }
            if ticks != clock.bar_ticks as u64 {
                return Err(row.music[0].error(
                    "E_BAR_LEN",
                    format!(
                        "{voice}[{n}] 实际 {ticks} tick，预期 {} tick",
                        clock.bar_ticks
                    ),
                ));
            }
        }
    }
    boundaries.sort_by_key(|&(t, d, _)| (t, d));
    let mut held = 0;
    for (_, delta, tok) in boundaries {
        held += delta;
        if held > ghall_dsp::MAX_VOICES as i32 {
            return Err(tok.error("E_RANGE", "同时按下的音符超过声部池容量"));
        }
    }
    Ok(notes)
}
