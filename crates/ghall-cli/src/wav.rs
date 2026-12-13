use ghall_dsp::{Engine, Layer, RenderPlan};
use std::{
    fs::File,
    io::{self, BufWriter, Write},
    path::Path,
};

#[derive(Clone, Copy, PartialEq)]
pub enum Format {
    Pcm16,
    Float32,
}

fn header(w: &mut impl Write, rate: u32, frames: u64, format: Format) -> io::Result<()> {
    let (code, bits, overhead): (u16, u16, u64) = match format {
        Format::Pcm16 => (1, 16, 36),
        // IEEE float uses WAVEFORMATEX (cbSize=0), plus a fact chunk.
        Format::Float32 => (3, 32, 50),
    };
    let align = bits / 8 * 2;
    let data = frames * align as u64;
    let riff = u32::try_from(data + overhead)
        .map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "超过 RIFF 4 GiB 长度限制"))?;
    w.write_all(b"RIFF")?;
    w.write_all(&riff.to_le_bytes())?;
    w.write_all(b"WAVEfmt ")?;
    let fmt_size = if code == 3 { 18u32 } else { 16 };
    w.write_all(&fmt_size.to_le_bytes())?;
    w.write_all(&code.to_le_bytes())?;
    w.write_all(&2u16.to_le_bytes())?;
    w.write_all(&rate.to_le_bytes())?;
    w.write_all(&(rate * align as u32).to_le_bytes())?;
    w.write_all(&align.to_le_bytes())?;
    w.write_all(&bits.to_le_bytes())?;
    if code == 3 {
        w.write_all(&0u16.to_le_bytes())?;
        w.write_all(b"fact")?;
        w.write_all(&4u32.to_le_bytes())?;
        w.write_all(&(frames as u32).to_le_bytes())?;
    }
    w.write_all(b"data")?;
    w.write_all(&(data as u32).to_le_bytes())
}

pub fn render(path: &Path, plan: &RenderPlan, layer: Layer, format: Format) -> io::Result<()> {
    write_wave(BufWriter::new(File::create(path)?), plan, layer, format)
}

fn write_wave(
    mut out: impl Write,
    plan: &RenderPlan,
    layer: Layer,
    format: Format,
) -> io::Result<()> {
    let mut remaining = plan.performance.frames;
    header(&mut out, plan.performance.rate, remaining, format)?;
    let mut engine = Engine::prepare(plan);
    let mut block = [[0.; 2]; 512];
    while remaining > 0 {
        let n = remaining.min(block.len() as u64) as usize;
        let frames = &mut block[..n];
        match format {
            Format::Pcm16 => {
                engine.process(layer, frames);
                for &s in frames.iter().flatten() {
                    // The float-to-i16 cast saturates at both rails.
                    out.write_all(&((s * 32768.).round() as i16).to_le_bytes())?;
                }
            }
            Format::Float32 => {
                engine.process_raw(layer, frames);
                for s in frames.iter().flatten() {
                    out.write_all(&s.to_le_bytes())?;
                }
            }
        }
        remaining -= n as u64;
    }
    out.flush()?;
    if engine.counters.non_finite > 0 {
        return Err(io::Error::other("渲染检测到非有限数"));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn pcm16_and_float_keep_last_partial_block() {
        let source = include_str!("../../../examples/m1.ghall")
            .replace("48000", "44100")
            .replace("gain_db=-12", "gain_db=6");
        let project = ghall_dsl::compile(&source).unwrap();
        let plan = &project.plans[0];
        let mut f32wav = Vec::new();
        let mut pcm = Vec::new();
        write_wave(&mut f32wav, plan, Layer::Dry, Format::Float32).unwrap();
        write_wave(&mut pcm, plan, Layer::Dry, Format::Pcm16).unwrap();
        assert_eq!(pcm.len(), 44 + 617400 * 4);
        assert_eq!(f32wav.len(), 58 + 617400 * 8);
        let mut any_over = false;
        for (&flt, &quantized) in f32wav[58..]
            .as_chunks::<4>()
            .0
            .iter()
            .zip(pcm[44..].as_chunks::<2>().0)
        {
            let sample = f32::from_le_bytes(flt);
            assert!(sample.is_finite());
            any_over |= sample.abs() > 1.;
            assert_eq!(
                i16::from_le_bytes(quantized),
                (sample * 32768.).round() as i16
            );
        }
        assert!(any_over);
    }

    #[test]
    fn riff_sizes_and_fact() {
        for (format, bytes, header_len) in [(Format::Pcm16, 4, 44), (Format::Float32, 8, 58)] {
            let mut buf = vec![];
            header(&mut buf, 48000, 137, format).unwrap();
            let word = |i| u32::from_le_bytes(buf[i..i + 4].try_into().unwrap()) as usize;
            assert_eq!(buf.len(), header_len);
            assert_eq!(word(4) + 8, header_len + bytes * 137);
            assert_eq!(word(header_len - 4), 137 * bytes);
            if format == Format::Float32 {
                assert_eq!(word(46), 137);
            }
        }
    }
}
