"""Compare the shipped desktop DLL with the real CLI, including stereo WAV quantization."""
from array import array
import ctypes as c
import hashlib
import math
import os
from pathlib import Path
import subprocess
import wave

ROOT = Path(__file__).resolve().parents[1]
CLI = Path(os.environ.get("CARGO_TARGET_DIR", r"D:\dev\cargo-target\g-hall")) / "live/ghall.exe"
OUT = Path(r"D:\dev\ghall-renders\m1\desktop-qa")
DLL = c.CDLL(str(ROOT / "desktop/godot/bin/ghall_ffi.dll"))
U32 = c.c_uint32
PTR = c.c_void_p


class Command(c.Structure):
    _fields_ = [("kind", U32), ("index", U32), ("value", U32),
                ("reserved", U32), ("pose", c.c_double * 6)]


def bind(name, result, *args):
    f = getattr(DLL, name)
    f.argtypes, f.restype = args, result
    return f


version = bind("gh_abi_version", U32)
create = bind("gh_create", PTR)
prepare = bind("gh_prepare", U32, PTR, c.c_char_p, U32, U32)
enqueue = bind("gh_enqueue", U32, PTR, c.POINTER(Command))
mix = bind("gh_mix", U32, PTR, c.POINTER(c.c_float), U32)
destroy = bind("gh_destroy", None, PTR)


def pcm16(x):
    # Rust round() is ties away from zero; float-to-i16 conversion saturates.
    n = math.floor(abs(x) * 32768 + 0.5)
    return -min(n, 32768) if x < 0 else min(n, 32767)


def compare(text, filename, mic):
    h = create()
    try:
        if not h or not prepare(h, text, len(text), 48000):
            raise RuntimeError("prepare failed")
        if not enqueue(h, Command(1, 0, mic)) or not enqueue(h, Command(0, 1, 0)):
            raise RuntimeError("select / play failed")
        with wave.open(str(filename), "rb") as wav:
            if wav.getparams()[:3] != (2, 2, 48000) or not wav.getnframes():
                raise ValueError(f"invalid WAV: {filename}")
            block = 509  # intentionally different from the CLI's 512
            buf = (c.c_float * (block * 2))()
            for i in range(0, wav.getnframes(), block):
                n = min(wav.getnframes() - i, block)
                if mix(h, buf, n) != n:
                    raise RuntimeError("short mix")
                output = array("h", map(pcm16, buf[:n*2])).tobytes()
                if output != wav.readframes(n):
                    raise ValueError(f"{filename.name} differs in block starting at {i}")
            print(f"{filename.name}: identical PCM16, {wav.getnframes()} stereo frames")
    finally:
        destroy(h)


def compare_cast(project="abyssal_chimes", strip=b"player "):
    """Compare unquantized stereo buffers, including the complete release tail."""
    src = (ROOT / "examples" / (project + ".ghall")).read_bytes()
    assert src == (ROOT / "desktop/godot/content/projects" / project / "project.ghall").read_bytes()
    count = sum(line.startswith(strip) for line in src.splitlines())
    assert count == (14 if strip == b"player " else 1)
    def field(key):
        return int(next(w.split(b"=")[1] for w in src.split() if w.startswith(key + b"=")))
    frames = round(48000 * field(b"bars") * 240 / field(b"bpm")) + 48 * field(b"tail_ms")
    block = 1024
    for mode in (b"lab", b"live"):
        score = src.replace(b"mode=live", b"mode=" + mode)
        bare = b"".join(line for line in score.splitlines(True) if not line.startswith(strip))
        handles = [create(), create()]
        digest = hashlib.sha256()
        try:
            for h, text in zip(handles, (score, bare)):
                if not h or not prepare(h, text, len(text), 48000):
                    raise RuntimeError("prepare orchestra failed")
                if not enqueue(h, Command(1, 0, 1)) or not enqueue(h, Command(0, 1, 0)):
                    raise RuntimeError("select / play failed")
            buffers = [(c.c_float * (block * 2))() for _ in handles]
            for start in range(0, frames, block):
                n = min(block, frames - start)
                for h, buf in zip(handles, buffers):
                    if mix(h, buf, n) != n:
                        raise RuntimeError("short mix")
                pcm = bytes(buffers[0])[:8*n]
                if pcm != bytes(buffers[1])[:8*n]:
                    raise ValueError(f"cast changes {mode!r} PCM at block {start}")
                digest.update(pcm)
            print(f"{project} {mode.decode()}: {count} vs 0 {strip.decode().strip()}, {frames} identical stereo f32 frames, SHA256 {digest.hexdigest()}")
        finally:
            for h in handles:
                destroy(h)


if __name__ == "__main__":
    if version() != 1:
        raise RuntimeError("unknown ABI")
    compare_cast()
    for title in ("air_on_g_transformed", "neo_gamelan_ritual", "abyssal_chimes"):
        compare_cast(title, b"conductor ")
    for project, room in (("recital", "hall"), ("control_room", "studio")):
        src = ROOT / "examples" / (project + ".ghall")
        subprocess.run([CLI, "render", src, "--out", OUT, "--format", "pcm16"],
                       check=True, creationflags=subprocess.CREATE_NO_WINDOW)
        for index, preset in enumerate(("near", "mid", "far")):
            compare(src.read_bytes(), OUT / f"{room}-{preset}.wav", index)
